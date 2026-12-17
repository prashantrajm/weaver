import Foundation

/// Breakpoint pauses passed between the iOS packet-tunnel extension, which
/// holds them, and the app, which edits and answers them.
///
/// The extension writes every waiting pause to one file and posts
/// `pausedNotification`. The app writes each answer to its own file and posts
/// `decidedNotification`; the extension applies and deletes it.
public final class SharedBreakpoints: @unchecked Sendable {
    public static let pausedNotification = "com.weaver.ios.breakpoints-paused"
    public static let decidedNotification = "com.weaver.ios.breakpoints-decided"

    public let directory: URL
    private var pausedURL: URL { directory.appendingPathComponent("paused.json") }
    private var decisionsURL: URL { directory.appendingPathComponent("Decisions", isDirectory: true) }

    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: - Extension

    /// Relay `breakpoints` through the shared files until the returned
    /// observation is released. Leftovers from an earlier run are cleared.
    /// `onChange` gets the waiting pauses on `queue` after each publish.
    public func serve(_ breakpoints: Breakpoints, queue: DispatchQueue,
                      onChange: (@Sendable ([BreakpointHit]) -> Void)? = nil) -> SharedCaptureSettings.Observation? {
        try? FileManager.default.removeItem(at: decisionsURL)
        publish([])
        onChange?([])
        breakpoints.observe { [weak self] hits in
            queue.async {
                self?.publish(hits)
                onChange?(hits)
            }
        }
        return SharedCaptureSettings.observe(Self.decidedNotification, queue: queue) { [weak self] in
            guard let self else { return }
            for (id, decision) in self.takeDecisions() { breakpoints.resolve(id, with: decision) }
        }
    }

    func publish(_ hits: [BreakpointHit]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(hits) else { return }
        try? data.write(to: pausedURL, options: .atomic)
        SharedCaptureSettings.post(Self.pausedNotification)
    }

    func takeDecisions() -> [(UUID, BreakpointDecision)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: decisionsURL, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            defer { try? FileManager.default.removeItem(at: file) }
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: file),
                  let decision = try? JSONDecoder().decode(BreakpointDecision.self, from: data) else { return nil }
            return (id, decision)
        }
    }

    // MARK: - App

    /// What the extension is holding now.
    public func paused() -> [BreakpointHit] {
        (try? Data(contentsOf: pausedURL)).flatMap { try? JSONDecoder().decode([BreakpointHit].self, from: $0) } ?? []
    }

    public func decide(_ id: UUID, _ decision: BreakpointDecision) throws {
        try FileManager.default.createDirectory(at: decisionsURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(decision).write(to: decisionsURL.appendingPathComponent("\(id.uuidString).json"),
                                                 options: .atomic)
        SharedCaptureSettings.post(Self.decidedNotification)
    }
}
