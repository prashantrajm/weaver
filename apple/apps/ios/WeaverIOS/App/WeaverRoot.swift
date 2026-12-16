#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Root of the iOS app. The Xcode app shell in `apps/ios` renders this from its
/// `@main` `App`; keeping it here lets the whole UI live in the shared SwiftPM
/// library and build with `swift build`.
///
/// Capture runs through the packet-tunnel extension, driven by
/// `TunnelController` (Traffic's Start/Stop button and Settings ▸ Capture).
/// Settings also hosts the setup guide, certificates, and the secondary Wi-Fi
/// proxy.
/// Liquid Glass is system-provided — the floating tab bar, toolbars, and search
/// field render on glass automatically; we add custom `glassEffect` surfaces only
/// for app-specific chrome (the capture control, filter chips).
public struct WeaverRootView: View {
    @StateObject private var store = IOSCaptureStore()
    @StateObject private var inspector = InspectorViewModel()
    @StateObject private var captures = TunnelCaptureReader()
    @StateObject private var tunnel = TunnelController()
    @AppStorage(AppearanceMode.storageKey) private var appearance: AppearanceMode = .system

    public init() {}

    public var body: some View {
        TabView {
            Tab("Traffic", systemImage: "arrow.left.arrow.right") {
                TrafficScreen()
            }
            Tab("Saved", systemImage: "bookmark") {
                SavedRequestsScreen()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsScreen()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .preferredColorScheme(appearance.colorScheme)
        .environmentObject(store)
        .environmentObject(store.marks)
        .environmentObject(store.saved)
        .modifier(SavedRequestsAlert(saved: store.saved))
        .environmentObject(inspector)
        .environmentObject(captures)
        .environmentObject(tunnel)
        .task {
            // The CA is exported to the App Group here; the tunnel needs it to
            // decrypt, so capture controls stay disabled until it's ready.
            await store.bootstrap()
            await tunnel.refresh()
            // Verification hook: `SIMCTL_CHILD_WEAVER_SELFTEST=1` (or the
            // env var on device) auto-runs the in-app proxy self-test on launch
            // so the decrypt pipeline can be confirmed without manual taps.
            if ProcessInfo.processInfo.environment["WEAVER_SELFTEST"] == "1" {
                store.runSelfTest()
            }
        }
    }
}

private struct SavedRequestsAlert: ViewModifier {
    @ObservedObject var saved: SavedRequests

    func body(content: Content) -> some View {
        content.alert("Saved Requests", isPresented: Binding(get: { saved.errorMessage != nil },
                                                             set: { if !$0 { saved.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(saved.errorMessage ?? "")
        }
    }
}
#endif
