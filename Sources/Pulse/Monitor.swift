#if os(iOS)
import Foundation
import Observation
import PulseCore

@MainActor @Observable
final class Monitor {
    let client: PanelClient
    private var saved: SavedPanel?
    private(set) var snapshot: DashboardSnapshot?
    private var subscription: Feed?
    private(set) var traffic = Traffic()
    private(set) var sessionID = UUID()
    private(set) var problem: PanelError?
    private(set) var refreshing = false
    private var lastStreamEvent: Date?
    private var lastAttempt: Date?
    private var failures = 0
    private(set) var history: HistoryStore?
    var storageError: String?
    var sessionExpired = false

    var panel: Panel? { saved?.panel }
    var dashboard: Dashboard? { snapshot?.dashboard }
    var group: String? { snapshot?.cluster.group }
    var lastContact: Date? { snapshot?.cluster.date }
    var admin: AdminClient? { panel.flatMap { AdminClient(client: client, panel: $0) } }
    var pins: Set<String> { saved?.pins ?? [] }

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG && targetEnvironment(simulator)
        configuration.protocolClasses = [PreviewProtocol.self]
        #endif
        client = PanelClient(configuration: configuration)
        do {
            saved = try PanelKeychain.load()
            if let panel { history = HistoryStore(client: client, panel: panel) }
        } catch { storageError = PanelError.message(for: error) }
    }

    func connect(_ candidate: Panel) async throws {
        let data = try await client.dashboard(candidate)
        try Task.checkCancellation()
        let profile = SavedPanel(panel: candidate, pins: panel?.url == candidate.url ? pins : [])
        try PanelKeychain.save(profile)
        replaceSession(profile)
        publish(data, for: candidate)
    }

    private func publish(_ data: Dashboard, for panel: Panel) {
        let now = Date.now
        let selection = group.flatMap { data.groups.contains($0) ? $0 : nil }
        if selection != group { traffic = Traffic() }
        snapshot = DashboardSnapshot(data, at: now, group: selection)
        // Socket updates never change the inventory. Only a new list can
        // require a different subscription or a different set of groups.
        subscription = (1...500).contains(data.servers.count)
            ? Feed(panel: panel, ids: data.servers.map(\.id).sorted()) : nil
        traffic.record(data, at: now, group: selection)
        lastAttempt = now
    }

    func signOut(from previous: Panel, expired: Bool = false) {
        guard panel == previous, let admin else { return }
        let guest = SavedPanel(panel: previous.signedOut(), pins: pins)
        do {
            try PanelKeychain.save(guest)
        } catch {
            storageError = PanelError.message(for: error)
            try? PanelKeychain.remove()
        }
        // Drop privileged snapshots, navigation, in-flight requests and cached
        // history synchronously, even when the next guest request will fail.
        replaceSession(guest)
        sessionExpired = expired
        if !expired { Task { try? await admin.logout() } }
    }

    func adminMessage(_ error: Error, from panel: Panel) -> String {
        if error as? AdminError == .expired { signOut(from: panel, expired: true) }
        return AdminError.message(error)
    }

    private func replaceSession(_ profile: SavedPanel?) {
        history?.removeAll()
        history = profile.map { HistoryStore(client: client, panel: $0.panel) }
        saved = profile
        sessionID = UUID()
        snapshot = nil
        subscription = nil
        traffic = Traffic()
        problem = nil
        lastStreamEvent = nil
        lastAttempt = nil
        failures = 0
        refreshing = false
    }

    func forget() throws {
        try PanelKeychain.remove()
        replaceSession(nil)
    }

    func togglePin(_ id: String) {
        guard var profile = saved else { return }
        if !profile.pins.insert(id).inserted { profile.pins.remove(id) }
        do {
            try PanelKeychain.save(profile)
            saved = profile
        } catch { storageError = PanelError.message(for: error) }
    }

    func selectGroup(_ key: String?) {
        guard group != key, let dashboard, let lastContact else { return }
        snapshot = DashboardSnapshot(dashboard, at: lastContact, group: key)
        traffic = Traffic()
        traffic.record(dashboard, at: lastContact, group: key)
    }

    func refresh() async {
        guard let panel, !refreshing else { return }
        if let account = panel.account, account.expires <= .now {
            signOut(from: panel, expired: true)
            return
        }
        let current = sessionID
        refreshing = true
        defer { if current == sessionID { refreshing = false } }
        do {
            if dashboard == nil, panel.account != nil, try await !client.isSignedIn(panel) {
                guard current == sessionID, !Task.isCancelled else { return }
                signOut(from: panel, expired: true)
                return
            }
            try Task.checkCancellation()
            var data = try await client.dashboard(panel)
            guard current == sessionID, self.panel == panel, !Task.isCancelled else { return }
            if let dashboard {
                data.keepNewerReadings(from: dashboard)
                for old in dashboard.servers where data.server(id: old.id) == nil {
                    history?.remove(server: old.id)
                }
            }
            publish(data, for: panel)
            failures = 0
            problem = nil
        } catch {
            guard current == sessionID, self.panel == panel, !Task.isCancelled, !(error is CancellationError) else { return }
            if panel.account != nil, error as? PanelError == .access {
                signOut(from: panel, expired: true)
                return
            }
            failures += 1
            lastAttempt = Date.now
            problem = error as? PanelError ?? .network
            if problem?.deniesAccess == true {
                history?.removeAll()
                snapshot = nil
                subscription = nil
                lastStreamEvent = nil
                traffic = Traffic()
            }
        }
    }

    func watch(_ panel: Panel) async {
        let retry = RefreshPolicy.dashboardInterval(streamAge: nil, empty: false, failures: failures,
                                                     limited: problem == .status(429))
        if lastAttempt.map({ Date.now.timeIntervalSince($0) >= retry }) ?? true {
            await refresh()
        }
        while !Task.isCancelled, self.panel == panel {
            #if DEBUG && targetEnvironment(simulator)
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
            let age = lastAttempt.map { now.timeIntervalSince($0) } ?? .infinity
            #if DEBUG && targetEnvironment(simulator)
            if interval < 15 { await refresh(); continue }
            #endif
            let delay = RefreshPolicy.dashboardInterval(streamAge: lastStreamEvent.map { now.timeIntervalSince($0) },
                                                        empty: dashboard?.servers.isEmpty == true,
                                                        failures: failures, limited: problem == .status(429))
            if age >= delay { await refresh() }
        }
    }

    struct Feed: Equatable {
        var panel: Panel
        var ids: [String]
    }

    var feed: Feed? { problem == nil ? subscription : nil }

    #if !targetEnvironment(simulator) || !DEBUG
    func listen(_ feed: Feed) async {
        var delay = 5
        while !Task.isCancelled {
            do {
                try await client.listen(feed.panel, ids: feed.ids) { reports in
                    await self.apply(reports, from: feed.panel)
                }
            } catch {
                guard !Task.isCancelled else { return }
                lastStreamEvent = nil
            }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 60)
        }
    }

    private func apply(_ reports: [Report], from panel: Panel) {
        guard self.panel == panel, !Task.isCancelled else { return }
        let now = Date.now
        snapshot?.apply(reports, at: now)
        lastStreamEvent = now
        if let dashboard { traffic.record(dashboard, at: now, group: group) }
    }
    #endif
}
#endif
