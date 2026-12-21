import Foundation

/// How Weaver was asked to start in the background for an assistant:
/// `Weaver --headless [--owner-pid N]`.
public struct HeadlessLaunch: Equatable, Sendable {
    public static let flag = "--headless"
    static let ownerFlag = "--owner-pid"

    /// The helper that started Weaver. Weaver quits after it and every other
    /// helper that connected have gone.
    public var ownerPID: pid_t?

    public init(ownerPID: pid_t? = nil) {
        self.ownerPID = ownerPID
    }

    public init?(arguments: [String]) {
        guard arguments.contains(Self.flag) else { return nil }
        let owner = arguments.firstIndex(of: Self.ownerFlag)
            .flatMap { arguments.indices.contains($0 + 1) ? pid_t(arguments[$0 + 1]) : nil }
        self.init(ownerPID: owner.flatMap { $0 > 0 ? $0 : nil })
    }

    public var arguments: [String] {
        [Self.flag] + (ownerPID.map { [Self.ownerFlag, String($0)] } ?? [])
    }
}

/// Watches the helper processes using a headless Weaver and calls `onEmpty`
/// once the last one exits and none comes back within `grace`.
@MainActor
public final class ClientWatch {
    private var sources: [pid_t: DispatchSourceProcess] = [:]
    private var countdown: Task<Void, Never>?
    private let grace: Duration
    private let onEmpty: @MainActor () -> Void

    public init(grace: Duration = .seconds(3), onEmpty: @escaping @MainActor () -> Void) {
        self.grace = grace
        self.onEmpty = onEmpty
    }

    public var clientCount: Int { sources.count }

    public func watch(_ pid: pid_t) {
        guard pid > 0, sources[pid] == nil else { return }
        countdown?.cancel()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.ended(pid) }
        }
        sources[pid] = source
        source.resume()
        // It may have exited before the source was armed.
        if kill(pid, 0) != 0, errno == ESRCH { ended(pid) }
    }

    public func stop() {
        countdown?.cancel()
        sources.values.forEach { $0.cancel() }
        sources.removeAll()
    }

    private func ended(_ pid: pid_t) {
        guard let source = sources.removeValue(forKey: pid) else { return }
        source.cancel()
        guard sources.isEmpty else { return }
        countdown?.cancel()
        countdown = Task { [weak self, grace] in
            try? await Task.sleep(for: grace)
            guard let self, !Task.isCancelled, self.sources.isEmpty else { return }
            self.onEmpty()
        }
    }
}
