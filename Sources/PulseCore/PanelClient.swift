import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

package struct PanelClient: Sendable {
    private let session: URLSession

    package init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }

    package func dashboard(_ panel: Panel) async throws -> Dashboard {
        try await fetch(panel.request("servers"))
    }

    // Public /servers responses don't say whether a restored token still works.
    package func isSignedIn(_ panel: Panel) async throws -> Bool {
        struct Configuration: Decodable { let authorization: Bool }
        guard panel.account != nil else { return false }
        let config: Configuration = try await fetch(panel.request("config"))
        return config.authorization
    }

    package func history(_ panel: Panel, id: String, period: Period) async throws -> [Sample] {
        let request = panel.request("history/all", query: [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "hours", value: String(period.rawValue))
        ])
        let rows: [Sample] = try await fetch(request)
        var seen = Set<Date>()
        return rows.filter { seen.insert($0.date).inserted }.sorted { $0.date < $1.date }
    }

    private struct Rejection: Decodable { let error: String }

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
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
        if (300..<400).contains(http.statusCode) { throw PanelError.redirect }
        return (data, http)
    }

    private func fetch<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, http) = try await response(for: request)
        switch http.statusCode {
        case 200:
            do { return try JSONDecoder().decode(T.self, from: data) }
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

    package func listen(_ panel: Panel, ids: [String],
                        receive: @Sendable ([Report]) async -> Void) async throws {
        let subscription = try Subscription.encode(ids)
        let socket = session.webSocketTask(with: panel.request("ws", webSocket: true))
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        try await withTaskCancellationHandler {
            try await socket.send(.string(subscription))
            while !Task.isCancelled {
                let data: Data
                switch try await socket.receive() {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: continue
                }
                let event = try JSONDecoder().decode(LiveEvent.self, from: data)
                if event.type == "batchUpdate", let reports = event.updates {
                    await receive(reports)
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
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
