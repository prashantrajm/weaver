import Foundation
#if canImport(notify)
import notify
#endif

/// Capture settings shared between two processes: the iOS app (which edits
/// them) and its packet-tunnel extension (which applies them to live capture).
///
/// Values live in the App Group's `UserDefaults` suite so both processes read
/// the same store. A change is announced with a Darwin notification, which
/// carries no payload: the receiver re-reads the suite. A second notification
/// asks the extension to drop what it has captured so far.
public final class SharedCaptureSettings: @unchecked Sendable {

    /// Posted after any setting changes.
    public static let changedNotification = "com.weaver.ios.capture-settings-changed"
    /// Posted when the user clears the capture.
    public static let clearNotification = "com.weaver.ios.capture-clear"

    private enum Key {
        static let bypass = "capture.bypassPatterns"
        static let block = "capture.blockPatterns"
        static let allow = "capture.allowPatterns"
        static let mapLocal = "capture.mapLocalRules"
        static let breakpoints = "capture.breakpointRules"
        static let blockHTTP3 = "capture.blockHTTP3"
        static let skipApple = "capture.skipAppleServices"
        static let recording = "capture.isRecording"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Settings stored in an App Group suite, or nil if the group isn't
    /// available to this process (missing entitlement).
    public convenience init?(appGroup: String) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return nil }
        self.init(defaults: defaults)
    }

    /// Hosts to tunnel without decryption. Empty by default.
    public var bypassPatterns: [String] {
        get { defaults.stringArray(forKey: Key.bypass) ?? [] }
        set { defaults.set(newValue, forKey: Key.bypass) }
    }

    /// Hosts refused outright. Empty by default.
    public var blockPatterns: [String] {
        get { defaults.stringArray(forKey: Key.block) ?? [] }
        set { defaults.set(newValue, forKey: Key.block) }
    }

    /// When not empty, the only hosts captured. Empty by default.
    public var allowPatterns: [String] {
        get { defaults.stringArray(forKey: Key.allow) ?? [] }
        set { defaults.set(newValue, forKey: Key.allow) }
    }

    /// Map Local rules. Their files are named inside `AppGroup.mapLocalURL`.
    public var mapLocalRules: [MapLocalRule] {
        get {
            defaults.data(forKey: Key.mapLocal)
                .flatMap { try? JSONDecoder().decode([MapLocalRule].self, from: $0) } ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.mapLocal) }
    }

    public var breakpointRules: [BreakpointRule] {
        get {
            defaults.data(forKey: Key.breakpoints)
                .flatMap { try? JSONDecoder().decode([BreakpointRule].self, from: $0) } ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.breakpoints) }
    }

    /// Strip h3 `Alt-Svc` so clients stay on TCP. On by default, matching
    /// `HTTP3Policy.blockHTTP3`.
    public var blockHTTP3: Bool {
        get { defaults.object(forKey: Key.blockHTTP3) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.blockHTTP3) }
    }

    /// Leave Apple's own services out of the capture. On by default.
    public var skipAppleServices: Bool {
        get { defaults.object(forKey: Key.skipApple) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.skipApple) }
    }

    /// Whether new requests are recorded. On by default.
    public var isRecording: Bool {
        get { defaults.object(forKey: Key.recording) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.recording) }
    }

    /// Push the stored values into the live proxy state of this process.
    public func apply(to filter: HostFilter) {
        filter.replaceBypass(with: bypassPatterns)
        filter.replaceBlock(with: blockPatterns)
        filter.replaceAllow(hosts: allowPatterns)
        filter.mapLocal.replace(with: mapLocalRules)
        filter.breakpoints.replace(with: breakpointRules)
        filter.skipsAppleServices = skipAppleServices
        HTTP3Policy.blockHTTP3.value = blockHTTP3
    }

    // MARK: - Cross-process signals

    /// Announce a Darwin notification to every process observing `name`.
    public static func post(_ name: String) {
        #if canImport(notify)
        notify_post(name)
        #endif
    }

    /// Run `handler` on `queue` each time `name` is posted. Keep the returned
    /// observation alive for as long as you want callbacks.
    public static func observe(_ name: String, queue: DispatchQueue,
                               handler: @escaping @Sendable () -> Void) -> Observation? {
        #if canImport(notify)
        var token: Int32 = 0
        let status = notify_register_dispatch(name, &token, queue) { _ in handler() }
        guard status == UInt32(NOTIFY_STATUS_OK) else { return nil }
        return Observation(token: token)
        #else
        return nil
        #endif
    }

    /// A registered Darwin-notification observer; cancelled on deinit.
    public final class Observation: @unchecked Sendable {
        private let token: Int32
        fileprivate init(token: Int32) { self.token = token }
        deinit {
            #if canImport(notify)
            notify_cancel(token)
            #endif
        }
    }
}
