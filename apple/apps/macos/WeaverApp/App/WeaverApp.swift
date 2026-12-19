import SwiftUI
import AppKit

/// Ensures the app behaves as a regular, foregrounded macOS app even when
/// launched as a SwiftPM executable (which otherwise defaults to a background
/// activation policy and never shows its window).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct WeaverApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = CaptureController()

    init() {
        // Selection and focus follow the accent color. Graphite keeps them
        // neutral whatever the Mac's own accent is.
        UserDefaults.standard.set(-1, forKey: "AppleAccentColor")
    }

    var body: some Scene {
        Window("Weaver", id: "main") {
            ContentView()
                .environmentObject(controller)
                .environmentObject(controller.marks)
                .environmentObject(controller.saved)
                .environmentObject(controller.mapLocal)
                .environmentObject(controller.breakpoints)
                .frame(minWidth: 1100, minHeight: 700)
                .tint(.brand)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { controller.settingsSection = controller.settingsSection ?? .general }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("New Request…", action: controller.compose)
                    .keyboardShortcut("n")
                Button("Open Session or HAR…", action: controller.openSessionPanel)
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Session…", action: controller.saveSessionPanel)
                    .keyboardShortcut("s")
                    .disabled(controller.flows.isEmpty)
                Button("Close Session", action: controller.closeSession)
                    .disabled(controller.session == nil)
            }
        }
    }
}
