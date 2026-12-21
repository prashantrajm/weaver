import Foundation
import SwiftUI
import WeaverCore
import InspectorKit
import WeaverMCP
import UniformTypeIdentifiers

/// Owns the CA, the proxy, and the live capture state. Bridges proxy events
/// (delivered on NIO threads) onto the main actor for the SwiftUI inspector.
@MainActor
final class CaptureController: ObservableObject {

    /// What the inspector shows: the opened session, or else live traffic.
    var flows: [Flow] { session?.flows ?? liveFlows }
    @Published private var liveFlows: [Flow] = []
    /// A saved session being viewed. Capture goes on behind it.
    @Published private(set) var session: CaptureSession?
    @Published var sessionError: String?
    let marks = FlowMarks()
    let saved = SavedRequests(directory: CaptureController.supportDirectory().appendingPathComponent("Saved Requests"))
    let mcp = MCPService(directory: CaptureController.supportDirectory())
    /// The request being named before it is saved, or renamed.
    @Published var savedForm: SavedRequestForm?
    /// The request open in the editor.
    @Published var editor: RequestEditorViewModel?
    /// The request Weaver sent last, for the list to select.
    @Published private(set) var lastSent: Flow.ID?
    private(set) lazy var sender = RequestSender { [weak self] in self?.objectWillChange.send() }

    @Published private(set) var isRunning = false
    @Published private(set) var statusMessage = "Not running"
    @Published private(set) var trustState: CAManager.TrustState = .notInstalled
    @Published private(set) var trustChecked = false
    @Published private(set) var isTrustingCA = false
    @Published private(set) var trustAttemptFailed = false
    @Published private(set) var isRemovingCA = false
    /// The settings page shown in place of the traffic, or nil for the traffic.
    @Published var settingsSection: SettingsSection?
    @Published var isRecording = true
    @Published var blockHTTP3 = HTTP3Policy.blockHTTP3.value {
        didSet { HTTP3Policy.blockHTTP3.value = blockHTTP3 }
    }

