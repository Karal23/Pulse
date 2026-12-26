#if os(iOS)
import Foundation
import Observation
import PulseCore

@MainActor @Observable
final class Monitor {
    let client: PanelClient
    private var saved: SavedPanel?
    private(set) var dashboard: Dashboard?
    private(set) var traffic = Traffic()
    private(set) var group: String?
    private(set) var sessionID = UUID()
    private(set) var updatedAt: Date?
    private(set) var problem: PanelError?
    private(set) var refreshing = false
    private var lastStreamEvent: Date?
    var storageError: String?

    var panel: Panel? { saved?.panel }
    var pins: Set<String> { saved?.pins ?? [] }

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        #if DEBUG && targetEnvironment(simulator)
        configuration.protocolClasses = [PreviewProtocol.self]
        #endif
        client = PanelClient(configuration: configuration)
        do { saved = try PanelKeychain.load() }
        catch { storageError = PanelError.message(for: error) }
    }

    func connect(_ candidate: Panel) async throws {
        let data = try await client.dashboard(candidate)
        try Task.checkCancellation()
        let profile = SavedPanel(panel: candidate, pins: panel?.url == candidate.url ? pins : [])
        try PanelKeychain.save(profile)
        saved = profile
        sessionID = UUID()
        group = nil
        dashboard = data
        let now = Date.now
        updatedAt = now
        traffic = Traffic()
        traffic.record(data, at: now)
        problem = nil
        lastStreamEvent = nil
        refreshing = false
    }

    func forget() throws {
        try PanelKeychain.remove()
        saved = nil
        group = nil
        dashboard = nil
        traffic = Traffic()
        problem = nil
        updatedAt = nil
        lastStreamEvent = nil
        refreshing = false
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
        guard group != key else { return }
        group = key
        traffic = Traffic()
        if let dashboard, let lastContact {
            traffic.record(dashboard, at: lastContact, group: group)
        }
    }

    func refresh() async {
        guard let panel, !refreshing else { return }
        refreshing = true
        defer { if self.panel == panel { refreshing = false } }
        do {
            var data = try await client.dashboard(panel)
            guard self.panel == panel, !Task.isCancelled else { return }
            if let dashboard { data.keepNewerReadings(from: dashboard) }
            dashboard = data
            let now = Date.now
            updatedAt = now
            if let group, !data.groups.contains(group) { selectGroup(nil) }
            traffic.record(data, at: now, group: group)
            problem = nil
        } catch {
            guard self.panel == panel, !Task.isCancelled, !(error is CancellationError) else { return }
            problem = error as? PanelError ?? .network
            if problem?.deniesAccess == true {
                dashboard = nil
                group = nil
                traffic = Traffic()
            }
        }
    }

    func watch(_ panel: Panel) async {
        if updatedAt == nil || Date.now.timeIntervalSince(updatedAt!) > 5 {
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
            let active = lastStreamEvent.map { Date.now.timeIntervalSince($0) < 30 } ?? false
            let age = updatedAt.map { Date.now.timeIntervalSince($0) } ?? .infinity
            if !active || age >= 60 { await refresh() }
        }
    }

    struct Feed: Equatable {
        var panel: Panel
        var ids: [String]
    }

    var feed: Feed? {
        guard let panel, let dashboard, problem == nil, (1...500).contains(dashboard.servers.count) else { return nil }
        return Feed(panel: panel, ids: dashboard.servers.map(\.id))
    }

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
        dashboard?.apply(reports)
        let now = Date.now
        lastStreamEvent = now
        if let dashboard { traffic.record(dashboard, at: now, group: group) }
    }
    #endif

    var lastContact: Date? { [updatedAt, lastStreamEvent].compactMap { $0 }.max() }
}
#endif
