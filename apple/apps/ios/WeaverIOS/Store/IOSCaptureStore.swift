#if os(iOS)
import Foundation
import SwiftUI
import WeaverCore
import InspectorKit

/// iOS session store — the `CaptureController` counterpart (same MVVM layer:
/// WeaverCore → store → `InspectorViewModel` → thin views). Owns the CA, the
/// live flow list, and the capture settings.
///
/// Flows come from two places: the packet-tunnel extension (the primary path,
/// read from the App Group by `TunnelCaptureReader` and handed in through
/// `setTunnelFlows`), and the optional in-app Wi-Fi proxy (`LocalProxyBackend`).
/// Capture settings are saved to the App Group so the extension applies the
/// same bypass list, HTTP/3 policy and recording state.
@MainActor
final class IOSCaptureStore: ObservableObject {

    /// Unified request list shown in the inspector: decrypted flows from the
    /// tunnel plus any from the in-app proxy / self-test. Rebuilt from the two
    /// private sources below.
    @Published private(set) var flows: [Flow] = []
    private var proxyFlows: [Flow] = []      // in-app proxy / self-test
    private var tunnelFlows: [Flow] = []     // decrypted by the packet-tunnel MITM
    private var replayFlows: [Flow] = []     // sent from the request editor
    /// Rebuilds on every change: the tunnel's copy may have arrived meanwhile.
    private(set) lazy var sender = RequestSender { [weak self] in self?.rebuildFlows() }
    private var hiddenTunnelFlows: Set<Flow.ID> = []   // cleared with their domain

    /// A saved session shown in place of live traffic, which keeps arriving
    /// behind it.
    @Published private(set) var session: CaptureSession?
    @Published var sessionError: String?
    /// Saved on disk: the tunnel's requests outlive this process.
    let marks = FlowMarks(fileURL: URL.applicationSupportDirectory.appending(path: "marks.json"))
    let saved = SavedRequests(directory: URL.applicationSupportDirectory.appending(path: "Saved Requests"))

    @Published private(set) var isRunning = false
    @Published private(set) var statusMessage = "Not running"
    @Published private(set) var trustStatus: TrustEvaluator.Status = .unknown
    @Published var isRecording: Bool {
        didSet { sharedSettings?.isRecording = isRecording; publishSettings() }
    }
    @Published var blockHTTP3: Bool {
        didSet {
            HTTP3Policy.blockHTTP3.value = blockHTTP3
            sharedSettings?.blockHTTP3 = blockHTTP3
            publishSettings()
        }
    }

    /// Leave Apple's own services out of the capture.
    @Published var skipAppleServices: Bool {
        didSet {
            hostFilter.skipsAppleServices = skipAppleServices
            sharedSettings?.skipAppleServices = skipAppleServices
            publishSettings()
        }
    }

    /// Host rules, shared with the in-app proxy here and with the tunnel
    /// extension via the App Group.
    let hostFilter = HostFilter()
    @Published private(set) var bypassList: [String] = []
    @Published private(set) var blockList: [String] = []
    @Published private(set) var allowList: [String] = []

    enum RuleList { case bypass, block, allow }

    /// Files live in the App Group, where the tunnel can read them.
    let mapLocal: MapLocalStore
    /// Pauses come from the tunnel through the App Group, and from the in-app
    /// proxy directly.
    let breakpoints: BreakpointStore

    /// Settings store shared with the tunnel extension (nil without the
    /// App Group entitlement, e.g. in SwiftUI previews).
    private let sharedSettings = AppGroup.identifier.flatMap(SharedCaptureSettings.init(appGroup:))

