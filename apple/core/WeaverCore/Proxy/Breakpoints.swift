import Foundation
import NIOCore
import NIOHTTP1
import NIOFoundationCompat
import AsyncHTTPClient

/// Pause requests to a matching URL before they are sent, or their responses
/// before the client gets them, so they can be edited. `url` is a
/// `URLPattern`.
public struct BreakpointRule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var isEnabled: Bool
    /// Nil matches any method.
    public var method: String?
    public var url: String
    public var pausesRequest: Bool
    public var pausesResponse: Bool

    public init(id: UUID = UUID(), isEnabled: Bool = true, method: String? = nil, url: String,
                pausesRequest: Bool = true, pausesResponse: Bool = false) {
        self.id = id
        self.isEnabled = isEnabled
        self.method = method
        self.url = url
        self.pausesRequest = pausesRequest
        self.pausesResponse = pausesResponse
    }

    public func matches(method: String, url: URL) -> Bool {
        (pausesRequest || pausesResponse) && URLPattern.matches(self.url, method: self.method, request: (method, url))
    }
}

public enum BreakpointStage: String, Codable, Hashable, Sendable {
    case request, response
}

/// A request held at a breakpoint, as it will be sent.
public struct PausedRequest: Codable, Hashable, Sendable {
    public var method: String
    public var url: String
    public var headers: [HTTPHeader]
    public var body: Data?

    public init(method: String, url: String, headers: [HTTPHeader], body: Data?) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// A response held at a breakpoint. Its body is already decoded, so the
/// headers carry no `Content-Encoding`.
public struct PausedResponse: Codable, Hashable, Sendable {
    public var statusCode: Int
    public var headers: [HTTPHeader]
    public var body: Data?

    public init(statusCode: Int, headers: [HTTPHeader], body: Data?) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

/// One pause, waiting for a decision.
public struct BreakpointHit: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var flowID: UUID
    public var pausedAt: Date
    public var stage: BreakpointStage
    public var request: PausedRequest
    /// Set at the response stage.
    public var response: PausedResponse?

    public init(id: UUID = UUID(), flowID: UUID, pausedAt: Date = Date(), stage: BreakpointStage,
                request: PausedRequest, response: PausedResponse? = nil) {
        self.id = id
        self.flowID = flowID
        self.pausedAt = pausedAt
        self.stage = stage
        self.request = request
        self.response = response
    }
}

public enum BreakpointDecision: Codable, Hashable, Sendable {
    /// Carry on with the hit as edited.
    case resume(BreakpointHit)
    /// Answer the client with an error; nothing more is sent on.
    case drop
}

/// The breakpoint rules the proxy applies and the pauses waiting on the user.
/// Read on NIO threads, changed from the UI.
public final class Breakpoints: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRules: [BreakpointRule] = []
    private var waiting: [UUID: (hit: BreakpointHit, resume: CheckedContinuation<BreakpointDecision, Never>)] = [:]
    private var order: [UUID] = []
    private var observer: (@Sendable ([BreakpointHit]) -> Void)?
    private var storedBodyCap = 32 * 1024 * 1024

    public init() {}

    /// The largest body held for editing. A larger request is sent on without
    /// stopping; a larger response fails.
    public var bodyCap: Int {
        get { lock.withLock { storedBodyCap } }
        set { lock.withLock { storedBodyCap = newValue } }
    }

    public var rules: [BreakpointRule] { lock.withLock { storedRules } }

    public func replace(with rules: [BreakpointRule]) {
        lock.withLock { storedRules = rules }
    }

    /// The first enabled rule for the request.
    public func rule(for method: String, url: URL) -> BreakpointRule? {
        lock.withLock { storedRules.first { $0.isEnabled && $0.matches(method: method, url: url) } }
    }

    /// Pauses in the order they were hit.
    public var paused: [BreakpointHit] {
        lock.withLock { order.compactMap { waiting[$0]?.hit } }
    }

    /// Called with every pause still waiting whenever one starts or ends, on
    /// whichever thread made the change.
    public func observe(_ observer: (@Sendable ([BreakpointHit]) -> Void)?) {
        lock.withLock { self.observer = observer }
    }

