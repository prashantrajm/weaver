import SwiftUI
import AppKit
import WeaverMCP

/// Ensures the app behaves as a regular, foregrounded macOS app even when
/// launched as a SwiftPM executable (which otherwise defaults to a background
/// activation policy and never shows its window).
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let isHeadless = HeadlessLaunch(arguments: CommandLine.arguments) != nil

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard isHeadless else { return }
        // An assistant may only start Weaver after the user allowed assistants.
        guard UserDefaults.standard.bool(forKey: MCPService.enabledKey) else {
            FileHandle.standardError.write(Data("Weaver: turn on Settings › AI Assistants › Allow AI assistants first.\n".utf8))
            exit(78)
        }
        NSApp.setActivationPolicy(.accessory)
        AppWindow.keepHidden()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isHeadless else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AppWindow.isHidden }

    /// Opening Weaver while it runs headless shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard AppWindow.isHidden else { return true }
        AppWindow.show()
        return false
    }
}

/// The main window, which a headless run keeps out of sight until an
/// assistant asks to show it.
@MainActor
enum AppWindow {
    private(set) static var isHidden = false
    /// Called when the window first shows, to end the headless run.
    static var onShow: (() -> Void)?
    private static var observer: NSObjectProtocol?

    static func keepHidden() {
        isHidden = true
        // SwiftUI opens the window on its own schedule, so hide it whenever it shows.
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil,
                                                          queue: .main) { _ in
            MainActor.assumeIsolated {
                for window in NSApp.windows where window.isVisible { window.orderOut(nil) }
            }
        }
    }

    static func show() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        isHidden = false
        onShow?()
        onShow = nil
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI keeps hidden helper windows too; the scene's window carries its id.
        let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
            ?? NSApp.windows.first { $0.styleMask.contains(.titled) }
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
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
                .environmentObject(controller.mcp)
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
