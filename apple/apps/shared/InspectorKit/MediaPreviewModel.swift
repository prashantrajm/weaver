import AVFoundation
import Combine

/// Plays a captured audio or video body. AVFoundation needs a file, so the
/// body is written to a temporary one that is deleted with the model.
@MainActor
public final class MediaPreviewModel: ObservableObject {
    public enum Phase {
        case loading
        case ready(AVPlayer)
        case failed(String)
    }

    @Published public private(set) var phase: Phase = .loading
    /// "1920×1080 · 0:42 · 3.1 MB"
    @Published public private(set) var summary: String

    private let data: Data
    private let contentType: String?
    private var file: TemporaryFile?

    public init(data: Data, contentType: String?) {
        self.data = data
        self.contentType = contentType
        summary = FlowPresentation.byteString(data.count)
    }

    public func load() async {
        guard file == nil else { return }
        do {
            let data = data, fileExtension = BodyPreview.fileExtension(data, contentType: contentType)
            let file = try await Task.detached(priority: .userInitiated) {
                try TemporaryFile(data, fileExtension: fileExtension)
            }.value
            self.file = file
            let asset = AVURLAsset(url: file.url)
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            guard playable else { throw CocoaError(.fileReadCorruptFile) }
            var parts: [String] = []
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                let shown = size.applying(transform)   // portrait video is stored rotated
                parts.append("\(Int(abs(shown.width)))×\(Int(abs(shown.height)))")
            }
            if duration.isNumeric {
                parts.append(Duration.seconds(duration.seconds).formatted(.time(pattern: .minuteSecond)))
            }
            summary = (parts + [FlowPresentation.byteString(data.count)]).joined(separator: " · ")
            phase = .ready(AVPlayer(url: file.url))
        } catch {
            phase = .failed("Can't play this file. It may be one piece of a longer stream, cut off at the capture size limit, or in a format the system doesn't support.")
        }
    }

    public func pause() {
        if case .ready(let player) = phase { player.pause() }
    }
}

/// A file that is deleted when the last reference goes away.
private final class TemporaryFile: Sendable {
    let url: URL

    /// Emptied once per launch: a crash would leave captured media behind.
    private static let directory: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "WeaverMediaPreview")
        try? FileManager.default.removeItem(at: url)
        return url
    }()

    init(_ data: Data, fileExtension: String) throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        url = Self.directory.appending(path: "\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}
