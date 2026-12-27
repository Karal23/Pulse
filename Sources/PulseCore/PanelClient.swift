import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    // FoundationNetworking calls the completion-handler delegate on Android.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

package struct PanelClient: Sendable {
    private let session: URLSession
    #if DEBUG
    package var previewFrame: (@Sendable (URLRequest) -> Data?)?
    #endif

    package init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    // Try CF's useful first response before spending another Worker request.
    // Probe alternative formats without forwarding credentials between them.
    package func identify(_ panel: Panel, forLogin: Bool) async throws -> (Panel, Dashboard?) {
        guard panel.account == nil, panel.password.isEmpty else { return (panel, nil) }
        var rejection: PanelError?
        if !forLogin {
            do {
                let initial: Dashboard = try await fetch(panel.request("servers"))
                return (panel, initial)
            } catch let error as PanelError {
                guard [.access, .missing, .invalidData].contains(error) else { throw error }
                rejection = error
            }
        }
        let (data, response) = try await response(for: panel.request("me"))
        struct KomariIdentity: Decodable { let username: String; let logged_in: Bool }
        var kind: PanelKind?
        var hub: HubProfile?
        if response.statusCode == 200 {
            hub = try? JSONDecoder().decode(HubProfile.self, from: data)
            if hub != nil { kind = .monitor }
            else if (try? JSONDecoder().decode(KomariIdentity.self, from: data)) != nil {
                // Both return the same guest profile, even on private panels.
                // Only probe the public version once, before saving the kind.
                let (version, http) = try await self.response(for: panel.request("version"))
                kind = http.statusCode == 200 && LiteInfo.matches(version) ? .lite : .komari
            }
        }
        if kind == nil && rejection != .access {
            let (marker, http) = try await self.response(for: panel.request("v1/server/details"))
            if http.statusCode == 200 && Nezha.matches(marker) { kind = .nezha }
        }
        if let kind {
            let destination = try panel.updating(address: panel.url.absoluteString, password: "",
                                                 userAgent: panel.userAgent ?? "", backend: kind)
            if !forLogin, let hub, hub.public_page {
                let nodes: HubSnapshot = try await fetch(destination.request("nodes"))
                return (destination, try nodes.dashboard(authenticated: false, historyDays: hub.history_days))
            }
            return (destination, nil)
        }
        if let rejection { throw rejection }
        return (panel, nil)
    }

    package func dashboard(_ panel: Panel, retention: Int? = nil) async throws -> Dashboard {
        switch panel.backend {
        case .cf: return try await fetch(panel.request("servers"))
        case .nezha: return try await Nezha.dashboard(panel, client: self)
        case .komari, .lite: return try await Komari.dashboard(panel, client: self)
        case .monitor:
            var days = retention
            if days == nil {
                let profile: HubProfile = try await fetch(panel.request("me"))
                if !profile.authed && (panel.account != nil || !profile.public_page) { throw PanelError.access }
                days = profile.history_days
            }
            let snapshot: HubSnapshot = try await fetch(panel.request("nodes"))
            return try snapshot.dashboard(authenticated: panel.account != nil, historyDays: days)
        }
    }

    // Public /servers responses don't say whether a restored token still works.
    package func isSignedIn(_ panel: Panel) async throws -> Bool {
        struct Configuration: Decodable { let authorization: Bool }
        guard let account = panel.account, account.expires > .now else { return false }
        switch panel.backend {
        case .nezha: return try await Nezha.isSignedIn(panel, client: self)
        case .cf:
            let config: Configuration = try await fetch(panel.request("config"))
            return config.authorization
        case .komari, .lite: return try await Komari.authenticated(panel, client: self)
        case .monitor:
            let profile: HubProfile = try await fetch(panel.request("me"))
            return profile.authed
        }
    }

    package func lines(_ panel: Panel, id: String) async throws -> ProbeHistory {
        switch panel.backend {
        case .cf: throw PanelError.historyUnavailable
        case .nezha:
            let series = try await Nezha.history(panel, id: id, period: .hour, client: self)
            guard let lines = series.lines else { throw PanelError.historyUnavailable }
            return lines
        case .komari, .lite: return try await Komari.lines(panel, id: id, client: self)
        case .monitor:
            let rows: HubHistory = try await fetch(HubHistory.request(panel, id: id, period: .hour, onlyLines: true))
            return rows.lines
        }
    }

    package func history(_ panel: Panel, id: String, period: Period,
                         capacities: Measurements? = nil) async throws -> [Sample] {
        try await series(panel, id: id, period: period, capacities: capacities).samples
    }

    func series(_ panel: Panel, id: String, period: Period, capacities: Measurements?) async throws -> HistorySeries {
        switch panel.backend {
        case .nezha: return try await Nezha.history(panel, id: id, period: period, client: self)
        case .komari, .lite:
            return try await Komari.history(panel, id: id, period: period, capacities: capacities, client: self)
        case .monitor:
            let rows: HubHistory = try await fetch(HubHistory.request(panel, id: id, period: period, onlyLines: false))
            let probes = rows.lines
            var summary = Measurements()
            summary.replaceProbes(probes.latest)
            return HistorySeries(period: period, samples: probes.merging(rows.readings(capacities: capacities)),
                                 fetched: .now, lines: period == .hour ? probes : nil, probeSummary: summary)
        case .cf: break
        }
        let request = panel.request("history/all", query: [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "hours", value: String(period.rawValue))
        ])
        let rows: [Sample] = try await fetch(request)
        var seen = Set<Date>()
        let samples = rows.filter { seen.insert($0.date).inserted }.sorted { $0.date < $1.date }
        return HistorySeries(period: period, samples: samples, fetched: .now)
    }

    private struct Rejection: Decodable { let error: String }

    func response(for request: URLRequest, acceptFound: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw PanelError.timedOut
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: throw PanelError.tls
            default: throw PanelError.network
            }
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw PanelError.invalidData }
        if http.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" {
            throw PanelError.challenge
        }
        if (300..<400).contains(http.statusCode) && !(acceptFound && http.statusCode == 302) { throw PanelError.redirect }
        return (data, http)
    }

    func fetch<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, http) = try await response(for: request)
        switch http.statusCode {
        case 200:
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch let failure as PanelError { throw failure }
            catch { throw PanelError.invalidData }
        case 401: throw PanelError.access
        case 403:
            let rejection = try? JSONDecoder().decode(Rejection.self, from: data)
            if rejection?.error == "Turnstile verification failed" { throw PanelError.turnstile }
            throw PanelError.forbidden
        case 404: throw PanelError.missing
        case 409: throw PanelError.historyUnavailable
        default: throw PanelError.status(http.statusCode)
        }
    }

    // The legacy public API has no HTTP inventory. Wait for one complete
    // message when connecting, then let the foreground feed own updates.
    func firstFrame(_ request: URLRequest) async throws -> Data {
        #if DEBUG
        if let data = previewFrame?(request) { return data }
        #endif
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await Self.read(socket)
                } onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(15))
                throw PanelError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw PanelError.network }
            return result
        }
    }

    private static func read(_ socket: URLSessionWebSocketTask) async throws -> Data {
        switch try await socket.receive() {
        case .string(let text): Data(text.utf8)
        case .data(let bytes): bytes
        @unknown default: throw PanelError.invalidData
        }
    }

    package func listen(_ panel: Panel, ids: [String], retention: Int?, nezhaV1: Bool = false,
                        receive: @Sendable (LiveUpdate) async -> Void) async throws {
        let endpoint = panel.backend.usesKomariRPC ? "rpc2" : "ws"
        let request = panel.backend == .nezha ? panel.nezhaStream(v1: nezhaV1) : panel.request(endpoint, webSocket: true)
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        try await withTaskCancellationHandler {
            if panel.backend == .cf {
                try await socket.send(.string(Subscription.encode(ids)))
            }
            while !Task.isCancelled {
                if panel.backend.usesKomariRPC {
                    try await socket.send(.string(Komari.statusRequest()))
                }
                let data = try await Self.read(socket)
                if let change = try LiveUpdate.decode(data, backend: panel.backend,
                                                     authenticated: panel.account != nil, retention: retention,
                                                     nezhaV1: nezhaV1) {
                    await receive(change)
                }
                if panel.backend.usesKomariRPC { try await Task.sleep(for: .seconds(3)) }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

package enum LiveUpdate: Sendable {
    case reports([Report])
    case status([String: KomariStatus])
    case snapshot(Dashboard)

    static func decode(_ data: Data, backend: PanelKind, authenticated: Bool, retention: Int?,
                       nezhaV1: Bool = false) throws -> Self? {
        switch backend {
        case .nezha: return .snapshot(try Nezha.live(data, v1: nezhaV1))
        case .cf:
            let event = try JSONDecoder().decode(LiveEvent.self, from: data)
            guard event.type == "batchUpdate", let reports = event.updates else { return nil }
            return .reports(reports)
        case .komari, .lite: return .status(try Komari.live(data))
        case .monitor:
            let snapshot = try JSONDecoder().decode(HubSnapshot.self, from: data)
            return .snapshot(try snapshot.dashboard(authenticated: authenticated, historyDays: retention))
        }
    }

    package func apply(to dashboard: inout Dashboard) {
        switch self {
        case .reports(let rows): dashboard.apply(rows)
        case .status(let values): dashboard.applyKomari(values)
        case .snapshot(var latest):
            if latest.nezhaV1 { latest.keepNezhaMetadata(from: dashboard) }
            dashboard = latest
        }
    }
}

struct Subscription: Codable {
    let type: String
    let scope: String
    let ids: [String]

    static func encode(_ ids: [String]) throws -> String {
        guard !ids.isEmpty, ids.count <= 500 else { throw PanelError.invalidData }
        let message = Subscription(type: "subscribe", scope: "all", ids: ids)
        return String(decoding: try JSONEncoder().encode(message), as: UTF8.self)
    }
}

struct LiveEvent: Decodable {
    let type: String
    let updates: [Report]?
}
