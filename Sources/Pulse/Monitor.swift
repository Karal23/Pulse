#if os(iOS) || os(Android)
import Foundation
import Observation
import PulseCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MonitorActor @Observable
final class Monitor {
    let client: PanelClient
    private(set) var library = PanelLibrary()
    private(set) var snapshot: DashboardSnapshot?
    private(set) var traffic = Traffic()
    private(set) var sessionID = UUID()
    private(set) var failures: [URL: PanelError] = [:]
    private var loading: Set<URL> = []
    private var feeds: [URL: Feed] = [:]
    private var selection: String?
    var storageError: String?
    var sessionExpired = false

    // This state belongs only to the visible panel(s). Leaving a workspace
    // stops its streams and releases data, pending requests and private charts.
    @MonitorActor private final class Source {
        let panel: Panel
        let history: HistoryStore
        var dashboard: Dashboard?
        var lastStreamEvent: Date?
        var lastAttempt: Date?
        var failures = 0
        var lines: [String: (ProbeHistory, Date)] = [:]

        init(panel: Panel, client: PanelClient, previous: Source? = nil) {
            self.panel = panel
            history = previous?.history ?? HistoryStore(client: client, panel: panel)
            dashboard = previous?.dashboard
            lastAttempt = previous?.lastAttempt
            lines = previous?.lines ?? [:]
        }
    }

    @ObservationIgnored private var sources: [URL: Source] = [:]