    init() {
        let settings = sharedSettings
        mapLocal = MapLocalStore(
            mapLocal: hostFilter.mapLocal,
            directory: AppGroup.mapLocalURL ?? URL.applicationSupportDirectory.appending(path: "Map Local"),
            rules: settings?.mapLocalRules ?? []
        ) { rules in
            settings?.mapLocalRules = rules
            SharedCaptureSettings.post(SharedCaptureSettings.changedNotification)
        }
        breakpoints = BreakpointStore(breakpoints: hostFilter.breakpoints,
                                      rules: settings?.breakpointRules ?? []) { rules in
            settings?.breakpointRules = rules
            SharedCaptureSettings.post(SharedCaptureSettings.changedNotification)
        }
        if let directory = AppGroup.breakpointsURL {
            breakpoints.attach(SharedBreakpoints(directory: directory))
        }
        isRecording = settings?.isRecording ?? true
        blockHTTP3 = settings?.blockHTTP3 ?? HTTP3Policy.blockHTTP3.value
        skipAppleServices = settings?.skipAppleServices ?? true
        hostFilter.skipsAppleServices = skipAppleServices
        if let settings {
            settings.apply(to: hostFilter)
        }
        bypassList = hostFilter.bypassPatterns
        blockList = hostFilter.blockPatterns
        allowList = hostFilter.allowPatterns
    }

    /// Result of the last on-device self-test (real request through the proxy).
    @Published var selfTestState: SelfTestState = .idle
    enum SelfTestState: Equatable {
        case idle
        case running
        case passed(status: Int)
        case failed(String)
    }

    // Loopback listener the device's Wi-Fi proxy points at.
    let listenHost = "127.0.0.1"
    let listenPort = 9090
    /// What the user enters as the HTTP proxy in iOS Wi-Fi settings.
    var proxyAddress: String { "\(listenHost):\(listenPort)" }

    private var caManager: CAManager?
    private var backend: CaptureBackend?
    private var eventBridge: EventBridge?

    var authority: CertificateAuthority? { caManager?.authority }
    var certificatePEMURL: URL? { caManager?.certificatePEMURL }