    /// Wait for the user. A cancelled task drops the pause.
    func pause(_ hit: BreakpointHit) async -> BreakpointDecision {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    waiting[hit.id] = (hit, continuation)
                    order.append(hit.id)
                }
                if Task.isCancelled { resolve(hit.id, with: .drop) } else { notify() }
            }
        } onCancel: {
            resolve(hit.id, with: .drop)
        }
    }

    /// Ignored when the pause already ended.
    public func resolve(_ id: UUID, with decision: BreakpointDecision) {
        let continuation: CheckedContinuation<BreakpointDecision, Never>? = lock.withLock {
            guard let entry = waiting.removeValue(forKey: id) else { return nil }
            order.removeAll { $0 == id }
            return entry.resume
        }
        guard let continuation else { return }
        continuation.resume(returning: decision)
        notify()
    }

    /// Let every pause carry on unedited.
    public func resumeAll() {
        for hit in paused { resolve(hit.id, with: .resume(hit)) }
    }

    private func notify() {
        let (observer, hits) = lock.withLock { (observer, order.compactMap { waiting[$0]?.hit }) }
        observer?(hits)
    }
}

struct BreakpointDropped: Error, CustomStringConvertible {
    var description: String { "Dropped at a breakpoint." }
}

struct BreakpointTooLarge: Error, CustomStringConvertible {
    let cap: Int
    var description: String {
        "The response is larger than \(ByteCountFormatter.string(fromByteCount: Int64(cap), countStyle: .file)), too large to hold at a breakpoint."
    }
}

extension Breakpoints {
    /// Hold `request` for the user, then return it as edited.
    func pause(_ request: HTTPClientRequest, body: Data?, flow: Flow,
               events: ProxyEventHandler?) async throws -> (HTTPClientRequest, PausedRequest) {
        let paused = PausedRequest(method: request.method.rawValue, url: request.url,
                                   headers: request.headers.map { HTTPHeader(name: $0.name, value: $0.value) },
                                   body: body)
        let hit = BreakpointHit(flowID: flow.id, stage: .request, request: paused)
        let edited = try await wait(for: hit, flow: flow, events: events).request
        guard edited != paused else { return (request, paused) }
        flow.applyEdit(edited)
        var next = HTTPClientRequest(url: edited.url)
        next.method = HTTPMethod(rawValue: edited.method)
        for header in edited.headers where !Self.isFraming(header.name) {
            next.headers.add(name: header.name, value: header.value)
        }
        if let body = edited.body, !body.isEmpty { next.body = .bytes(ByteBuffer(bytes: body)) }
        return (next, edited)
    }

    /// Hold `response` for the user, then return it as edited. The body is
    /// read whole first.
    func pause(_ response: HTTPClientResponse, request: PausedRequest, flow: Flow,
               events: ProxyEventHandler?) async throws -> HTTPClientResponse {
        let raw: Data
        do {
            raw = Data(buffer: try await response.body.collect(upTo: bodyCap))
        } catch is NIOTooManyBytesError {
            throw BreakpointTooLarge(cap: bodyCap)
        }
        var headers = response.headers.map { HTTPHeader(name: $0.name, value: $0.value) }
        var body: Data? = raw.isEmpty ? nil : raw
        let encoding = ContentDecoding.header(headers)
        if encoding != nil, let decoded = ContentDecoding.decode(raw, contentEncoding: encoding), decoded.isComplete {
            body = decoded.data
            headers.removeAll { $0.name.lowercased() == "content-encoding" }
        }
        let paused = PausedResponse(statusCode: Int(response.status.code), headers: headers, body: body)
        let hit = BreakpointHit(flowID: flow.id, stage: .response, request: request, response: paused)
        let edited = try await wait(for: hit, flow: flow, events: events).response ?? paused
        if edited != paused { flow.breakpointEdited = true }

        var next = HTTPHeaders()
        for header in edited.headers where !Self.isFraming(header.name) {
            next.add(name: header.name, value: header.value)
        }
        let bytes = edited.body ?? Data()
        if flow.method == "HEAD" {
            response.headers.first(name: "content-length").map { next.add(name: "Content-Length", value: $0) }
        } else {
            next.add(name: "Content-Length", value: "\(bytes.count)")
        }
        let status = HTTPResponseStatus(statusCode: edited.statusCode)
        let out: HTTPClientResponse.Body = bytes.isEmpty ? .init() : .bytes(ByteBuffer(bytes: bytes))
        return HTTPClientResponse(version: response.version, status: status, headers: next, body: out)
    }

    private func wait(for hit: BreakpointHit, flow: Flow, events: ProxyEventHandler?) async throws -> BreakpointHit {
        flow.breakpointStage = hit.stage
        events?.flowDidUpdate(flow)
        let decision = await pause(hit)
        flow.breakpointStage = nil
        events?.flowDidUpdate(flow)
        guard case .resume(let edited) = decision else { throw BreakpointDropped() }
        return edited
    }

    /// Worked out again from the edited body.
    private static func isFraming(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "content-length" || lower == "transfer-encoding"
    }
}
