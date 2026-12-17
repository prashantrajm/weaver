import Foundation
import NIO
import NIOHTTP1
import NIOHTTP2
import AsyncHTTPClient

/// Configures the client-facing pipeline *after* TLS termination, branching on
/// the negotiated ALPN protocol: an HTTP/2 connection is demultiplexed into
/// streams (each converted to HTTP/1 request/response parts so the existing
/// capture handler is reused), while HTTP/1.1 uses the plain codec. gRPC
/// streams are taken over before that conversion (see `GRPCRelay`).
enum ServerPipeline {

    static func configureAfterTLS(
        channel: Channel,
        host: String,
        port: Int,
        ca: CertificateAuthority,
        events: ProxyEventHandler?,
        httpClient: HTTPClient,
        mapLocal: MapLocal? = nil,
        breakpoints: Breakpoints? = nil
    ) -> EventLoopFuture<Void> {
        channel.configureHTTP2SecureUpgrade(
            h2ChannelConfigurator: { h2Channel in
                let grpcUpstream = GRPCUpstream(clientConnection: h2Channel, host: host, port: port)
                return h2Channel.configureHTTP2Pipeline(mode: .server) { streamChannel in
                    if let connection = ClientConnections.connection(for: h2Channel) {
                        connection.requestStarted()
                        streamChannel.closeFuture.whenComplete { _ in connection.requestEnded() }
                    }
                    return streamChannel.pipeline.addHandler(
                        GRPCClientStreamHandler(upstream: grpcUpstream, host: host, port: port, events: events)
                    ).flatMap {
                        streamChannel.pipeline.addHandler(HTTP2FramePayloadToHTTP1ServerCodec())
                    }.flatMap {
                        streamChannel.pipeline.addHandler(
                            ProxyConnectionHandler(
                                ca: ca, events: events, httpClient: httpClient,
                                interceptedHost: host, interceptedPort: port,
                                httpVersionLabel: "HTTP/2", mapLocal: mapLocal, breakpoints: breakpoints
                            )
                        )
                    }
                }.map { _ in }
            },
            http1ChannelConfigurator: { h1Channel in
                configureHTTP1(channel: h1Channel, host: host, port: port,
                               ca: ca, events: events, httpClient: httpClient, mapLocal: mapLocal, breakpoints: breakpoints)
            }
        )
    }

    static func configureHTTP1(
        channel: Channel,
        host: String,
        port: Int,
        ca: CertificateAuthority,
        events: ProxyEventHandler?,
        httpClient: HTTPClient,
        mapLocal: MapLocal? = nil,
        breakpoints: Breakpoints? = nil
    ) -> EventLoopFuture<Void> {
        do {
            let sync = channel.pipeline.syncOperations
            try sync.addHandler(
                ByteToMessageHandler(HTTPRequestDecoder(leftOverBytesStrategy: .forwardBytes)),
                name: "http-decoder"
            )
            try sync.addHandler(HTTPResponseEncoder(), name: "http-encoder")
            try sync.addHandler(
                ProxyConnectionHandler(
                    ca: ca, events: events, httpClient: httpClient,
                    interceptedHost: host, interceptedPort: port,
                    httpVersionLabel: "HTTP/1.1", mapLocal: mapLocal, breakpoints: breakpoints
                ),
                name: "proxy-handler"
            )
            return channel.eventLoop.makeSucceededVoidFuture()
        } catch {
            return channel.eventLoop.makeFailedFuture(error)
        }
    }
}