    /// Leave Apple's own services out of the capture.
    @Published var skipAppleServices: Bool = UserDefaults.standard.object(forKey: "skipAppleServices") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(skipAppleServices, forKey: "skipAppleServices")
            hostFilter.skipsAppleServices = skipAppleServices
            if isRunning, captureThisMac { enableSystemProxy() }
        }
    }

    // Throughput (bytes since last sample).
    @Published private(set) var bytesIn = 0
    @Published private(set) var bytesOut = 0

    // Bind all interfaces so a device on the same Wi-Fi can reach the proxy;
    // `lanAddress` is what the user enters as the HTTP proxy on that device.
    let listenHost = "0.0.0.0"
    let listenPort = 9090
    @Published private(set) var lanAddress: String?

    // MARK: This Mac (automatic system proxy)

    /// What the Mac's own system proxy is currently doing.
    enum SystemProxyState: Equatable {
        case off
        case configuring
        /// Services routed through Weaver, e.g. ["Wi-Fi"].
        case on([String])
        case failed(String)
    }

    /// Route this Mac's own traffic through Weaver whenever the proxy runs.
    /// On by default: the Mac that installed Weaver should be captured with
    /// zero setup. Persisted so an explicit opt-out sticks, except during a
    /// headless run, which starts with it off and leaves the saved choice alone.
    @Published var captureThisMac: Bool = UserDefaults.standard.object(forKey: "captureThisMac") as? Bool ?? true {
        didSet {
            if !isHeadless { UserDefaults.standard.set(captureThisMac, forKey: "captureThisMac") }
            guard isRunning else { return }
            captureThisMac ? enableSystemProxy() : disableSystemProxy()
        }
    }
    @Published private(set) var systemProxyState: SystemProxyState = .off

    /// Started by an assistant with no window (`--headless`).
    @Published private(set) var isHeadless = false
    private var clients: ClientWatch?
    private var isBootstrapping = false

    private var systemProxy: SystemProxyConfigurator?
    /// The configurator isn't thread-safe and the admin prompt blocks, so every
    /// call goes through this one serial queue, off the main actor.
    private let systemProxyQueue = DispatchQueue(label: "com.weaver.system-proxy", qos: .userInitiated)
    private var terminationObserver: NSObjectProtocol?
    private var signalSources: [DispatchSourceSignal] = []

    /// The address to point a device at: the LAN IP if known, else loopback.
    var deviceProxyHost: String { lanAddress ?? "127.0.0.1" }

    /// Host rules shared with the proxy. The bypass list lasts for the
    /// session; the others are saved.
    let hostFilter = HostFilter()
    @Published private(set) var bypassList: [String] = []
    @Published private(set) var blockList: [String] = HostFilter.normalize(
        UserDefaults.standard.stringArray(forKey: RuleList.block.defaultsKey) ?? [])
    @Published private(set) var allowList: [String] = HostFilter.normalize(
        UserDefaults.standard.stringArray(forKey: RuleList.allow.defaultsKey) ?? [])
    @Published private(set) var allowedApps: [String] = HostFilter.normalize(
        UserDefaults.standard.stringArray(forKey: RuleList.allowApps.defaultsKey) ?? [])

    let mapLocal: MapLocalStore
    /// The Map Local rule open in the editor.
    @Published var mapLocalForm: MapLocalForm?
    @Published var mapLocalError: String?

    let breakpoints: BreakpointStore
    /// The breakpoint rule open in the editor.
    @Published var breakpointForm: BreakpointForm?
    /// The pause being reviewed.
    @Published var pausedEditor: PausedEditor?

    enum RuleList: CaseIterable {
        case bypass, block, allow, allowApps

        var defaultsKey: String {
            switch self {
            case .bypass: "bypassList"
            case .block: "blockList"
            case .allow: "allowList"
            case .allowApps: "allowedApps"
            }
        }
    }

    /// Only the allow list's hosts and apps are being captured.
    var isAllowListActive: Bool { !allowList.isEmpty || !allowedApps.isEmpty }

    private var caManager: CAManager?
    /// Attributes this Mac's connections to their originating process (by
    /// PID, not User-Agent). Kept across restarts for its metadata cache.
    private let processResolver = LocalProcessResolver()
    private var server: ProxyServer?
    private var eventBridge: EventBridge?

    var caCertificateURL: URL? { caManager?.certificatePEMURL }

    init() {
        let rules = UserDefaults.standard.data(forKey: Self.mapLocalKey)
            .flatMap { try? JSONDecoder().decode([MapLocalRule].self, from: $0) } ?? []
        mapLocal = MapLocalStore(mapLocal: hostFilter.mapLocal,
                                 directory: Self.supportDirectory().appendingPathComponent("Map Local"),
                                 rules: rules) { rules in
            UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: Self.mapLocalKey)
        }
        let breakpointRules = UserDefaults.standard.data(forKey: Self.breakpointsKey)
            .flatMap { try? JSONDecoder().decode([BreakpointRule].self, from: $0) } ?? []
        breakpoints = BreakpointStore(breakpoints: hostFilter.breakpoints, rules: breakpointRules) { rules in
            UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: Self.breakpointsKey)
        }
        hostFilter.skipsAppleServices = skipAppleServices
        hostFilter.replaceBlock(with: blockList)
        hostFilter.replaceAllow(hosts: allowList, apps: allowedApps)
        if let launch = HeadlessLaunch(arguments: CommandLine.arguments) {
            startHeadless(launch)
        } else {
            mcp.attach(self)
        }
    }

    private func startHeadless(_ launch: HeadlessLaunch) {
        isHeadless = true
        // The Mac's traffic goes through Weaver only when someone asks, never
        // just because an assistant started it.
        captureThisMac = false
        let clients = ClientWatch { NSApp.terminate(nil) }
        self.clients = clients
        launch.ownerPID.map(clients.watch)
        mcp.onClient = { [weak self] pid in self?.clients?.watch(pid) }
        AppWindow.onShow = { [weak self] in self?.endHeadless() }
        // Serve only once capturing, so the assistant's first call sees traffic flowing.
        Task {
            await bootstrap()
            start()
            mcp.attach(self)
        }
    }

    private static let mapLocalKey = "mapLocalRules"
    private static let breakpointsKey = "breakpointRules"

    /// Loads (or generates) the CA off the main thread. Keychain access can
    /// block on a system prompt, so this must not run during view/window init.
    func bootstrap() async {
        guard caManager == nil, !isBootstrapping else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        lanAddress = LocalAddress.primaryIPv4()
        statusMessage = "Preparing certificate authority…"
        let result: Result<(CAManager, CAManager.TrustState), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let manager = try CAManager()
                return .success((manager, manager.trustState()))
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let (manager, trust)):
            self.caManager = manager
            self.trustState = trust
            self.trustChecked = true
            self.statusMessage = "Ready — press Start"
        case .failure(let error):
            self.statusMessage = "CA init failed: \(error)"
        }

        let configurator = SystemProxyConfigurator(snapshotDirectory: Self.supportDirectory())
        self.systemProxy = configurator
        installRestoreOnExit()
        await recoverSystemProxyIfNeeded(configurator)
    }

    private static func supportDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Weaver", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func start() {
        guard let caManager, server == nil else {
            if caManager == nil { statusMessage = "Still preparing CA…" }
            return
        }
        let bridge = EventBridge(controller: self)
        self.eventBridge = bridge
        self.lanAddress = LocalAddress.primaryIPv4()
        let server = ProxyServer(host: listenHost, port: listenPort,
                                 ca: caManager.authority, events: bridge, filter: hostFilter,
                                 clientResolver: processResolver)
        do {
            try server.start()
            self.server = server
            self.isRunning = true
            self.statusMessage = "Listening on \(deviceProxyHost):\(listenPort)"
        } catch {
            self.statusMessage = "Start failed: \(error)"
            return
        }
        if captureThisMac { enableSystemProxy() }
    }

    func stop() {
        let server = self.server
        self.server = nil
        eventBridge = nil
        isRunning = false
        statusMessage = "Stopped"
        // Put the system proxy back *before* the listener goes away, so the
        // Mac's apps never see a proxy that refuses connections.
        disableSystemProxy {
            server?.shutdown()
        }
    }

    func toggleRun() { isRunning ? stop() : start() }

    // Clearing acts on live traffic; it's disabled while a session is open.

    func clear() {
        removeLive { _ in true }
        bytesIn = 0
        bytesOut = 0
    }

    /// Clear only the requests from one app group (keeps everything else) — so a
    /// chatty app doesn't bury the endpoint you're hunting for.
    func clearApp(_ name: String) {
        removeLive { $0.appDisplayName == name }
    }

    /// Clear only the requests for one domain.
    func clearDomain(_ host: String) {
        removeLive { $0.host == host }
    }

    private func removeLive(where matches: (Flow) -> Bool) {
        guard session == nil else { return }
        liveFlows.filter(matches).forEach(sender.stop)
        marks.remove(liveFlows.filter(matches).map(\.id))
        liveFlows.removeAll(where: matches)
    }

    // MARK: - Sessions

    func openSessionPanel() {
        let panel = NSOpenPanel()
        panel.message = "Open a Weaver session or a HAR file"
        panel.allowedContentTypes = [SessionFile.fileExtension, "har", "json"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await openSession(url) }
    }

    func openSession(_ url: URL) async {
        let name = url.deletingPathExtension().lastPathComponent
        let result = await Task.detached(priority: .userInitiated) {
            Result { try SessionFile.open(Data(contentsOf: url), name: name) }
        }.value
        switch result {
        case .success(let opened):
            closeSession()
            marks.add(opened.marks)
            session = opened
        case .failure(let error):
            sessionError = error.localizedDescription
        }
    }

    func closeSession() {
        guard let session else { return }
        self.session = nil
        // Requests sent from the session stay in the live list, with their marks.
        marks.remove(Set(session.flows.map(\.id)).subtracting(liveFlows.map(\.id)))
    }

    func saveSessionPanel() {
        let panel = NSSavePanel()
        panel.message = "The file holds full requests and responses, including any passwords and tokens in them."
        panel.nameFieldStringValue = session?.name ?? "Weaver Session"
        panel.allowedContentTypes = [UTType(filenameExtension: SessionFile.fileExtension) ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let flows = flows, marks = marks.marks
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SessionFile.encode(flows, marks: marks).write(to: url, options: .atomic) }
            }.value
            if case .failure(let error) = result { sessionError = error.localizedDescription }
        }
    }

    // MARK: - Sending requests

    /// Sent requests are listed even while recording is paused.
    @discardableResult
    func send(_ request: ValidatedRequest) -> Flow {
        let flow = sender.send(request)
        liveFlows.append(flow)
        session?.flows.append(flow)
        lastSent = flow.id
        return flow
    }

    func resend(_ flow: Flow) {
        guard flow.canResend, let request = try? RequestDraft(flow: flow).validated() else { return }
        send(request)
    }

    func compose() { editor = .compose() }
    func edit(_ flow: Flow) { editor = RequestEditorViewModel(flow: flow) }

    // MARK: - Host rules

    func addBypass(_ pattern: String) { add(pattern, to: .bypass) }
    func removeBypass(_ pattern: String) { remove(pattern, from: .bypass) }

    func entries(in list: RuleList) -> [String] {
        switch list {
        case .bypass: bypassList
        case .block: blockList
        case .allow: allowList
        case .allowApps: allowedApps
        }
    }

    func add(_ entry: String, to list: RuleList) {
        set(HostFilter.normalize(entries(in: list) + [entry]), for: list)
    }

    func remove(_ entry: String, from list: RuleList) {
        set(entries(in: list).filter { $0 != entry }, for: list)
    }

    private func set(_ entries: [String], for list: RuleList) {
        switch list {
        case .bypass:
            hostFilter.replaceBypass(with: entries)
            bypassList = entries
            return
        case .block:
            hostFilter.replaceBlock(with: entries)
            blockList = entries
        case .allow, .allowApps:
            if list == .allow { allowList = entries } else { allowedApps = entries }
            hostFilter.replaceAllow(hosts: allowList, apps: allowedApps)
        }
        UserDefaults.standard.set(entries, forKey: list.defaultsKey)
    }

    // MARK: - Map Local

    /// Save `flow`'s response as a file and answer its URL with it from now on.
    func mapLocal(_ flow: Flow) {
        do {
            mapLocalForm = MapLocalForm(rule: try mapLocal.addRule(from: flow), isNew: true)
        } catch {
            mapLocalError = "Couldn't save the response: \(error.localizedDescription)"
        }
    }

    func editMapLocal(_ rule: MapLocalRule) { mapLocalForm = MapLocalForm(rule: rule, isNew: false) }

    // MARK: - Breakpoints

    /// Stop `flow`'s method and URL from now on, and open the new rule.
    func addBreakpoint(for flow: Flow, request: Bool, response: Bool) {
        let rule = BreakpointStore.rule(for: flow, request: request, response: response)
        breakpoints.save(rule)
        breakpointForm = BreakpointForm(rule: rule, isNew: true)
    }

    func review(_ hit: BreakpointHit) {
        shownPauses.insert(hit.id)
        pausedEditor = PausedEditor(hit: hit)
    }

    /// Pauses already opened once; put aside, they wait for the banner.
    private var shownPauses: Set<UUID> = []

    /// Open the oldest new pause when nothing else is on screen, and close
    /// one that ended elsewhere (the app gave up on it).
    func showNextPause() {
        let waiting = Set(breakpoints.paused.map(\.id))
        shownPauses.formIntersection(waiting)
        if let editor = pausedEditor, !waiting.contains(editor.id) { pausedEditor = nil }
        guard pausedEditor == nil, editor == nil, savedForm == nil, mapLocalForm == nil, breakpointForm == nil,
              let next = breakpoints.paused.first(where: { !shownPauses.contains($0.id) }) else { return }
        review(next)
    }

    // MARK: - System proxy (this Mac)

    /// Trusts the CA if needed (so HTTPS from Mac apps decrypts), then points
    /// the Mac's network services at the proxy. Each step may show one admin
    /// prompt; a cancelled prompt turns the option off rather than nagging.
    private func enableSystemProxy() {
        guard let systemProxy else { return }
        systemProxyState = .configuring
        let needsTrust = trustState != .trusted
        let caManager = self.caManager
        let port = listenPort
        let skipped = skipAppleServices ? AppleServices.proxyExceptions : []
        systemProxyQueue.async { [weak self] in
            var trust: CAManager.TrustState?
            if needsTrust, let caManager {
                _ = try? caManager.installAndTrust()
                trust = caManager.trustState()
            }
            guard trust == nil || trust == .trusted else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let trust { self.trustState = trust }
                    self.systemProxyState = .failed("certificate not trusted")
                    self.statusMessage = "Certificate not trusted, so this Mac isn't routed through Weaver"
                }
                return
            }
            let outcome = Result { try systemProxy.enable(host: "127.0.0.1", port: port, skipping: skipped) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let trust { self.trustState = trust }
                switch outcome {
                case .success(let services):
                    self.systemProxyState = .on(services)
                    self.statusMessage = "Capturing this Mac (\(services.joined(separator: ", ")))"
                case .failure(let error):
                    self.systemProxyState = .failed(String(describing: error))
                    self.statusMessage = "This Mac not captured: \(error)"
                    if case SystemProxyConfigurator.Failure.authorizationCancelled = error {
                        self.captureThisMac = false
                    }
                }
            }
        }
    }

    private func disableSystemProxy(then completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard let systemProxy, systemProxyState != .off else {
            completion?()
            return
        }
        systemProxyQueue.async { [weak self] in
            let outcome = Result { try systemProxy.restore() }
            Task { @MainActor [weak self] in
                switch outcome {
                case .success:
                    self?.systemProxyState = .off
                case .failure(let error):
                    self?.systemProxyState = .failed(String(describing: error))
                    self?.statusMessage = "Couldn't restore system proxy: \(error)"
                }
                completion?()
            }
        }
    }

    /// A snapshot left on disk means the last run died with the system proxy
    /// pointing at us. Restore it before anything else — a proxy nobody is
    /// listening on takes the whole Mac offline.
    private func recoverSystemProxyIfNeeded(_ configurator: SystemProxyConfigurator) async {
        guard configurator.hasSnapshot else { return }
        let port = listenPort
        let restored: Result<Bool, Error> = await withCheckedContinuation { continuation in
            systemProxyQueue.async {
                continuation.resume(returning: Result { try configurator.recoverIfNeeded(host: "127.0.0.1", port: port) })
            }
        }
        switch restored {
        case .success(true): statusMessage = "Restored this Mac's network settings from the last session"
        case .success(false): break
        case .failure(let error): statusMessage = "Couldn't restore system proxy: \(error)"
        }
    }

    /// Restore synchronously on normal quit and on SIGINT/SIGTERM (Ctrl-C under
    /// `swift run`, `kill`). A hard crash is covered by `recoverSystemProxyIfNeeded`.
    private func installRestoreOnExit() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreSystemProxyBlocking() }
        }
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.restoreSystemProxyBlocking() }
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func restoreSystemProxyBlocking() {
        guard let systemProxy, systemProxyState != .off else { return }
        systemProxyQueue.sync { try? systemProxy.restore() }
        systemProxyState = .off
    }

    // MARK: - Trust management

    func installAndTrustCA() {
        guard let caManager, !isTrustingCA else { return }
        isTrustingCA = true
        trustAttemptFailed = false
        DispatchQueue.global().async {
            _ = try? caManager.installAndTrust()
            let state = caManager.trustState()
            Task { @MainActor in
                self.isTrustingCA = false
                self.trustAttemptFailed = state != .trusted
                self.trustState = state
                self.statusMessage = state == .trusted ? "Certificate trusted" : "Certificate not trusted"
                if state == .trusted, self.isRunning, self.captureThisMac, self.systemProxyState != .configuring {
                    if case .on = self.systemProxyState {} else { self.enableSystemProxy() }
                }
            }
        }
    }

    /// Takes this Mac off the proxy first, since browsing through Weaver with
    /// an untrusted CA fails, then removes the CA's trust and certificate.
    func removeCA() {
        guard let caManager, !isRemovingCA, !isTrustingCA else { return }
        isRemovingCA = true
        disableSystemProxy { [weak self] in
            DispatchQueue.global().async {
                let removed = caManager.uninstall()
                let state = caManager.trustState()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRemovingCA = false
                    self.trustAttemptFailed = false
                    self.trustState = state
                    self.statusMessage = removed ? "Certificate removed" : "Certificate still trusted"
                }
            }
        }
    }

    func refreshTrustState() {
        guard let caManager else { return }
        DispatchQueue.global().async {
            let state = caManager.trustState()
            Task { @MainActor in self.trustState = state }
        }
    }

    func revealCACertificate() {
        guard let caManager else { return }
        NSWorkspace.shared.activateFileViewerSelecting([caManager.certificatePEMURL])
    }

    // MARK: - Event ingestion (called from EventBridge on the main actor)

    fileprivate func ingestStart(_ flow: Flow) {
        guard isRecording else { return }
        liveFlows.append(flow)
        bytesOut += flow.requestSize
    }

    fileprivate func ingestComplete(_ flow: Flow) {
        bytesIn += flow.responseSize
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

extension CaptureController: MCPCaptureSource {
    var mcpFlows: [Flow] { flows }
    var mcpHidesCredentials: Bool { mcp.hidesCredentials }
    var mcpAllowsSending: Bool { mcp.allowsSending }
    func mcpSend(_ request: ValidatedRequest) -> Flow { send(request) }
    var mcpStatus: MCPCaptureStatus {
        MCPCaptureStatus(isCapturing: isRunning, isRecording: isRecording,
                         proxyAddress: "\(deviceProxyHost):\(listenPort)",
                         capturesThisMac: captureThisMac, thisMacState: thisMacState,
                         openSession: session?.name, isHeadless: isHeadless)
    }

    private var thisMacState: String {
        switch systemProxyState {
        case .off: "off"
        case .configuring: "configuring"
        case .on: "on"
        case .failed(let reason): "failed: \(reason)"
        }
    }

    func mcpShowWindow() { AppWindow.show() }

    /// The user can see Weaver now, so it stays open after the assistant leaves.
    private func endHeadless() {
        clients?.stop()
        clients = nil
        isHeadless = false
    }

    func mcpQuit() -> Bool {
        guard isHeadless else { return false }
        // Give the reply time to reach the assistant.
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            NSApp.terminate(nil)
        }
        return true
    }

    func mcpSetCaptureThisMac(_ on: Bool) {
        // Already on but not applied, e.g. after a cancelled password prompt: try again.
        if on, captureThisMac, isRunning {
            enableSystemProxy()
        } else {
            captureThisMac = on
        }
    }
}

/// Forwards proxy callbacks (arriving on NIO threads) to the main actor.
private final class EventBridge: ProxyEventHandler, @unchecked Sendable {
    private weak var controller: CaptureController?
    init(controller: CaptureController) { self.controller = controller }

    func flowDidStart(_ flow: Flow) {
        Task { @MainActor in controller?.ingestStart(flow) }
    }
    func flowDidComplete(_ flow: Flow) {
        Task { @MainActor in controller?.ingestComplete(flow) }
    }
    func flowDidUpdate(_ flow: Flow) {
        Task { @MainActor in controller?.ingestUpdate(flow) }
    }
    func proxyDidLog(_ message: String) {
        Task { @MainActor in controller?.ingestLog(message) }
    }
}
