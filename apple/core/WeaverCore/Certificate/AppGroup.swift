import Foundation

/// The App Group shared by the iOS app and its packet-tunnel extension.
///
/// Both targets carry the identifier in their Info.plist under
/// `WeaverAppGroup`, filled in at build time from the `WEAVER_APP_GROUP` build
/// setting (see `apps/ios/project.yml`), so the group follows whatever bundle
/// ID the builder signs with instead of being hardcoded.
public enum AppGroup {
    public static let infoPlistKey = "WeaverAppGroup"

    /// The group identifier, or nil when this bundle doesn't declare one
    /// (e.g. the macOS app, or tests).
    public static let identifier: String? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }()

    /// The shared container directory, or nil without the entitlement.
    public static var containerURL: URL? {
        guard let identifier else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// Where the extension saves captured requests (see `CaptureWriter`).
    public static var captureURL: URL? {
        containerURL?.appendingPathComponent("Capture", isDirectory: true)
    }

    /// Files that Map Local rules answer with.
    public static var mapLocalURL: URL? {
        containerURL?.appendingPathComponent("Map Local", isDirectory: true)
    }

    /// Pauses the extension holds at breakpoints, and the app's answers.
    public static var breakpointsURL: URL? {
        containerURL?.appendingPathComponent("Breakpoints", isDirectory: true)
    }
}
