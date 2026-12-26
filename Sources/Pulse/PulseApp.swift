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
                // A rejected request needs a settings change or an explicit retry.
                let automaticRefresh = phase == .active && monitor.problem?.deniesAccess != true ? panel : nil
                Overview(panel: panel)
                    .id(monitor.sessionID)
                    .task(id: automaticRefresh) {
                        if let automaticRefresh { await monitor.watch(automaticRefresh) }
                    }
                    .task(id: phase == .active ? panel.account?.expires : nil) {
                        guard phase == .active, let account = panel.account else { return }
                        do { try await Task.sleep(for: .seconds(max(0, account.expires.timeIntervalSinceNow))) }
                        catch { return }
                        if !Task.isCancelled { monitor.signOut(from: panel, expired: true) }
                    }
                    #if !targetEnvironment(simulator) || !DEBUG
                    .task(id: phase == .active ? monitor.feed : nil) {
                        if phase == .active, let feed = monitor.feed { await monitor.listen(feed) }
                    }
                    #endif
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
            Text("已退出管理员账号。可以在「设置」中重新登录。")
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
#endif
