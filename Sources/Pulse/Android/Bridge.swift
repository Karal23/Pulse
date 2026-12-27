#if os(Android)
import Foundation
import Dispatch
import Synchronization
import PulseCore
import PulseJNI

// JNI references belong to the calling thread. Copy the request once, perform
// the Swift work off-thread, then hand one immutable snapshot back to Kotlin.
// Kotlin always invokes this entry point on Dispatchers.IO.
@_cdecl("Java_cc_pulsemonitor_pulse_Bridge_invoke")
public func invoke(_ env: UnsafeMutableRawPointer, _ receiver: UnsafeMutableRawPointer,
                   _ bytes: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
    let count = pulse_count(env, bytes)
    var input = Data(count: Int(count))
    input.withUnsafeMutableBytes { pulse_read(env, bytes, count, $0.baseAddress) }
    let result = Mutex(Data())
    let ready = DispatchSemaphore(value: 0)
    Task.detached { [input] in
        let response = await AndroidSession.shared.run(input)
        result.withLock { $0 = response }
        ready.signal()
    }
    ready.wait()
    let data = result.withLock { $0 }
    return data.withUnsafeBytes { pulse_write(env, $0.baseAddress, Int32($0.count)) }
}

typealias Object = [String: Any]

@MonitorActor final class AndroidSession {
    static let shared = AndroidSession()
    private var monitor: Monitor?
    private var foreground = false
    private var session: UUID?
    private var latest: Date?
    private var lastError: String?
    private var watchers = [URL: Task<Void, Never>]()
    private var feeds = [URL: (Monitor.Feed, Task<Void, Never>)]()
    private let manager = AndroidManager()
    private var themeRequest: (id: String, task: Task<ThemeRepository.Result, Error>)?

