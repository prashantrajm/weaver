import Foundation
import NIOCore
import os
import WeaverCore

/// Runs the shared `ProxyServer` inside the tunnel extension on loopback. The
/// userspace TCP stack forwards :443 connections to it (via a CONNECT preamble),
/// so it terminates TLS with a leaf minted by the shared CA, decrypts, forwards
/// to the origin, and captures the full HTTP `Flow`. Decrypted flows are written
/// to the App Group for the app to display. Runs with
/// `ProxyLimits.tunnelExtension` because the extension has little memory.
final class MITMProxy: @unchecked Sendable {
    private let log = Logger(subsystem: "com.weaver.ios.tunnel", category: "mitm")
    private let port: UInt16
    private var server: ProxyServer?
    private let writer: CaptureWriter?
    private let filter: HostFilter
    private var handler: FlowHandler?

    /// The loopback port the stack should CONNECT to, or nil if the proxy
    /// couldn't start (no CA yet) — in which case 443 falls back to relay.
    private(set) var listenPort: UInt16?

    /// `filter` is the live bypass list and `isRecording` gates new flows;
    /// both are owned by the provider and updated when the app changes them.
    init(port: UInt16 = 9099, filter: HostFilter, isRecording: LockedFlag) {
        self.port = port
        self.filter = filter
        self.writer = AppGroup.captureURL.map { CaptureWriter(root: $0, isRecording: isRecording) }
        // Written by versions that kept every flow in one file.
        if let old = AppGroup.containerURL?.appendingPathComponent("flows.json") {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// Drop every decrypted flow captured so far.
    func clear() {
        writer?.clear()
    }

    /// Load the shared CA and start the proxy. Returns the port on success.
    func start() -> UInt16? {
        guard let caDir = AppGroup.containerURL?
                .appendingPathComponent("CA", isDirectory: true),
              let ca = (try? SharedCAStorage.load(from: caDir)) ?? nil else {
            log.error("shared CA not found — open the app once so it can export the CA")
            return nil
        }
        let handler = FlowHandler(writer: writer)
        self.handler = handler
        let server = ProxyServer(host: "127.0.0.1", port: Int(port), ca: ca,
                                 events: handler, filter: filter, limits: .tunnelExtension)
        do {
            try server.start()
            self.server = server
            self.listenPort = port
            log.log("MITM proxy listening on 127.0.0.1:\(self.port)")
            return port
        } catch {
            log.error("MITM proxy failed to start: \(error.localizedDescription)")
            return nil
        }
    }

    /// See `ProxyServer.freeMemory`.
    func freeMemory(closingIdleAfter seconds: Double, clearingCaches: Bool) {
        server?.freeMemory(closingIdleAfter: seconds, clearingCaches: clearingCaches)
    }

    func stop() {
        server?.shutdown()
        server = nil
        listenPort = nil
        writer?.flush()
    }
}

/// Bridges WeaverCore capture events to the shared App Group flow store.
private final class FlowHandler: ProxyEventHandler, @unchecked Sendable {
    private let writer: CaptureWriter?
    init(writer: CaptureWriter?) { self.writer = writer }

    func flowDidStart(_ flow: Flow) {
        writer?.save(flow)
    }
    func flowDidComplete(_ flow: Flow) {
        writer?.save(flow, isFinished: true)
    }
    func flowDidUpdate(_ flow: Flow) { writer?.save(flow) }
    func saveBody(_ chunk: ByteBuffer, _ part: BodyPart, of flow: Flow) async -> Bool {
        guard let writer else { return false }
        await writer.add(Data(chunk.readableBytesView), part, to: flow.id)
        return true
    }
    func proxyDidLog(_ message: String) {}
}
