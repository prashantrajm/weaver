import Foundation
import WeaverCore

/// The breakpoint rules both apps edit, and the pauses waiting on the user.
/// Rule order is match order.
///
/// Pauses come from the in-process proxy and, on iOS, from the tunnel
/// extension through `SharedBreakpoints`; each is answered where it is held.
@MainActor
public final class BreakpointStore: ObservableObject {
    @Published public private(set) var rules: [BreakpointRule]
    /// Oldest first.
    @Published public private(set) var paused: [BreakpointHit] = []
    private let breakpoints: Breakpoints
    private let persist: ([BreakpointRule]) -> Void
    private var localHits: [BreakpointHit] = []
    private var sharedHits: [BreakpointHit] = []
    private var shared: SharedBreakpoints?
    private var sharedObservation: SharedCaptureSettings.Observation?

    public init(breakpoints: Breakpoints, rules: [BreakpointRule],
                persist: @escaping ([BreakpointRule]) -> Void) {
        self.breakpoints = breakpoints
        self.rules = rules
        self.persist = persist
        breakpoints.replace(with: rules)
        breakpoints.observe { [weak self] hits in
            Task { @MainActor in self?.localHits = hits; self?.merge() }
        }
    }

    /// Also show and answer the pauses `shared` relays from another process.
    public func attach(_ shared: SharedBreakpoints) {
        self.shared = shared
        sharedObservation = SharedCaptureSettings.observe(SharedBreakpoints.pausedNotification, queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.reloadShared() }
        }
        reloadShared()
    }

    /// Read the relayed pauses again, for when a notification was missed.
    public func reloadShared() {
        guard let shared else { return }
        sharedHits = shared.paused()
        merge()
    }

    public var enabledCount: Int { rules.filter(\.isEnabled).count }

    public func hit(withID id: BreakpointHit.ID) -> BreakpointHit? { paused.first { $0.id == id } }

    public func pausedHit(forFlow id: Flow.ID) -> BreakpointHit? { paused.first { $0.flowID == id } }

    // MARK: - Answering

    public func resume(_ hit: BreakpointHit) { decide(hit.id, .resume(hit)) }

    public func drop(_ hit: BreakpointHit) { decide(hit.id, .drop) }

    public func resumeAll() {
        for hit in paused { decide(hit.id, .resume(hit)) }
    }

    private func decide(_ id: UUID, _ decision: BreakpointDecision) {
        if localHits.contains(where: { $0.id == id }) {
            breakpoints.resolve(id, with: decision)
        } else if sharedHits.contains(where: { $0.id == id }) {
            try? shared?.decide(id, decision)
            sharedHits.removeAll { $0.id == id }
        }
        localHits.removeAll { $0.id == id }
        merge()
    }

    private func merge() {
        let all = (localHits + sharedHits).sorted { $0.pausedAt < $1.pausedAt }
        if all != paused { paused = all }
    }

    // MARK: - Rules

    /// Add `rule`, or replace the one with its id.
    public func save(_ rule: BreakpointRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        commit()
    }

    public func remove(_ rule: BreakpointRule) {
        rules.removeAll { $0.id == rule.id }
        commit()
    }

    public func setEnabled(_ isEnabled: Bool, for rule: BreakpointRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[index].isEnabled = isEnabled
        commit()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        rules.move(fromOffsets: source, toOffset: destination)
        commit()
    }

    public func rule(withID id: BreakpointRule.ID) -> BreakpointRule? { rules.first { $0.id == id } }

    /// A rule for `flow`'s method and URL, without its query.
    public static func rule(for flow: Flow, request: Bool = true, response: Bool = false) -> BreakpointRule {
        BreakpointRule(method: flow.method, url: MapLocalStore.pattern(for: flow.url),
                       pausesRequest: request, pausesResponse: response)
    }

    private func commit() {
        breakpoints.replace(with: rules)
        persist(rules)
    }
}

extension Flow {
    /// A plain HTTP exchange a breakpoint can stop. WebSockets and gRPC
    /// streams pass through without stopping.
    public var canBreak: Bool {
        !bypassed && !blocked && !tlsInterceptionFailed && !isWebSocket && !isGRPC
    }
}