    var panel: Panel? { library.active?.panel }
    var combined: Bool { library.combined }
    var dashboard: Dashboard? { snapshot?.dashboard }
    var group: String? { snapshot?.cluster.group }
    var lastContact: Date? { snapshot?.cluster.date }
    var title: String { combined ? "全部面板" : panel?.title ?? "Pulse" }
    func scopeSubtitle(fallback: String) -> String {
        guard combined, snapshot != nil else { return fallback }
        if !failures.isEmpty { return "\(failures.count) 个面板不可用，未计入" }
        let pending = sources.count { $0.value.dashboard == nil }
        return pending > 0 ? "正在连接 \(pending) 个面板" : fallback
    }
    var refreshing: Bool { !loading.isEmpty }
    var problem: PanelError? {
        if combined { return dashboard == nil && failures.count == sources.count ? failures.values.first : nil }
        return panel.flatMap { failures[$0.url] }
    }
    var admin: AdminClient? {
        guard !combined, let panel else { return nil }
        return AdminClient(client: client, panel: panel)
    }
    var pins: Set<String> {
        if !combined { return library.active?.pins ?? [] }
        return Set(library.entries.enumerated().flatMap { index, entry in
            entry.pins.map { "\(index):" + $0 }
        })
    }

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG && (targetEnvironment(simulator) || os(Android))
        configuration.protocolClasses = [PreviewProtocol.self]
        var previewClient = PanelClient(configuration: configuration)
        previewClient.previewFrame = NezhaPreview.frame
        client = previewClient
        #else
        client = PanelClient(configuration: configuration)
        #endif
        do { replaceSession(try PanelKeychain.load()) }
        catch { storageError = PanelError.message(for: error) }
    }

    func connect(_ candidate: Panel, replacing original: URL?, initial: Dashboard? = nil) async throws {
        let current = sessionID
        var book = library
        try book.connect(candidate, replacing: original)
        let data: Dashboard
        if let initial { data = initial }
        else { data = try await client.dashboard(candidate) }
        try Task.checkCancellation()
        guard sessionID == current else { throw CancellationError() }
        try PanelKeychain.save(book)
        replaceSession(book)
        if let source = sources[candidate.url] {
            source.lastAttempt = .now
            publish(data, for: source)
        }
    }

    func select(_ id: URL?) {
        do {
            var book = library
            try book.select(id)
            guard book != library else { return }
            try PanelKeychain.save(book)
            replaceSession(book)
        } catch { storageError = PanelError.message(for: error) }
    }

    private func replaceSession(_ book: PanelLibrary) {
        // Moving between a panel and All keeps only sources that remain
        // visible under exactly the same identity. Never carry a guest's
        // cache into a login (or vice versa), even at the same address.
        var next: [URL: Source] = [:]
        for entry in book.visible {
            let old = sources[entry.id]
            let keep = old?.panel == entry.panel && failures[entry.id] == nil
                && (entry.panel.account?.expires ?? .distantFuture) > .now
                && (old?.lastAttempt?.timeIntervalSinceNow ?? -.infinity) > -120
            next[entry.id] = Source(panel: entry.panel, client: client, previous: keep ? old : nil)
        }
        for (url, old) in sources where old.history !== next[url]?.history { old.history.removeAll() }
        sources = next
        library = book
        sessionID = UUID()
        selection = book.combined ? nil : book.active?.group
        snapshot = nil
        feeds.removeAll()
        traffic = Traffic()
        failures.removeAll()
        loading.removeAll()
        let ready = sources.compactMapValues(\.dashboard)
        if !ready.isEmpty {
            for (url, data) in ready {
                if let source = sources[url] { updateFeed(data, for: source) }
            }
            rebuild()
        }
    }

    func signOut(from previous: Panel, expired: Bool = false) {
        guard previous.account != nil, library.entries.contains(where: { $0.panel == previous }) else { return }
        var book = library
        book.signOut(previous)
        do { try PanelKeychain.save(book) }
        catch { storageError = PanelError.message(for: error) }
        replaceSession(book)
        sessionExpired = expired
        if !expired { Task { try? await client.logout(previous) } }
    }

    func adminMessage(_ error: Error, from panel: Panel) -> String {
        if error as? AdminError == .expired { signOut(from: panel, expired: true) }
        return AdminError.message(error)
    }

    func forget(_ original: Panel) throws {
        var book = library
        book.remove(original.url)
        try PanelKeychain.save(book)
        replaceSession(book)
        if original.account != nil { Task { try? await client.logout(original) } }
    }

    func context(for server: Server) -> (panel: Panel, store: HistoryStore, id: String)? {
        guard let url = server.source ?? panel?.url, let source = sources[url] else { return nil }
        return (source.panel, source.history, server.sourceID ?? server.id)
    }

    func togglePin(_ id: String) {
        guard let host = dashboard?.server(id: id), let target = context(for: host) else { return }
        var book = library
        book.togglePin(target.id, on: target.panel.url)
        do {
            try PanelKeychain.save(book)
            library = book
        } catch { storageError = PanelError.message(for: error) }
    }

    func setFullReadings(_ enabled: Bool) {
        var book = library
        book.setFullReadings(enabled)
        do { try PanelKeychain.save(book); library = book }
        catch { storageError = PanelError.message(for: error) }
    }

    func selectGroup(_ key: String?) {
        guard group != key, let dashboard, let lastContact else { return }
        if !combined {
            var book = library
            book.selectGroup(key)
            do { try PanelKeychain.save(book); library = book }
            catch { storageError = PanelError.message(for: error) }
        }
        selection = key
        snapshot = DashboardSnapshot(dashboard, at: lastContact, group: key)
        traffic = Traffic()
        traffic.record(dashboard, at: lastContact, group: key)
    }

    private func rebuild(live: Bool = false) {
        let data: Dashboard?
        if combined {
            let ready = sources.compactMapValues(\.dashboard)
            data = ready.isEmpty ? nil : try? Dashboard.combined(library.entries.map(\.panel), dashboards: ready)
        } else {
            data = sources.values.first?.dashboard
        }
        guard let data else {
            snapshot = nil
            traffic = Traffic()
            return
        }
        let now = Date.now
        let key = selection.flatMap { data.groups.contains($0) ? $0 : nil }
        if key != group { traffic = Traffic() }
        if live, snapshot != nil, key == group {
            snapshot?.updateLive(data, at: now)
        } else {
            snapshot = DashboardSnapshot(data, at: now, group: key)
        }
        traffic.record(data, at: now, group: key)
    }

    private func publish(_ data: Dashboard, for source: Source, live: Bool = false) {
        var data = data
        if let existing = source.dashboard {
            for server in existing.servers where data.server(id: server.id) == nil {
                source.history.remove(server: server.id)
                source.lines[server.id] = nil
            }
        }
        for (id, entry) in source.lines {
            guard Date.now.timeIntervalSince(entry.1) < 300 else {
                source.lines[id] = nil
                data.clearLines(id: id)
                continue
            }
            data.applyLines(entry.0, id: id)
        }
        source.dashboard = data
        updateFeed(data, for: source)
        rebuild(live: live)
    }

    private func updateFeed(_ data: Dashboard, for source: Source) {
        let url = source.panel.url
        let ids = source.panel.backend == .cf ? data.servers.map(\.id).sorted() : []
        let next = Feed(panel: source.panel, ids: ids, retention: data.servers.first?.historyDays, nezhaV1: data.nezhaV1)
        let enabled: Bool
        if source.panel.backend == .cf { enabled = (1...500).contains(ids.count) }
        else if source.panel.backend == .nezha && !data.nezhaV1 && source.panel.account?.isViewer == false {
            enabled = false // API tokens have HTTP access only on the default API.
        } else { enabled = !data.servers.isEmpty }
        if enabled && feeds[url] != next { feeds[url] = next }
        if !enabled && feeds[url] != nil { feeds[url] = nil }
    }

    func refresh(failedOnly: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            for profile in library.visible where !failedOnly || failures[profile.id] != nil {
                group.addTask { await self.refresh(profile.panel) }
            }
        }
    }

    private func refresh(_ panel: Panel) async {
        let url = panel.url
        guard let source = sources[url], source.panel == panel, !loading.contains(url) else { return }
        if let account = panel.account, account.expires <= .now {
            signOut(from: panel, expired: true)
            return
        }
        loading.insert(url)
        defer { if source === sources[url] { loading.remove(url) } }
        do {
            if panel.backend == .cf, source.dashboard == nil, panel.account != nil, try await !client.isSignedIn(panel) {
                guard source === sources[url], !Task.isCancelled else { return }
                signOut(from: panel, expired: true)
                return
            }
            try Task.checkCancellation()
            var data = try await client.dashboard(panel, retention: source.dashboard?.servers.first?.historyDays)
            guard source === sources[url], !Task.isCancelled else { return }
            if let previous = source.dashboard { data.keepNewerReadings(from: previous) }
            source.lastAttempt = .now
            source.failures = 0
            failures[url] = nil
            publish(data, for: source)
        } catch {
            guard source === sources[url], !Task.isCancelled, !(error is CancellationError) else { return }
            if panel.account != nil, error as? PanelError == .access {
                signOut(from: panel, expired: true)
                return
            }
            source.failures += 1
            source.lastAttempt = Date.now
            failures[url] = error as? PanelError ?? .network
            if combined || failures[url]?.deniesAccess == true {
                source.history.removeAll()
                source.lines.removeAll()
                source.dashboard = nil
                source.lastStreamEvent = nil
                feeds[url] = nil
                rebuild()
            }
        }
    }

    func watch(_ panel: Panel) async {
        guard let source = sources[panel.url] else { return }
        let retry = RefreshPolicy.dashboardInterval(streamAge: nil, empty: false, failures: source.failures,
                                                     limited: failures[panel.url] == .status(429))
        if source.lastAttempt.map({ Date.now.timeIntervalSince($0) >= retry }) ?? true {
            await refresh(panel)
        }
        while !Task.isCancelled, source === sources[panel.url] {
            #if DEBUG && (targetEnvironment(simulator) || os(Android))
            let interval = switch panel.url.host() {
            case "change.test", "revoke.test": 2
            case "live.test": 3
            default: 15
            }
            #else
            let interval = 15
            #endif
            do { try await Task.sleep(for: .seconds(interval)) } catch { return }
            let now = Date.now
            let age = source.lastAttempt.map { now.timeIntervalSince($0) } ?? .infinity
            #if DEBUG && (targetEnvironment(simulator) || os(Android))
            if interval < 15 { await refresh(panel); continue }
            #endif
            let delay = RefreshPolicy.dashboardInterval(streamAge: source.lastStreamEvent.map { now.timeIntervalSince($0) },
                                                        empty: source.dashboard?.servers.isEmpty == true,
                                                        failures: source.failures, limited: failures[panel.url] == .status(429))
            if age >= delay { await refresh(panel) }
        }
    }

    struct Feed: Equatable {
        let panel: Panel
        let ids: [String]
        let retention: Int?
        let nezhaV1: Bool
    }

    func feed(for panel: Panel) -> Feed? { failures[panel.url] == nil ? feeds[panel.url] : nil }

    #if !targetEnvironment(simulator) || !DEBUG
    func listen(_ feed: Feed) async {
        guard let source = sources[feed.panel.url] else { return }
        var delay = 5
        while !Task.isCancelled, feed == self.feed(for: feed.panel) {
            do {
                try await client.listen(feed.panel, ids: feed.ids, retention: feed.retention, nezhaV1: feed.nezhaV1) { change in
                    await self.apply(change, from: feed)
                }
            } catch {
                guard !Task.isCancelled, source === sources[feed.panel.url] else { return }
                source.lastStreamEvent = nil
                if let error = error as? PanelError, error.deniesAccess {
                    await refresh(feed.panel)
                    if feed != self.feed(for: feed.panel) { return }
                }
            }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 60)
        }
    }

    private func apply(_ change: LiveUpdate, from feed: Feed) {
        guard !Task.isCancelled, feed == self.feed(for: feed.panel), let source = sources[feed.panel.url],
              var data = source.dashboard else { return }
        let now = Date.now
        source.lastStreamEvent = now
        if !combined, case .reports(let reports) = change {
            snapshot?.apply(reports, at: now)
            source.dashboard = dashboard
            if let dashboard { traffic.record(dashboard, at: now, group: group) }
        } else {
            change.apply(to: &data)
            publish(data, for: source, live: true)
        }
    }
    #endif

    func recordLines(_ series: HistorySeries, for server: Server) {
        guard let lines = series.lines, let context = context(for: server),
              let source = sources[context.panel.url], source.dashboard?.server(id: context.id) != nil,
              (source.lines[context.id]?.1 ?? .distantPast) < series.fetched else { return }
        source.lines[context.id] = (lines, series.fetched)
        source.dashboard?.applyLines(lines, id: context.id)
        rebuild()
    }

    func clearLines(for server: Server) {
        guard let target = context(for: server), let source = sources[target.panel.url] else { return }
        source.lines[target.id] = nil
        source.history.remove(server: target.id)
        source.dashboard?.clearLines(id: target.id)
        rebuild()
    }

    // Keep panel URLs and node IDs in the pending batch. Returning them in a
    // large task-group tuple corrupts URL storage in optimized Android builds.
    private struct LineResult: Sendable {
        let index: Int
        let history: ProbeHistory?
        let rejected: Bool
    }

    // Backends besides CF have no fleet-wide series endpoint. Only
    // load the visible group while Lines is open. Keep the hub's history
    // semaphore available for someone opening a server at the same time.
    func loadLines(force: Bool = false) async -> Int {
        let session = sessionID
        let pending = (snapshot?.cluster.members ?? []).compactMap { server -> (Panel, String)? in
            guard server.backend != .cf, let target = context(for: server) else { return nil }
            if !force, let end = sources[target.panel.url]?.lines[target.id]?.1,
               Date.now.timeIntervalSince(end) < 60 { return nil }
            return (target.panel, target.id)
        }
        var errors = 0
        var denied = Set<URL>()
        for start in stride(from: 0, to: pending.count, by: 3) {
            guard sessionID == session, !Task.isCancelled else { break }
            await withTaskGroup(of: LineResult.self) { group in
                for index in start..<min(pending.count, start + 3) {
                    let (panel, id) = pending[index]
                    guard !denied.contains(panel.url) else { continue }
                    group.addTask { [client] in
                        do {
                            let history = try await client.lines(panel, id: id)
                            return LineResult(index: index, history: history, rejected: false)
                        } catch {
                            return LineResult(index: index, history: nil, rejected: (error as? PanelError)?.deniesAccess == true)
                        }
                    }
                }
                for await result in group {
                    let (panel, id) = pending[result.index]
                    guard session == sessionID, !Task.isCancelled,
                          let source = sources[panel.url], source.dashboard?.server(id: id) != nil else { continue }
                    if result.rejected, denied.insert(panel.url).inserted { await refresh(source.panel) }
                    guard let history = result.history else { errors += 1; continue }
                    source.lines[id] = (history, .now)
                    source.dashboard?.applyLines(history, id: id)
                }
            }
        }
        if session == sessionID && !pending.isEmpty && !Task.isCancelled { rebuild() }
        return errors
    }
}
#endif
