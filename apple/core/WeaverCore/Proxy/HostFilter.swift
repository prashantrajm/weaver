import Foundation

/// Thread-safe host rules the proxy applies to each connection. Read on NIO
/// threads at CONNECT time, mutated from the UI.
///
/// - **Bypass**: tunnel without decryption. A pinned app keeps working and the
///   host stays out of the decrypted capture.
/// - **Block**: refuse the connection, so the request never leaves the device.
/// - **Allow**: when not empty, only matching hosts (or, on macOS, apps) are
///   captured. Everything else passes through untouched and unrecorded.
/// - **Map Local**: answer matching URLs with a local file (see `MapLocal`).
/// - **Breakpoints**: hold matching requests or responses for editing (see
///   `Breakpoints`).
///
/// Host patterns match either an exact host (`api.example.com`) or a wildcard
/// suffix (`*.example.com`, which also matches the apex `example.com`). App
/// entries match a process's name or bundle identifier, ignoring case.
public final class HostFilter: @unchecked Sendable {

    private let lock = NSLock()
    private var bypass: [String]
    private var block: [String] = []
    private var allowHosts: [String] = []
    private var allowApps: [String] = []
    private var isSkippingApple: Bool
    public let mapLocal = MapLocal()
    public let breakpoints = Breakpoints()

    public init(bypass: [String] = [], skipsAppleServices: Bool = false) {
        isSkippingApple = skipsAppleServices
        self.bypass = Self.normalize(bypass)
    }

    public var bypassPatterns: [String] { lock.withLock { bypass } }
    public var blockPatterns: [String] { lock.withLock { block } }
    public var allowPatterns: [String] { lock.withLock { allowHosts } }
    public var allowedApps: [String] { lock.withLock { allowApps } }

    /// Whether traffic to `AppleServices` is passed on without a record of it.
    public var skipsAppleServices: Bool {
        get { lock.withLock { isSkippingApple } }
        set { lock.withLock { isSkippingApple = newValue } }
    }

    /// The allow list names apps, so a connection can't be judged by its host
    /// alone: wait for its `ClientProcess` first.
    public var needsClientProcess: Bool { lock.withLock { !allowApps.isEmpty } }

    /// Like bypassing, but the connection isn't listed either: Apple's own
    /// services when they are skipped, and anything outside a non-empty allow
    /// list. `app` is the process that opened the connection, when known.
    public func shouldSkip(_ host: String, app: ClientProcess? = nil) -> Bool {
        let h = host.lowercased()
        return lock.withLock {
            if isSkippingApple, AppleServices.contains(h) { return true }
            if allowHosts.isEmpty, allowApps.isEmpty { return false }
            if allowHosts.contains(where: { Self.matches(pattern: $0, host: h) }) { return false }
            guard let app else { return true }
            let names = [app.name.lowercased(), app.bundleIdentifier?.lowercased()].compactMap { $0 }
            return !allowApps.contains { names.contains($0) }
        }
    }

    public func shouldBypass(_ host: String) -> Bool {
        let h = host.lowercased()
        return lock.withLock { bypass.contains { Self.matches(pattern: $0, host: h) } }
    }

    public func shouldBlock(_ host: String) -> Bool {
        let h = host.lowercased()
        return lock.withLock { block.contains { Self.matches(pattern: $0, host: h) } }
    }

    public func addBypass(_ pattern: String) {
        lock.withLock { Self.add(pattern, to: &bypass) }
    }

    public func removeBypass(_ pattern: String) {
        lock.withLock { bypass.removeAll { $0 == pattern.lowercased() } }
    }

    /// Replace the whole list at once (e.g. when another process changed it).
    public func replaceBypass(with list: [String]) {
        let normalized = Self.normalize(list)
        lock.withLock { bypass = normalized }
    }

    public func replaceBlock(with list: [String]) {
        let normalized = Self.normalize(list)
        lock.withLock { block = normalized }
    }

    public func replaceAllow(hosts: [String], apps: [String] = []) {
        let normalizedHosts = Self.normalize(hosts)
        let normalizedApps = Self.normalize(apps)
        lock.withLock {
            allowHosts = normalizedHosts
            allowApps = normalizedApps
        }
    }

    private static func add(_ pattern: String, to list: inout [String]) {
        let p = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        if !p.isEmpty, !list.contains(p) { list.append(p) }
    }

    /// Trimmed, lowercased and de-duplicated, keeping the first occurrence.
    public static func normalize(_ list: [String]) -> [String] {
        var out: [String] = []
        for raw in list { add(raw, to: &out) }
        return out
    }

    static func matches(pattern: String, host: String) -> Bool {
        if pattern.hasPrefix("*.") {
            let base = pattern.dropFirst(2)
            return host == base || host.hasSuffix("." + base)
        }
        return host == pattern
    }
}
