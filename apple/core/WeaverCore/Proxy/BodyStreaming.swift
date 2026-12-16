import Foundation
import NIO

/// A large request body on its way from the client to the server. The client
/// isn't read faster than the server accepts.
final class RequestBodyStream: NIOAsyncSequenceProducerDelegate, @unchecked Sendable {
    typealias Producer = NIOThrowingAsyncSequenceProducer<
        ByteBuffer, Error, NIOAsyncSequenceProducerBackPressureStrategies.HighLowWatermark, RequestBodyStream>

    /// Bodies up to this size are collected and sent in one piece.
    static let threshold = 256 * 1024

    private(set) var body: Producer!
    private var source: Producer.Source!
    private let loop: EventLoop
    /// Called on `loop` with whether to keep reading from the client.
    private let setReading: (Bool) -> Void

    init(loop: EventLoop, setReading: @escaping (Bool) -> Void) {
        self.loop = loop
        self.setReading = setReading
        let made = Producer.makeSequence(
            elementType: ByteBuffer.self, failureType: Error.self,
            backPressureStrategy: .init(lowWatermark: 2, highWatermark: 8),
            finishOnDeinit: true, delegate: self)
        body = made.sequence
        source = made.source
    }

    func add(_ chunk: ByteBuffer) {
        if case .stopProducing = source.yield(chunk) { setReading(false) }
    }

    func finish() { source.finish() }
    func fail(_ error: Error) { source.finish(error) }

    func produceMore() { loop.execute { self.setReading(true) } }
    /// The server stopped listening; let the client finish sending.
    func didTerminate() { loop.execute { self.setReading(true) } }
}

/// Keeps a copy of a body for the inspector while it is relayed: with the
/// event handler if it saves bodies itself, else in memory up to a limit.
/// An event stream is shown while it arrives, since it may never end.
final class BodyCopy: @unchecked Sendable {
    /// Relaying has no limit; only the copy does.
    static let limit = 50 * 1024 * 1024

    private let flow: Flow
    private let part: BodyPart
    private weak var events: ProxyEventHandler?
    /// False when nobody is told about the flow, so a copy would be wasted.
    private let isWanted: Bool
    private let lock = NSLock()
    private var data = Data()

    init(of part: BodyPart, flow: Flow, events: ProxyEventHandler?) {
        self.part = part
        self.flow = flow
        self.events = events
        isWanted = events != nil
    }

    func add(_ chunk: ByteBuffer) async {
        guard isWanted else { return }
        if let events, await events.saveBody(chunk, part, of: flow) { return }
        if isLive {
            let room = Self.limit - flow.responseSize
            guard room > 0 else { return }
            flow.appendToResponseBody(chunk.readableBytesView.prefix(room))
            events?.flowDidUpdate(flow)
            return
        }
        lock.withLock {
            let room = Self.limit - data.count
            if room > 0 { data.append(contentsOf: chunk.readableBytesView.prefix(room)) }
        }
    }

    /// What was kept in memory.
    var kept: Data? { isLive ? flow.responseBody : lock.withLock { data.isEmpty ? nil : data } }

    private var isLive: Bool { part == .response && flow.isEventStream }
}
