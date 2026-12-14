import Foundation
import WeaverCore

/// Hides the second copy of a replayed request.
///
/// A replay goes out from Weaver itself, so on iOS the packet tunnel (when it
/// is running and the CA is trusted) captures it again as ordinary traffic.
/// The store already shows the replay, so the tunnel's copy — same method,
/// URL and body, sent while the replay was in flight — is left out. Each
/// replay hides at most one captured flow.
public enum ReplayEchoFilter {
    /// Slack around the replay's send window for clock and polling skew.
    public static let tolerance: TimeInterval = 1

    /// `captured` without the flows that are echoes of `replays`.
    public static func removingEchoes(from captured: [Flow], of replays: [Flow], now: Date = Date()) -> [Flow] {
        guard !replays.isEmpty else { return captured }
        var unmatched = replays
        return captured.filter { flow in
            guard !flow.isReplay,
                  let index = unmatched.firstIndex(where: { isEcho(flow, of: $0, now: now) }) else { return true }
            unmatched.remove(at: index)
            return false
        }
    }

    static func isEcho(_ flow: Flow, of replay: Flow, now: Date) -> Bool {
        guard flow.method == replay.method,
              flow.url.absoluteString == replay.url.absoluteString else { return false }
        let start = replay.startedAt.addingTimeInterval(-tolerance)
        let end = (replay.completedAt ?? now).addingTimeInterval(tolerance)
        guard flow.startedAt >= start, flow.startedAt <= end else { return false }
        // The tunnel may cap large bodies, so compare what both kept.
        let sent = replay.requestBody ?? Data()
        let seen = flow.requestBody ?? Data()
        return seen.count <= sent.count && sent.prefix(seen.count) == seen
    }
}
