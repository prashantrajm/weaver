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

    /// Sends `request` and waits for the whole reply. Never throws: transport
    /// failures (DNS, TLS, timeout, cancellation) come back in `error`.
    public static func send(_ request: ValidatedRequest, timeout: TimeAmount = .seconds(30)) async -> Response {
        var outgoing = HTTPClientRequest(url: request.url.absoluteString)
        outgoing.method = HTTPMethod(rawValue: request.method)
        for header in request.headers {
            outgoing.headers.add(name: header.name, value: header.value)
        }
        if let body = request.body {
            outgoing.body = .bytes(ByteBuffer(bytes: body))
        }

        do {
            let response = try await client.execute(outgoing, timeout: timeout)
            var collected = Data()
            var truncated = false
            for try await chunk in response.body {
                collected.append(contentsOf: chunk.readableBytesView)
                if collected.count > Self.maxBodySize { truncated = true; break }
            }
            return Response(
                statusCode: Int(response.status.code),
                headers: response.headers.map { HTTPHeader(name: $0.name, value: $0.value) },
                body: collected.isEmpty ? nil : collected,
                httpVersion: Self.versionLabel(response.version),
                error: truncated ? "Response body over \(Self.maxBodySize / 1024 / 1024) MB; only the start was kept." : nil,
                advertisesHTTP3: HTTP3Policy.advertisesHTTP3(response.headers),
                completedAt: Date())
        } catch {
            return Response(statusCode: nil, headers: [], body: nil, httpVersion: nil,
                            error: Self.describe(error), completedAt: Date())
        }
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
        if error is CancellationError { return "Cancelled." }
        if let error = error as? HTTPClientError {
            switch error {
            case .deadlineExceeded, .readTimeout, .connectTimeout: return "The request timed out."
            case .cancelled: return "Cancelled."
            case .remoteConnectionClosed: return "The server closed the connection."
            default: break
            }
        }
        return String(describing: error)
    }
}