    func run(_ input: Data) async -> Data {
        var response: Object
        do {
            guard let request = try JSONSerialization.jsonObject(with: input) as? [String: String],
                  let operation = request["op"] else { throw PanelError.invalidData }
            if operation == "cancelTheme" {
                if let themeRequest, themeRequest.id == request["requestID"] { themeRequest.task.cancel() }
                return Data("{}".utf8)
            }
            if operation == "theme" || operation == "themeRepository" {
                // Theme requests never read or change the current session or its vault.
                do {
                    if operation == "themeRepository" {
                        let id = request["requestID"] ?? UUID().uuidString
                        themeRequest?.task.cancel()
                        let task = Task {
                            try await ThemeRepository.download(request["address"] ?? "", choice: request["choice"])
                        }
                        themeRequest = (id, task)
                        defer { if themeRequest?.id == id { themeRequest = nil } }
                        switch try await task.value {
                        case .theme(let theme): return try theme.document()
                        case .choices(let choices): return try JSONEncoder().encode(["choices": choices])
                        }
                    }
                    let theme = try PulseTheme.read(Data((request["document"] ?? "").utf8))
                    return try theme.document()
                } catch {
                    return try JSONSerialization.data(withJSONObject: ["error": error.localizedDescription])
                }
            }
            response = try await run(operation, request)
        } catch {
            let message = error is AdminError ? AdminError.message(error) : PanelError.message(for: error)
            response = ["error": message]
        }
        if let data = PanelKeychain.pending {
            response["vault"] = data.base64EncodedString()
            PanelKeychain.pending = nil
        }
        return (try? JSONSerialization.data(withJSONObject: response)) ?? Data(#"{"error":"读取面板数据失败"}"#.utf8)
    }

    private func run(_ operation: String, _ args: [String: String]) async throws -> Object {
        if operation == "restore", monitor == nil {
            if let value = args["book"], !value.isEmpty {
                guard let stored = Data(base64Encoded: value) else { throw PanelError.storage }
                PanelKeychain.restored = try PanelLibrary(data: stored)
            }
            monitor = Monitor()
            PanelKeychain.restored = PanelLibrary()
        }
        if operation == "stop", monitor == nil { return [:] }
        guard let monitor else { throw PanelError.storage }
        var result: Object = [:]
        let key = args["id"] ?? ""
        let sessionAtStart = monitor.sessionID
        switch operation {
        case "restore", "start":
            foreground = true
            if operation == "restore" {
                result["accents"] = PulseTheme.accents.map { ["name": $0.name, "light": $0.light, "dark": $0.dark] }
                result["presets"] = try PulseTheme.presets.map { try JSONSerialization.jsonObject(with: $0.document()) }
            }
        case "stop":
            foreground = false
            reconcile(monitor)
            return [:]
        case "snapshot":
            for entry in monitor.library.visible {
                if let account = entry.panel.account, !account.usesAPIKey, account.expires <= .now {
                    monitor.signOut(from: entry.panel, expired: true)
                }
            }
            reconcile(monitor)
            if monitor.lastContact == latest, monitor.problem?.localizedDescription == lastError,
               !monitor.sessionExpired, monitor.storageError == nil, sessionAtStart == monitor.sessionID {
                return [:]
            }
        case "identify":
            let input = try Panel(address: args["address"] ?? "", userAgent: args["agent"] ?? "")
            let (panel, _) = try await monitor.client.identify(input, forLogin: true)
            return ["loginBackend": panel.backend.rawValue]
        case "connect":
            let kind = PanelKind(rawValue: args["backend"] ?? "")
            let login = args["login"] == "true"
            let editing = args["editing"] == "true" ? monitor.panel : nil
            let address = args["address"] ?? ""
            let agent = args["agent"] ?? ""
            let secret = args["password"] ?? ""
            let nickname = args["nickname"] ?? ""
            var panel: Panel
            if let editing, editing.addressLabel == address, kind == editing.backend {
                panel = try editing.updating(address: address, password: args["keepSecret"] == "true" && secret.isEmpty ? editing.password : secret,
                                             userAgent: agent, backend: editing.backend, nickname: nickname)
            } else {
                panel = try Panel(address: address, password: secret, userAgent: agent, backend: kind ?? .cf, nickname: nickname)
            }
            var initial: Dashboard?
            if kind == nil { (panel, initial) = try await monitor.client.identify(panel, forLogin: login) }
            if panel.backend == .nezha && login && kind == nil {
                return ["loginBackend": panel.backend.rawValue]
            }
            if login {
                panel = try await monitor.client.login(panel, username: args["user"] ?? "",
                    password: args["credential"] ?? "", code: args["code"] ?? "", apiKey: args["apiKey"] == "true",
                    viewer: args["viewer"] == "true")
            }
            do { try await monitor.connect(panel, replacing: editing?.url, initial: initial) }
            catch PanelError.access where panel.backend == .nezha && panel.account == nil {
                return ["loginBackend": panel.backend.rawValue]
            }
        case "pin":
            monitor.togglePin(key)
        case "select":
            let id = monitor.library.entries.first { $0.id.absoluteString == key }?.id
            guard key.isEmpty || id != nil else { throw PanelError.missing }
            monitor.select(id)
        case "group":
            monitor.selectGroup(args["group"])
        case "manage", "saveNode", "addNode", "deleteNode", "order", "site", "saveSite", "usage",
             "assignments", "saveAssignments", "nodeConfiguration":
            guard args["session"] == monitor.sessionID.uuidString, !monitor.combined,
                  let panel = monitor.panel else { throw AdminError.expired }
            do {
                result = try await manager.run(operation, args, monitor: monitor, panel: panel)
            } catch {
                result["error"] = monitor.adminMessage(error, from: panel)
            }
        case "signOut":
            if let panel = monitor.panel { monitor.signOut(from: panel) }
        case "remove":
            guard let entry = monitor.library.entries.first(where: { $0.id.absoluteString == key }) else {
                throw PanelError.missing
            }
            try monitor.forget(entry.panel)
        case "refresh":
            await monitor.refresh()
        case "lines":
            result["failedLines"] = await monitor.loadLines(force: args["force"] == "true")
        case "history":
            guard let dashboard = monitor.dashboard, let server = dashboard.server(id: key),
                  let target = monitor.context(for: server),
                  let period = Period(rawValue: Int(args["hours"] ?? "") ?? 0) else { throw PanelError.missing }
            let series = try await target.store.load(id: target.id, period: period,
                force: args["force"] == "true", capacities: server.metrics)
            guard monitor.sessionID == sessionAtStart else { throw CancellationError() }
            monitor.recordLines(series, for: server)
            var interval: DateInterval?
            if let start = args["start"].flatMap(Double.init), start.isFinite,
               let width = args["duration"].flatMap(Double.init), (0...604_800).contains(width) {
                interval = DateInterval(start: Date(timeIntervalSince1970: start), duration: width)
            }
            result["history"] = AndroidViewData.history(series, server: server, dashboard: dashboard,
                                                        probe: args["probe"], interval: interval)
        default:
            throw PanelError.invalidData
        }

        reconcile(monitor)
        latest = monitor.lastContact
        lastError = monitor.problem?.localizedDescription
        result["state"] = AndroidViewData.state(monitor)
        if let issue = monitor.storageError { result["error"] = issue; monitor.storageError = nil }
        if monitor.sessionExpired { result["error"] = "登录已过期，请重新登录。"; monitor.sessionExpired = false }
        return result
    }

    // A single owner for foreground polling, live sockets, and their cancellation.
    private func reconcile(_ monitor: Monitor) {
        if session != monitor.sessionID { manager.reset() }
        if session != monitor.sessionID || !foreground {
            watchers.values.forEach { $0.cancel() }
            feeds.values.forEach { $0.1.cancel() }
            watchers.removeAll()
            feeds.removeAll()
            session = monitor.sessionID
        }
        guard foreground else { return }
        for item in monitor.library.visible {
            let panel = item.panel
            if monitor.failures[item.id]?.deniesAccess == true {
                watchers.removeValue(forKey: item.id)?.cancel()
                feeds.removeValue(forKey: item.id)?.1.cancel()
                continue
            }
            if watchers[item.id] == nil {
                watchers[item.id] = Task { await monitor.watch(panel) }
            }
            #if DEBUG
            if item.id.host()?.hasSuffix(".test") == true { continue }
            #endif
            let feed = monitor.feed(for: panel)
            if feeds[item.id]?.0 != feed {
                feeds.removeValue(forKey: item.id)?.1.cancel()
                if let feed { feeds[item.id] = (feed, Task { await monitor.listen(feed) }) }
            }
        }
    }
}
#endif
