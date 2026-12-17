import Foundation
import WeaverCore

/// Sends requests made in Weaver and fills in their flows as replies arrive.
@MainActor
public final class RequestSender {
    private var running: [Flow.ID: Task<Void, Never>] = [:]
    private let onUpdate: () -> Void

    /// - Parameter onUpdate: called whenever a sent flow changed.
    public init(onUpdate: @escaping () -> Void) {
        self.onUpdate = onUpdate
    }

    public func send(_ request: ValidatedRequest) -> Flow {
        let flow = request.makeFlow()
        running[flow.id] = Task {
            let response = await RequestReplayer.send(request) { [weak self] progress in
                progress.apply(to: flow)
                self?.onUpdate()
            }
            response.apply(to: flow)
            running[flow.id] = nil
            onUpdate()
        }
        return flow
    }

    public func isSending(_ flow: Flow) -> Bool { running[flow.id] != nil }

    /// Ends the request and keeps what arrived.
    public func stop(_ flow: Flow) { running[flow.id]?.cancel() }
}

extension Flow {
    /// Bypassed, undecrypted and WebSocket flows have no request to repeat.
    /// gRPC would lose its status: the replayer doesn't receive trailers.
    public var canResend: Bool { !bypassed && !blocked && !tlsInterceptionFailed && !isWebSocket && !isGRPC }
}
