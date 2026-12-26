#if os(iOS)
import SwiftUI
import PulseCore
import Combine

@main
struct PulseApp: App {
    @State private var monitor = Monitor()
    var body: some Scene {
        WindowGroup { PulseRoot(monitor: monitor) }
    }
}

private struct PulseRoot: View {
    let monitor: Monitor
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        ZStack {
            if let panel = monitor.panel {
                Overview(panel: panel)
                    .background {
                        ForEach(monitor.library.visible) { entry in
                            PanelActivity(panel: entry.panel, active: phase == .active)
                        }
                    }
                    .id(monitor.sessionID)
            } else {
                ConnectionView()
            }
        }
        .environment(monitor)
        .environment(\.ambientMotion, phase == .active && !lowPower && !reduceMotion)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .tint(.pulse)
        .preferredColorScheme(appearance.scheme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: monitor.panel == nil)
        .alert("登录已过期", isPresented: Binding(
            get: { monitor.sessionExpired }, set: { monitor.sessionExpired = $0 }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text("已清除失效的登录信息。请在对应面板的设置中重新登录。")
        }
        .alert("无法保存设置", isPresented: Binding(
            get: { monitor.storageError != nil },
            set: { if !$0 { monitor.storageError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(monitor.storageError ?? "")
        }
    }
}

private struct PanelActivity: View {
    let panel: Panel
    let active: Bool
    @Environment(Monitor.self) private var monitor

    var body: some View {
        let refresh = active && monitor.failures[panel.url]?.deniesAccess != true
        Color.clear
            .task(id: refresh) {
                if refresh { await monitor.watch(panel) }
            }
            .task(id: active ? panel.account?.expires : nil) {
                guard active, let account = panel.account, !account.usesAPIKey else { return }
                do { try await Task.sleep(for: .seconds(max(0, account.expires.timeIntervalSinceNow))) }
                catch { return }
                if !Task.isCancelled { monitor.signOut(from: panel, expired: true) }
            }
            #if !targetEnvironment(simulator) || !DEBUG
            .task(id: active ? monitor.feed(for: panel) : nil) {
                if active, let feed = monitor.feed(for: panel) { await monitor.listen(feed) }
            }
            #endif
    }
}
#endif
