import Foundation
import NIO
import NIOHTTP1
import AsyncHTTPClient
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Answer requests to a matching URL with a local file instead of the server.
///
/// `url` is a pattern where `*` stands for any run of characters. Without a
/// scheme it matches both http and https; without a `?` the query is ignored.
/// Matching ignores case.
public struct MapLocalRule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    /// Nil matches any method.
    public var method: String?
    public var url: String
    /// An absolute path, or a name inside `MapLocal.directory`.
    public var file: String
    public var statusCode: Int
    /// Nil guesses from the file's extension.
    public var contentType: String?

    public init(id: UUID = UUID(), isEnabled: Bool = true, method: String? = nil, url: String,
                file: String, statusCode: Int = 200, contentType: String? = nil) {
        self.id = id
        self.isEnabled = isEnabled
        self.method = method
        self.url = url
        self.file = file
        self.statusCode = statusCode
        self.contentType = contentType
    }

    public func matches(method: String, url: URL) -> Bool {
        if let wanted = self.method, !wanted.isEmpty, wanted.uppercased() != method.uppercased() { return false }
        var pattern = self.url.trimmingCharacters(in: .whitespaces).lowercased()
        guard !pattern.isEmpty else { return false }
        var target = url.absoluteString.lowercased()
        if let fragment = target.firstIndex(of: "#") { target = String(target[..<fragment]) }
        if !pattern.contains("://"), let scheme = target.range(of: "://") {
            target = String(target[scheme.upperBound...])
        }
        if !pattern.contains("?"), let query = target.firstIndex(of: "?") {
            target = String(target[..<query])
        }
        // `example.com` means its root, as a browser would read it.
        let afterScheme = pattern.range(of: "://").map { pattern[$0.upperBound...] } ?? pattern[...]
        if !afterScheme.contains("/"), !afterScheme.contains("*") { pattern += "/" }
        return Self.glob(Array(pattern.utf8), Array(target.utf8))
    }

    /// `*` matches any run of bytes, everything else matches itself.
    static func glob(_ pattern: [UInt8], _ text: [UInt8]) -> Bool {
        let star = UInt8(ascii: "*")
        var p = 0, t = 0
        var lastStar = -1, resume = 0
        while t < text.count {
            if p < pattern.count, pattern[p] != star, pattern[p] == text[t] {
                p += 1; t += 1
            } else if p < pattern.count, pattern[p] == star {
                lastStar = p; resume = t; p += 1
            } else if lastStar >= 0 {
                p = lastStar + 1; resume += 1; t = resume
            } else {
                return false
            }
        }
        while p < pattern.count, pattern[p] == star { p += 1 }
        return p == pattern.count
    }
}

/// The Map Local rules the proxy applies. Read on NIO threads, replaced from
/// the UI.
public final class MapLocal: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRules: [MapLocalRule] = []
    private var storedDirectory: URL?

    public init(directory: URL? = nil) {
        storedDirectory = directory
    }

    public var rules: [MapLocalRule] { lock.withLock { storedRules } }

    /// Where rule files given by name live.
    public var directory: URL? {
        get { lock.withLock { storedDirectory } }
        set { lock.withLock { storedDirectory = newValue } }
    }

    public func replace(with rules: [MapLocalRule]) {
        lock.withLock { storedRules = rules }
    }

    /// The first enabled rule for the request.
    public func rule(for method: String, url: URL) -> MapLocalRule? {
        lock.withLock { storedRules.first { $0.isEnabled && $0.matches(method: method, url: url) } }
    }

    public func fileURL(for rule: MapLocalRule) -> URL {
        let file = (rule.file as NSString).expandingTildeInPath
        if file.hasPrefix("/") { return URL(fileURLWithPath: file) }
        return (directory ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent(file)
    }

    /// The file as a response, read now so edits show on the next request.
    func response(for rule: MapLocalRule, method: String) throws -> HTTPClientResponse {
        let url = fileURL(for: rule)
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw MapLocalError(path: url.path, reason: error.localizedDescription)
        }
        var headers = HTTPHeaders()
        headers.add(name: "Content-Type", value: rule.contentType.flatMap { $0.isEmpty ? nil : $0 }
                        ?? Self.contentType(forExtension: url.pathExtension))
        headers.add(name: "Content-Length", value: "\(data.count)")
        let status = HTTPResponseStatus(statusCode: rule.statusCode)
        let body: HTTPClientResponse.Body = method == "HEAD" ? .init() : .stream(DataChunks(data: data))
        return HTTPClientResponse(version: .http1_1, status: status, headers: headers, body: body)
    }

    public static func contentType(forExtension ext: String) -> String {
        #if canImport(UniformTypeIdentifiers)
        if let mime = UTType(filenameExtension: ext.lowercased())?.preferredMIMEType {
            return mime.hasPrefix("text/") || mime == "application/json" ? "\(mime); charset=utf-8" : mime
        }
        #endif
        return "application/octet-stream"
    }

    /// A file extension for a response body of `contentType`.
    public static func fileExtension(forContentType contentType: String?) -> String {
        let mime = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        if mime.hasSuffix("+json") { return "json" }
        #if canImport(UniformTypeIdentifiers)
        if !mime.isEmpty, let ext = UTType(mimeType: mime)?.preferredFilenameExtension { return ext }
        #endif
        return mime.hasPrefix("text/") ? "txt" : "bin"
    }
}

struct MapLocalError: Error, CustomStringConvertible {
    let path: String
    let reason: String
    var description: String { "Map Local couldn't read \(path): \(reason)" }
}

/// A file's bytes handed out in pieces, so a mapped file isn't copied whole.
private struct DataChunks: AsyncSequence, Sendable {
    typealias Element = ByteBuffer
    static let size = 64 * 1024
    let data: Data

    struct AsyncIterator: AsyncIteratorProtocol {
        let data: Data
        var offset = 0
        mutating func next() async -> ByteBuffer? {
            guard offset < data.count else { return nil }
            let end = Swift.min(offset + DataChunks.size, data.count)
            defer { offset = end }
            return ByteBuffer(bytes: data[data.startIndex + offset ..< data.startIndex + end])
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(data: data) }
}
