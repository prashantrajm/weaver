import Foundation

/// How to connect each AI client to Weaver. Clients that launch a command use
/// the bundled helper, which reads the token itself, so no secret ends up in
/// their config. The rest connect over HTTP with the token.
public enum MCPClientSetup: String, CaseIterable, Identifiable, Sendable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case claudeDesktop = "Claude Desktop"
    case cursor = "Cursor"
    case other = "Other"

    public var id: Self { self }

    /// Where the snippet goes.
    public func instructions(helperPath: String?) -> String {
        switch self {
        case .claudeCode: "Run this in Terminal."
        case .codex: helperPath == nil ? "Add this to ~/.codex/config.toml." : "Run this in Terminal."
        case .claudeDesktop: helperPath == nil
            ? "Claude Desktop needs Weaver.app installed. Move it to Applications and open it from there."
            : "Add this to ~/Library/Application Support/Claude/claude_desktop_config.json, then restart Claude."
        case .cursor: "Add this to ~/.cursor/mcp.json."
        case .other: "Any client that speaks MCP over Streamable HTTP can connect with this URL and header."
        }
    }

    /// Whether this client's setup can start Weaver when it's closed. Only
    /// the helper can; a URL needs Weaver running.
    public func canStartWeaver(helperPath: String?) -> Bool {
        helperPath != nil && [.claudeCode, .codex, .claudeDesktop].contains(self)
    }

    /// `headless` makes the helper start Weaver in the background when needed.
    public func snippet(endpoint: MCPEndpoint, helperPath: String?, headless: Bool = false) -> String? {
        let header = "Authorization: Bearer \(endpoint.token)"
        let flag = headless ? " \(HeadlessLaunch.flag)" : ""
        switch self {
        case .claudeCode:
            if let helperPath { return "claude mcp add --scope user weaver -- \(Self.quoted(helperPath))\(flag)" }
            return "claude mcp add --scope user --transport http weaver \(endpoint.url) --header \"\(header)\""
        case .codex:
            if let helperPath { return "codex mcp add weaver -- \(Self.quoted(helperPath))\(flag)" }
            return """
                [mcp_servers.weaver]
                url = "\(endpoint.url)"
                http_headers = { Authorization = "Bearer \(endpoint.token)" }
                """
        case .claudeDesktop:
            guard let helperPath else { return nil }
            let server: [String: Any] = headless ? ["command": helperPath, "args": [HeadlessLaunch.flag]] : ["command": helperPath]
            return Self.json(["mcpServers": ["weaver": server]])
        case .cursor:
            return Self.json(["mcpServers": ["weaver": [
                "url": endpoint.url,
                "headers": ["Authorization": "Bearer \(endpoint.token)"],
            ]]])
        case .other:
            return "\(endpoint.url)\n\(header)"
        }
    }

    private static func quoted(_ path: String) -> String {
        path.contains(" ") ? "\"\(path)\"" : path
    }

    private static func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object,
                                                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
