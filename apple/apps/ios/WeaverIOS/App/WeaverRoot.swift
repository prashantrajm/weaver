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
/// The whole interface is Weaver's own: `Dock` stands in for the tab bar and
/// `screen(_:)` for the navigation bar. `TabView` only keeps each section alive.
public struct WeaverRootView: View {
    @StateObject private var store = IOSCaptureStore()
    @StateObject private var inspector = InspectorViewModel()
    @StateObject private var captures = TunnelCaptureReader()
    @StateObject private var tunnel = TunnelController()
    @AppStorage(AppearanceMode.storageKey) private var appearance: AppearanceMode = .dark
    @StateObject private var navigator = Navigator()
    @State private var isTyping = false

    public init() {}

    public var body: some View {
        TabView(selection: $navigator.section) {
            Tab(value: Navigator.Section.traffic) {
                TrafficScreen().toolbarVisibility(.hidden, for: .tabBar)
            }
            Tab(value: Navigator.Section.saved) {
                SavedRequestsScreen().toolbarVisibility(.hidden, for: .tabBar)
            }
            Tab(value: Navigator.Section.settings) {
                SettingsScreen().toolbarVisibility(.hidden, for: .tabBar)
            }
        }
        .overlay(alignment: .bottom) {
            if navigator.isAtRoot, !isTyping {
                Dock().transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
        .animation(.snappy(duration: 0.3), value: navigator.isAtRoot)
        .background { Color.canvas.ignoresSafeArea() }
        .tint(.ink)
        .preferredColorScheme(appearance.colorScheme)
        .environmentObject(store)
        .environmentObject(store.marks)
        .environmentObject(store.saved)
        .environmentObject(store.mapLocal)
        .environmentObject(store.breakpoints)
        .modifier(PausedBreakpoints(store: store.breakpoints))
        .modifier(SavedRequestsAlert(saved: store.saved))
        .environmentObject(inspector)
        .environmentObject(captures)
        .environmentObject(tunnel)
        .environmentObject(navigator)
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
