import Foundation
import NIO

/// How much a `ProxyServer` may hold on to.
public struct ProxyLimits: Sendable {
    /// Event-loop threads.
    public var threads: Int
    /// How long an unused connection to a server is kept for reuse.
    public var upstreamIdleSeconds: Int
    /// Whether to use HTTP/2 to servers. AsyncHTTPClient lets each HTTP/2
    /// response run 8 MB ahead of its reader, which a few fast downloads turn
    /// into tens of MB. HTTP/1.1 only reads what can be passed on. Clients get
    /// HTTP/2 either way.
    public var upstreamHTTP2 = true
    /// Most bytes read from a connection at a time; nil reads as much as is
    /// there. TLS unpacks each read in one piece, about 1 MB per fast download.
    public var readSize: Int?
    /// When to close clients' connections; nil leaves that to the clients.
    public var clients: ClientLimits?

    public struct ClientLimits: Sendable, Equatable {
        /// A connection with no request in progress.
        public var idleSeconds: Double
        /// One relayed without decryption. Whether a request is in progress
        /// can't be seen, so it gets longer.
        public var undecryptedIdleSeconds: Double
        /// A WebSocket, which is often quiet on purpose.
        public var webSocketIdleSeconds: Double
        /// Above this many, the longest idle are closed early.
        public var maxConnections: Int
        /// WebSocket messages kept in memory per connection.
        public var webSocketMessages: Int
        /// Bytes of a gRPC call kept in memory, in each direction.
        public var grpcBytes: Int

        public init(idleSeconds: Double, undecryptedIdleSeconds: Double,
                    webSocketIdleSeconds: Double, maxConnections: Int, webSocketMessages: Int, grpcBytes: Int) {
            self.idleSeconds = idleSeconds
            self.undecryptedIdleSeconds = undecryptedIdleSeconds
            self.webSocketIdleSeconds = webSocketIdleSeconds
            self.maxConnections = maxConnections
            self.webSocketMessages = webSocketMessages
            self.grpcBytes = grpcBytes
        }
    }

    public static let standard = ProxyLimits(
        threads: System.coreCount, upstreamIdleSeconds: 60, clients: nil)

    /// For the iOS packet-tunnel extension, which has 50 MB in total.
    public static let tunnelExtension = ProxyLimits(
        threads: 2, upstreamIdleSeconds: 10, upstreamHTTP2: false, readSize: 32 * 1024,
        clients: ClientLimits(idleSeconds: 60, undecryptedIdleSeconds: 120,
                              webSocketIdleSeconds: 600, maxConnections: 100, webSocketMessages: 20, grpcBytes: 512 * 1024))
}
