#if os(iOS)
import Foundation
import Combine
import WeaverCore

/// App-side view of what the tunnel extension captures. The extension is the
/// writer; this polls the shared App Group files and publishes connection
/// records (mirror of the extension's `TunnelCaptureRecord`) and decrypted
/// HTTP flows for the UI.
struct TunnelCaptureRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var startedAt: Date
    var proto: String
    var host: String
    var destIP: String
    var port: Int
    var bytesUp: Int
    var bytesDown: Int
    var note: String
    var closed: Bool
}

/// Navigation value for a tunnel connection. Wraps the UUID in its own type so
/// it doesn't collide with the `Flow.ID` (also a UUID) navigation destination
/// used by the in-app-proxy detail screen.
struct TunnelRecordID: Hashable {
    let value: UUID
}

@MainActor
final class TunnelCaptureReader: ObservableObject {
    /// Connection-level records (all TCP/UDP, incl. non-HTTP).
    @Published private(set) var records: [TunnelCaptureRecord] = []
    /// Decrypted HTTP(S) flows captured by the tunnel's MITM proxy.
    @Published private(set) var flowRecords: [SharedFlowRecord] = []

    private var timer: Timer?
    private var container: URL? { AppGroup.containerURL }
    private var capturesURL: URL? { container?.appendingPathComponent("captures.json") }
    private var flowsURL: URL? { container?.appendingPathComponent("flows.json") }

    /// Poll the shared files while a view is showing capture data.
    func startPolling() {
        guard timer == nil else { return }
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    private func reload() {
        if let url = capturesURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder.tunnelISO.decode([TunnelCaptureRecord].self, from: data) {
            let sorted = decoded.sorted { $0.startedAt > $1.startedAt }
            if sorted != records { records = sorted }
        }
        if let url = flowsURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder.tunnelISO.decode([SharedFlowRecord].self, from: data) {
            if decoded != flowRecords { flowRecords = decoded }
        }
    }

    /// Clear the capture in both processes: the extension empties its
    /// in-memory stores (otherwise its next write would restore the old
    /// records), and the shared files are removed now.
    func clear() {
        SharedCaptureSettings.post(SharedCaptureSettings.clearNotification)
        if let url = capturesURL { try? FileManager.default.removeItem(at: url) }
        if let url = flowsURL { try? FileManager.default.removeItem(at: url) }
        records = []
        flowRecords = []
    }
}

private extension JSONDecoder {
    static let tunnelISO: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
#endif