    /// Loads (or generates) the CA off the main thread. Keychain access can
    /// block on a system prompt, so this must not run during view init.
    func bootstrap() async {
        guard caManager == nil else { return }
        statusMessage = "Preparing certificate authority…"
        let result: Result<CAManager, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try CAManager()) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let manager):
            self.caManager = manager
            self.statusMessage = "Ready"
            self.refreshTrustStatus()
            // Share the trusted CA with the tunnel extension so it mints leaves
            // the device already trusts. Written every launch to stay in sync.
            exportCAToAppGroup(manager.authority)
        case .failure(let error):
            self.statusMessage = "CA init failed: \(error)"
        }
    }

    /// Shared App Group directory the tunnel extension reads the CA from.
    static var sharedCADirectory: URL? {
        AppGroup.containerURL?.appendingPathComponent("CA", isDirectory: true)
    }

    private func exportCAToAppGroup(_ authority: CertificateAuthority) {
        guard let dir = Self.sharedCADirectory else { return }
        do { try SharedCAStorage.write(authority, to: dir) }
        catch { NSLog("[Weaver] CA export failed: \(error)") }
    }

    func start() {
        guard backend == nil else { return }
        guard let authority = caManager?.authority else {
            statusMessage = "Still preparing CA…"
            return
        }
        let bridge = EventBridge(store: self)
        let backend = LocalProxyBackend(authority: authority, filter: hostFilter,
                                        host: listenHost, port: listenPort)
        do {
            try backend.start(events: bridge)
            self.eventBridge = bridge
            self.backend = backend
            self.isRunning = true
            self.statusMessage = "Proxy on \(proxyAddress) — set your Wi-Fi proxy to capture"
        } catch {
            self.statusMessage = "Couldn't start proxy: \(error)"
        }
    }

    func stop() {
        backend?.stop()
        backend = nil
        eventBridge = nil
        isRunning = false
        statusMessage = "Stopped"
    }

    func toggleRun() { isRunning ? stop() : start() }

    // Clearing acts on live traffic; it's disabled while a session is open.

    func clear() {
        marks.remove((proxyFlows + tunnelFlows + replayFlows).map(\.id))
        proxyFlows.removeAll()
        tunnelFlows.removeAll()
        hiddenTunnelFlows.removeAll()
        replayFlows.forEach(sender.stop)
        replayFlows.removeAll()
        rebuildFlows()
    }

    /// Clear only the requests for one domain (keeps everything else).
    func clearDomain(_ host: String) {
        marks.remove((proxyFlows + tunnelFlows + replayFlows).filter { $0.host == host }.map(\.id))
        proxyFlows.removeAll { $0.host == host }
        // The extension still has these saved, so the next read brings them back.
        hiddenTunnelFlows.formUnion(tunnelFlows.filter { $0.host == host }.map(\.id))
        tunnelFlows.removeAll { $0.host == host }
        replayFlows.filter { $0.host == host }.forEach(sender.stop)
        replayFlows.removeAll { $0.host == host }
        rebuildFlows()
    }

    /// Replace the tunnel-decrypted flows (polled from the App Group by the
    /// reader) and merge them with the in-app-proxy flows for display.
    func setTunnelFlows(_ flows: [Flow]) {
        tunnelFlows = hiddenTunnelFlows.isEmpty ? flows : flows.filter { !hiddenTunnelFlows.contains($0.id) }
        rebuildFlows()
    }

    private func rebuildFlows() {
        if let session {
            flows = session.flows
            return
        }
        // The tunnel also captures Weaver's own replays; show each once.
        let captured = ReplayEchoFilter.removingEchoes(from: tunnelFlows, of: replayFlows)
        flows = (captured + proxyFlows + replayFlows).sorted { $0.startedAt < $1.startedAt }
    }

    // MARK: - Sessions

    /// Opens a Weaver session or HAR file picked by the user.
    func openSession(_ url: URL) async {
        let name = url.deletingPathExtension().lastPathComponent
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try SessionFile.open(Data(contentsOf: url), name: name)
            }
        }.value
        switch result {
        case .success(let opened):
            closeSession()
            marks.add(opened.marks)
            session = opened
            rebuildFlows()
        case .failure(let error):
            sessionError = error.localizedDescription
        }
    }

    func closeSession() {
        guard let closed = session else { return }
        session = nil
        // Replays sent from the session stay in the live list, with their marks.
        marks.remove(Set(closed.flows.map(\.id)).subtracting(replayFlows.map(\.id)))
        rebuildFlows()
    }

    // MARK: - Replay

    /// Sends `request` (from the request editor) and adds it to the list as
    /// a new flow straight away; its response fills in when it arrives.
    /// Replays are shown even while recording is paused: the user asked for
    /// them.
    @discardableResult
    func replay(_ request: ValidatedRequest) -> Flow {
        let flow = sender.send(request)
        replayFlows.append(flow)
        session?.flows.append(flow)   // sent while viewing a session: show it there too
        rebuildFlows()
        return flow
    }

    /// Sends `flow`'s request again unchanged. Nil when it can't be replayed
    /// (see `canResend`).
    @discardableResult
    func resend(_ flow: Flow) -> Flow? {
        guard flow.canResend, let request = try? RequestDraft(flow: flow).validated() else { return nil }
        return replay(request)
    }

    // MARK: - Host rules

    func addBypass(_ pattern: String) { add(pattern, to: .bypass) }
    func removeBypass(_ pattern: String) { remove(pattern, from: .bypass) }

    func entries(in list: RuleList) -> [String] {
        switch list {
        case .bypass: bypassList
        case .block: blockList
        case .allow: allowList
        }
    }

    func add(_ pattern: String, to list: RuleList) {
        set(HostFilter.normalize(entries(in: list) + [pattern]), for: list)
    }

    func remove(_ pattern: String, from list: RuleList) {
        set(entries(in: list).filter { $0 != pattern }, for: list)
    }

    private func set(_ patterns: [String], for list: RuleList) {
        switch list {
        case .bypass:
            hostFilter.replaceBypass(with: patterns)
            bypassList = patterns
            sharedSettings?.bypassPatterns = patterns
        case .block:
            hostFilter.replaceBlock(with: patterns)
            blockList = patterns
            sharedSettings?.blockPatterns = patterns
        case .allow:
            hostFilter.replaceAllow(hosts: patterns)
            allowList = patterns
            sharedSettings?.allowPatterns = patterns
        }
        publishSettings()
    }

    /// Tell the tunnel extension to re-read the shared settings.
    /// Starting capture always records, so a pause left on from before can't
    /// quietly keep new requests out.
    func startCapture(_ tunnel: TunnelController) async {
        isRecording = true
        await tunnel.start()
    }

    func toggleCapture(_ tunnel: TunnelController) async {
        if tunnel.isActive { tunnel.stop() } else { await startCapture(tunnel) }
    }

    private func publishSettings() {
        SharedCaptureSettings.post(SharedCaptureSettings.changedNotification)
    }

    // MARK: - Certificate trust

    /// Re-evaluate whether the OS actually trusts our CA for TLS — a *verified*
    /// check (mint a test leaf, ask SecTrust), not "the user tapped Install".
    /// The Full Trust toggle silently failing is the category's top footgun.
    func refreshTrustStatus() {
        guard let authority = caManager?.authority else { return }
        Task.detached(priority: .userInitiated) {
            let status = TrustEvaluator.evaluate(authority: authority)
            await MainActor.run { self.trustStatus = status }
        }
    }

    /// A ready-to-install configuration profile carrying the CA certificate,
    /// written to a temp file for the share sheet / Files app.
    func mobileConfigURL() -> URL? {
        guard let authority = caManager?.authority else { return nil }
        do {
            let data = try MobileConfig.profileData(for: authority)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Weaver-CA.mobileconfig")
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            statusMessage = "Profile export failed: \(error)"
            return nil
        }
    }

    // MARK: - Self-test (prove real capture end-to-end on-device)

    /// Fire one real HTTPS request through the running proxy. It appears in the
    /// capture list as a genuine, decrypted flow — proving the whole pipeline
    /// works on this device without first configuring the Wi-Fi proxy or
    /// trusting the CA. Auto-starts the proxy if it isn't running.
    func runSelfTest() {
        guard let authority = caManager?.authority else {
            selfTestState = .failed("CA not ready")
            return
        }
        if backend == nil { start() }
        guard backend != nil else {
            selfTestState = .failed(statusMessage)
            return
        }
        selfTestState = .running
        let port = listenPort
        Task {
            do {
                let status = try await ProxySelfTest.run(through: port, ca: authority)
                self.selfTestState = .passed(status: status)
                self.statusMessage = "Self-test passed — real flow captured (HTTP \(status))"
            } catch {
                self.selfTestState = .failed(String(describing: error))
                self.statusMessage = "Self-test failed: \(error)"
            }
        }
    }

    // MARK: - Event ingestion (called from EventBridge on the main actor)

    fileprivate func ingestStart(_ flow: Flow) {
        guard isRecording else { return }
        proxyFlows.append(flow)
        rebuildFlows()
    }

    fileprivate func ingestComplete(_ flow: Flow) {
        // Reference type already mutated in place; nudge SwiftUI to re-render.
        objectWillChange.send()
    }

    fileprivate func ingestUpdate(_ flow: Flow) {
        objectWillChange.send()
    }

    fileprivate func ingestLog(_ message: String) {
        statusMessage = message
    }
}

/// An in-process capture backend. `LocalProxyBackend` (the in-app Wi-Fi proxy)
/// is the only one; the packet tunnel runs in its own extension process and is
/// driven by `TunnelController` instead.
@MainActor
protocol CaptureBackend: AnyObject {
    var listenAddress: String { get }
    func start(events: ProxyEventHandler) throws
    func stop()
}

/// Forwards backend callbacks (which may arrive off-main) to the main actor.
private final class EventBridge: ProxyEventHandler, @unchecked Sendable {
    private weak var store: IOSCaptureStore?
    init(store: IOSCaptureStore) { self.store = store }

    func flowDidStart(_ flow: Flow) {
        Task { @MainActor in self.store?.ingestStart(flow) }
    }
    func flowDidComplete(_ flow: Flow) {
        Task { @MainActor in self.store?.ingestComplete(flow) }
    }
    func flowDidUpdate(_ flow: Flow) {
        Task { @MainActor in self.store?.ingestUpdate(flow) }
    }
    func proxyDidLog(_ message: String) {
        Task { @MainActor in self.store?.ingestLog(message) }
    }
}
#endif
