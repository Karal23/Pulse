#if os(iOS)
import SwiftUI
import PulseCore

@main
struct PulseApp: App {
    @State private var monitor = Monitor()
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some Scene {
        WindowGroup {
            Group {
                if let panel = monitor.panel {
                    Overview(panel: panel)
                        .id(monitor.sessionID)
                        .task(id: phase == .active ? panel : nil) {
                            if phase == .active { await monitor.watch(panel) }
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
            .tint(.pulse)
            .preferredColorScheme(appearance.scheme)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: monitor.panel == nil)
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
}
#endif
