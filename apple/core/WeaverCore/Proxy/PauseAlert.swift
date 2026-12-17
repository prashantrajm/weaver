import Foundation

/// The notification the iOS tunnel posts when it holds a pause, and the
/// names the app needs to answer it from the notification.
public enum PauseAlert {
    public static let category = "com.weaver.breakpoint"
    public static let resumeAction = "resume"
    public static let dropAction = "drop"
    static let pauseKey = "pause"

    public static func title(for hit: BreakpointHit) -> String {
        switch hit.stage {
        case .request: "Request paused"
        case .response: "Response paused"
        }
    }

    /// "GET example.com/path", led by the status at the response stage.
    public static func body(for hit: BreakpointHit) -> String {
        let url = URL(string: hit.request.url)
        let target = url.map { ($0.host ?? "") + $0.path } ?? hit.request.url
        let line = "\(hit.request.method) \(target)"
        guard let status = hit.response?.statusCode else { return line }
        return "\(status) · \(line)"
    }

    public static func userInfo(for hit: BreakpointHit) -> [String: String] {
        [pauseKey: hit.id.uuidString]
    }

    public static func pauseID(in userInfo: [AnyHashable: Any]) -> UUID? {
        (userInfo[pauseKey] as? String).flatMap(UUID.init(uuidString:))
    }
}
