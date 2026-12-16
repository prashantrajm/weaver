import Foundation
import NIO

/// Tracks a proxy's client connections and closes the ones nobody is using.
/// Apps keep connections open long after their last request, and each one
/// costs memory on both sides of the proxy.
final class ClientConnections: @unchecked Sendable {

    enum Kind: Sendable { case http, undecrypted, webSocket }

    final class Connection: @unchecked Sendable {
        let channel: Channel
        let limits: ProxyLimits.ClientLimits
        private let lock = NSLock()
        private var lastActive = NIODeadline.now()
        private var requests = 0
        private var kind = Kind.http

        init(channel: Channel, limits: ProxyLimits.ClientLimits) {
            self.channel = channel
            self.limits = limits
        }

        func touch() { lock.withLock { lastActive = .now() } }
        func become(_ kind: Kind) { lock.withLock { self.kind = kind } }
        func requestStarted() { lock.withLock { requests += 1; lastActive = .now() } }
        func requestEnded() { lock.withLock { requests -= 1; lastActive = .now() } }

        var usage: Usage {
            lock.withLock {
                Usage(idleSeconds: Double((NIODeadline.now() - lastActive).nanoseconds) / 1e9,
                      hasRequest: requests > 0, kind: kind)
            }
        }
    }

    struct Usage: Sendable, Equatable {
        var idleSeconds: Double
        var hasRequest = false
        var kind = Kind.http
    }

    /// Finds the connection a channel (or an HTTP/2 stream in it) belongs to.
    private static let all = LockedDictionary<ObjectIdentifier, Connection>()

    static func connection(for channel: Channel) -> Connection? {
        all[ObjectIdentifier(channel)] ?? channel.parent.flatMap { all[ObjectIdentifier($0)] }
    }

    private let limits: ProxyLimits.ClientLimits
    private let lock = NSLock()
    private var open: [ObjectIdentifier: Connection] = [:]
    private var sweep: RepeatedTask?

    init(limits: ProxyLimits.ClientLimits) { self.limits = limits }

    var count: Int { lock.withLock { open.count } }

    /// Call from the channel's initializer, before other handlers are added.
    func add(_ channel: Channel) throws {
        let connection = Connection(channel: channel, limits: limits)
        let id = ObjectIdentifier(channel)
        try channel.pipeline.syncOperations.addHandler(ActivityHandler(connection: connection))
        Self.all[id] = connection
        lock.withLock { open[id] = connection }
        channel.closeFuture.whenComplete { [weak self] _ in
            Self.all[id] = nil
            self?.lock.withLock { self?.open[id] = nil }
        }
    }

    func startClosingIdle(on loop: EventLoop) {
        sweep = loop.scheduleRepeatedTask(initialDelay: .seconds(5), delay: .seconds(5)) { [weak self] _ in
            self?.closeIdle()
        }
    }

    func stop() { sweep?.cancel(promise: nil) }

    /// Close idle connections; with `seconds`, don't wait longer than that
    /// for the ordinary ones.
    func closeIdle(after seconds: Double? = nil) {
        let connections = lock.withLock { Array(open.values) }
        let expired = Self.expired(connections.map(\.usage), limits: limits, idleSeconds: seconds)
        for index in expired { connections[index].channel.close(promise: nil) }
    }

    /// Which connections to close, as indices into `usage`. Never one with a
    /// request in progress.
    static func expired(_ usage: [Usage], limits: ProxyLimits.ClientLimits, idleSeconds: Double? = nil) -> [Int] {
        var expired: [Int] = []
        var closeable: [Int] = []
        for (index, connection) in usage.enumerated() where !connection.hasRequest {
            let limit: Double
            switch connection.kind {
            case .http: limit = min(limits.idleSeconds, idleSeconds ?? .infinity)
            case .undecrypted: limit = min(limits.undecryptedIdleSeconds, (idleSeconds ?? .infinity) * 2)
            case .webSocket: limit = limits.webSocketIdleSeconds
            }
            if connection.idleSeconds >= limit {
                expired.append(index)
            } else if connection.kind != .webSocket, connection.idleSeconds >= 5 {
                closeable.append(index)
            }
        }
        let excess = usage.count - expired.count - limits.maxConnections
        if excess > 0 {
            expired += closeable.sorted { usage[$0].idleSeconds > usage[$1].idleSeconds }.prefix(excess)
        }
        return expired
    }
}

/// Notes every byte in either direction.
private final class ActivityHandler: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = ByteBuffer
    private let connection: ClientConnections.Connection

    init(connection: ClientConnections.Connection) { self.connection = connection }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        connection.touch()
        context.fireChannelRead(data)
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        connection.touch()
        context.write(data, promise: promise)
    }
}
