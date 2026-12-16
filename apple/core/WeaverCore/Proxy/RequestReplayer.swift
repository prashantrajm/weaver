import Foundation
import NIOCore
import NIOHTTP1
import AsyncHTTPClient

/// Sends a request built in the request editor straight to its server (not
/// through the capture proxy) and records the reply the way the proxy records
/// captured traffic: redirects aren't followed (each hop is its own exchange)
/// and the body is kept as the server sent it (still encoded), so the
/// inspector shows a replay exactly like a captured flow.
public enum RequestReplayer {
    /// What came back for one replayed request.
    public struct Response: Sendable {
        public var statusCode: Int?
        public var headers: [HTTPHeader]
        public var body: Data?
        public var httpVersion: String?
        public var error: String?
        public var advertisesHTTP3 = false
        public var completedAt: Date

        /// Copies the reply into `flow` (its request side is already set).
        public func apply(to flow: Flow) {
            flow.statusCode = statusCode
            flow.responseHeaders = headers
            flow.responseBody = body
            if let httpVersion { flow.httpVersion = httpVersion }
            flow.serverAdvertisedHTTP3 = advertisesHTTP3
            flow.error = error
            flow.completedAt = completedAt
        }
    }

    /// Largest response body kept, like the proxy's inspector cap.
    public static let maxBodySize = 50 * 1024 * 1024

    /// One client for the life of the process (it is never shut down).
    private static let client: HTTPClient = {
        var config = HTTPClient.Configuration()
        config.redirectConfiguration = .disallow   // show each hop, like captured traffic
        config.decompression = .disabled           // keep the bytes the server sent
        return HTTPClient(eventLoopGroupProvider: .singleton, configuration: config)
    }()

    /// What is known about a reply before it ends.
    public enum Progress: Sendable {
        case head(Response)
        /// The next piece of an event stream, which may never end.
        case eventStreamData(Data)

        public func apply(to flow: Flow) {
            switch self {
            case .head(let response):
                response.apply(to: flow)
                flow.completedAt = nil
            case .eventStreamData(let data):
                flow.appendToResponseBody(data)
            }
        }
    }

    /// Sends `request` and waits for the whole reply. Never throws: transport
    /// failures (DNS, TLS, timeout, cancellation) come back in `error`, with
    /// whatever arrived before them.
    public static func send(_ request: ValidatedRequest, timeout: TimeAmount = .seconds(30),
                            onProgress: (@MainActor @Sendable (Progress) -> Void)? = nil) async -> Response {
        var outgoing = HTTPClientRequest(url: request.url.absoluteString)
        outgoing.method = HTTPMethod(rawValue: request.method)
        for header in request.headers {
            outgoing.headers.add(name: header.name, value: header.value)
        }
        if let body = request.body {
            outgoing.body = .bytes(ByteBuffer(bytes: body))
        }

        var result = Response(statusCode: nil, headers: [], body: nil, httpVersion: nil, error: nil, completedAt: Date())
        var collected = Data()
        do {
            let response = try await client.execute(outgoing, timeout: timeout)
            result.statusCode = Int(response.status.code)
            result.headers = response.headers.map { HTTPHeader(name: $0.name, value: $0.value) }
            result.httpVersion = Self.versionLabel(response.version)
            result.advertisesHTTP3 = HTTP3Policy.advertisesHTTP3(response.headers)
            await onProgress?(.head(result))
            let isLive = result.headers.isEventStream
            for try await chunk in response.body {
                collected.append(contentsOf: chunk.readableBytesView)
                if isLive { await onProgress?(.eventStreamData(Data(chunk.readableBytesView))) }
                if collected.count > Self.maxBodySize {
                    result.error = "Response body over \(Self.maxBodySize / 1024 / 1024) MB; only the start was kept."
                    break
                }
            }
            try Task.checkCancellation()
        } catch {
            result.error = Self.describe(error)
        }
        result.body = collected.isEmpty ? nil : collected
        result.completedAt = Date()
        return result
    }

    static func versionLabel(_ version: HTTPVersion) -> String {
        switch (version.major, version.minor) {
        case (2, _): return "HTTP/2"
        case (3, _): return "HTTP/3"
        default: return "HTTP/\(version.major).\(version.minor)"
        }
    }

    /// A readable message for common transport errors.
    static func describe(_ error: Error) -> String {
        if error is CancellationError { return "Stopped." }
        if let error = error as? HTTPClientError {
            switch error {
            case .deadlineExceeded, .readTimeout, .connectTimeout: return "The request timed out."
            case .cancelled: return "Stopped."
            case .remoteConnectionClosed: return "The server closed the connection."
            default: break
            }
        }
        return String(describing: error)
    }
}
