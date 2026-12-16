import Foundation
import NIO

/// Relays a CONNECT tunnel byte-for-byte to the origin without terminating TLS.
///
/// Used for hosts on the bypass list: the client's own (possibly pinned) TLS
/// session passes straight through, so the app works normally and we never see
/// plaintext. We still record a minimal flow so the user can see the host was
/// tunnelled rather than silently ignored. Skipped hosts use it without
/// `events`, which leaves no record.
enum BlindTunnel {

    static func start(
        clientChannel: Channel,
        host: String,
        port: Int,
        events: ProxyEventHandler?,
        initialClientBytes: ByteBuffer? = nil
    ) {
        let flow = Flow(
            method: "CONNECT",
            url: URL(string: "https://\(host)\(port == 443 ? "" : ":\(port)")/") ?? URL(string: "https://\(host)/")!,
            scheme: "https",
            host: host,
            path: "/",
            isTLS: true
        )
        flow.bypassed = true
        flow.error = "Tunnelled without decryption (host is on the bypass list)."
        events?.flowDidStart(flow)

        // client writes to `toOrigin.channel`; origin writes to `toClient.channel`.
        let toOrigin = ChannelBox()
        let toClient = ChannelBox()
        toClient.channel = clientChannel

        // Seed the client-side relay with any bytes the client already sent
        // (the ClientHello pipelined with CONNECT), buffered until the origin
        // side connects. The caller has already removed the CONNECT sniffer.
        let clientGlue = GlueHandler(peer: toOrigin, initial: initialClientBytes)
        let originGlue = GlueHandler(peer: toClient)
        clientGlue.other = originGlue
        originGlue.other = clientGlue

        do {
            try clientChannel.pipeline.syncOperations.addHandler(clientGlue, name: "glue")
        } catch {
            clientChannel.close(promise: nil)
            return
        }

        ClientBootstrap(group: clientChannel.eventLoop)
            .channelInitializer { origin in origin.pipeline.addHandler(originGlue) }
            .connect(host: host, port: port)
            .whenComplete { result in
                switch result {
                case .success(let originChannel):
                    toOrigin.channel = originChannel
                    clientGlue.flushPending()      // release the buffered ClientHello
                case .failure(let error):
                    flow.error = "Bypass tunnel to \(host):\(port) failed: \(error)"
                    flow.completedAt = Date()
                    events?.flowDidComplete(flow)
                    clientChannel.close(promise: nil)
                }
            }

        clientChannel.closeFuture.whenComplete { _ in
            if flow.completedAt == nil {
                flow.completedAt = Date()
                events?.flowDidComplete(flow)
            }
        }
    }
}

/// Forwards inbound bytes to its peer channel, buffering until the peer exists.
/// One instance sits in each of the two tunnelled channels' pipelines.
///
/// It only reads while the peer can take more, so a fast sender waits for a
/// slow receiver instead of filling memory.
final class GlueHandler: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private let peer: ChannelBox
    private var pending: [ByteBuffer]
    private var context: ChannelHandlerContext?
    private var hasHeldRead = false
    /// The handler on the peer's channel, which reads what this one writes.
    weak var other: GlueHandler?

    init(peer: ChannelBox, initial: ByteBuffer? = nil) {
        self.peer = peer
        self.pending = initial.map { [$0] } ?? []
    }

    func handlerAdded(context: ChannelHandlerContext) { self.context = context }
    func handlerRemoved(context: ChannelHandlerContext) { self.context = nil }

    func read(context: ChannelHandlerContext) {
        if peer.channel?.isWritable == true { context.read() } else { hasHeldRead = true }
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable { other?.resumeReading() }
        context.fireChannelWritabilityChanged()
    }

    private func resumeReading() {
        guard hasHeldRead, peer.channel?.isWritable == true else { return }
        hasHeldRead = false
        context?.read()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let buffer = unwrapInboundIn(data)
        if let peerChannel = peer.channel {
            peerChannel.writeAndFlush(buffer, promise: nil)
        } else {
            pending.append(buffer)
        }
    }

    /// Flush bytes that arrived before the peer channel was ready.
    func flushPending() {
        defer { resumeReading() }
        guard let peerChannel = peer.channel, !pending.isEmpty else { return }
        for buffer in pending { peerChannel.write(buffer, promise: nil) }
        peerChannel.flush()
        pending.removeAll()
    }

    func channelInactive(context: ChannelHandlerContext) {
        // Close once everything before it is written, so the end isn't lost.
        if let peer = peer.channel {
            peer.writeAndFlush(ByteBuffer()).whenComplete { _ in peer.close(promise: nil) }
        }
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
