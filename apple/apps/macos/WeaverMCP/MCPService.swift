import Foundation
import Combine

/// Where the server listens and the token clients must send. Written to a
/// file only this user can read, so the bundled stdio helper can find it.
public struct MCPEndpoint: Codable, Equatable, Sendable {
    public var port: Int
    public var token: String

    public var url: String { "http://127.0.0.1:\(port)\(MCPHTTPServer.path)" }

    public static let defaultPort = 9190

    public static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("mcp-endpoint.json")
    }

    /// The replies the helper gives while Weaver isn't running.
    public static func standbyURL(in directory: URL) -> URL {
        directory.appendingPathComponent("mcp-standby.json")
    }

    static func load(from directory: URL) -> MCPEndpoint? {
        (try? Data(contentsOf: fileURL(in: directory))).flatMap { try? JSONDecoder().decode(MCPEndpoint.self, from: $0) }
    }

    func save(to directory: URL) throws {
        let url = Self.fileURL(in: directory)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Runs the MCP server while the user has it turned on.
@MainActor
public final class MCPService: ObservableObject {
    public enum State: Equatable {
        case off
        case running
        case failed(String)
    }

    @Published public private(set) var state = State.off
    @Published public private(set) var endpoint: MCPEndpoint
    @Published public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            isEnabled ? start() : stop()
        }
    }
    @Published public var hidesCredentials: Bool {
        didSet { defaults.set(hidesCredentials, forKey: Keys.hidesCredentials) }
    }
    /// Lets assistants resend captured requests. Off until the user allows it.
    @Published public var allowsSending: Bool {
        didSet { defaults.set(allowsSending, forKey: Keys.allowsSending) }
    }

    public var statusText: String {
        switch state {
        case .off: "Off"
        case .running: "Listening on \(endpoint.url)"
        case .failed(let message): message
        }
    }

    /// The stdio helper bundled next to the app's executable, for clients
    /// that only launch commands.
    public var helperPath: String? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/weaver-mcp")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url.path : nil
    }

    private let directory: URL
    private let defaults: UserDefaults
    private weak var source: MCPCaptureSource?
    /// Told about each helper process that sends a request.
    public var onClient: (@MainActor (pid_t) -> Void)?
    private var server: MCPHTTPServer?

    /// Read before launch, to refuse a headless start the user never allowed.
    public nonisolated static let enabledKey = "mcpEnabled"

    private enum Keys {
        static let enabled = MCPService.enabledKey
        static let hidesCredentials = "mcpHidesCredentials"
        static let allowsSending = "mcpAllowsSending"
    }

    public init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        self.endpoint = MCPEndpoint.load(from: directory)
            ?? MCPEndpoint(port: MCPEndpoint.defaultPort, token: MCPHTTPServer.makeToken())
        self.isEnabled = defaults.bool(forKey: Keys.enabled)
        self.hidesCredentials = defaults.object(forKey: Keys.hidesCredentials) as? Bool ?? true
        self.allowsSending = defaults.bool(forKey: Keys.allowsSending)
    }

    /// Starts serving `source`, if the user turned the server on.
    public func attach(_ source: MCPCaptureSource) {
        self.source = source
        if isEnabled { start() }
    }

    /// A new token; clients set up with the old one stop working.
    public func regenerateToken() {
        endpoint.token = MCPHTTPServer.makeToken()
        restart()
    }

    public func setPort(_ port: Int) {
        guard (1024...65535).contains(port), port != endpoint.port else { return }
        endpoint.port = port
        restart()
    }

    private func restart() {
        persist()
        if isEnabled {
            stop()
            start()
        }
    }

    private func persist() {
        do {
            try endpoint.save(to: directory)
        } catch {
            state = .failed("Couldn't save the server settings: \(error.localizedDescription)")
        }
    }

    private func start() {
        guard server == nil, let source else { return }
        persist()
        let core = MCPServerCore(name: "weaver", version: Self.appVersion, instructions: WeaverTools.instructions,
                                 tools: WeaverTools.all(source: source))
        try? core.standby().encoded().write(to: MCPEndpoint.standbyURL(in: directory), options: .atomic)
        let server = MCPHTTPServer(port: endpoint.port, token: endpoint.token, observeClient: { [weak self] pid in
            Task { @MainActor in self?.onClient?(pid) }
        }) { body in
            await core.handle(body)
        }
        do {
            try server.start()
            self.server = server
            state = .running
        } catch {
            state = .failed("Port \(endpoint.port) is in use. Pick another port.")
        }
    }

    private func stop() {
        server?.stop()
        server = nil
        state = .off
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
