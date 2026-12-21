import Foundation

/// A tool an assistant can call.
public struct MCPTool: Sendable {
    public let name: String
    public let title: String
    public let description: String
    public let inputSchema: JSON
    public let readOnly: Bool
    public let destructive: Bool
    public let run: @MainActor @Sendable (_ arguments: JSON) async throws -> MCPToolResult

    public init(name: String, title: String, description: String, inputSchema: JSON, readOnly: Bool = true, destructive: Bool = false,
                run: @escaping @MainActor @Sendable (_ arguments: JSON) async throws -> MCPToolResult) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
        self.destructive = destructive
        self.run = run
    }

    var listing: JSON {
        .object([
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": .object([
                "title": .string(title),
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(destructive),
                "openWorldHint": .bool(!readOnly),
            ]),
        ])
    }
}

public struct MCPToolResult: Sendable, Equatable {
    public var text: String
    public var structured: JSON?
    public var isError: Bool

    /// A result the model reads as JSON text, also sent as structured content.
    public static func json(_ value: JSON) -> MCPToolResult {
        MCPToolResult(text: value.text(pretty: true), structured: value, isError: false)
    }

    public static func text(_ text: String) -> MCPToolResult {
        MCPToolResult(text: text, structured: nil, isError: false)
    }

    /// A failure the model should see and can recover from (a bad id, say).
    public static func failure(_ message: String) -> MCPToolResult {
        MCPToolResult(text: message, structured: nil, isError: true)
    }

    var payload: JSON {
        var result: [String: JSON] = [
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "isError": .bool(isError),
        ]
        // structuredContent must be an object.
        if case .object = structured { result["structuredContent"] = structured }
        return .object(result)
    }
}

/// Thrown by a tool for arguments it can't use; reported as a tool error.
public struct MCPArgumentError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Answers MCP JSON-RPC messages. Transport-free: a transport hands it one
/// message body and sends back what it returns.
@MainActor
public final class MCPServerCore {
    public nonisolated static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let name: String
    let version: String
    let instructions: String
    private let tools: [String: MCPTool]
    private let toolOrder: [String]

    public init(name: String, version: String, instructions: String, tools: [MCPTool]) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.tools = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        self.toolOrder = tools.map(\.name)
    }

    /// The reply to one message body, or nil when it needs none
    /// (notifications and responses).
    public func handle(_ body: Data) async -> Data? {
        guard let message = try? JSON.decode(body) else {
            return Self.error(id: .null, code: -32700, message: "Parse error").encoded()
        }
        return await handle(message)?.encoded()
    }

    public func handle(_ message: JSON) async -> JSON? {
        guard case .object = message, let method = message["method"]?.string else {
            // A response to something we never send, or junk.
            if message["result"] != nil || message["error"] != nil { return nil }
            return Self.error(id: message["id"] ?? .null, code: -32600, message: "Invalid Request")
        }
        guard let id = message["id"], id != .null else { return nil }   // notification
        let params = message["params"] ?? .object([:])

        if let result = immediateResult(method, params) {
            return Self.result(id: id, result)
        }
        guard method == "tools/call" else {
            return Self.error(id: id, code: -32601, message: "Method not found: \(method)")
        }
        guard let name = params["name"]?.string else {
            return Self.error(id: id, code: -32602, message: "Missing tool name")
        }
        guard let tool = tools[name] else {
            return Self.error(id: id, code: -32602, message: "Unknown tool: \(name)")
        }
        let arguments = params["arguments"] ?? .object([:])
        let result: MCPToolResult
        do {
            result = try await tool.run(arguments)
        } catch {
            result = .failure(String(describing: error))
        }
        return Self.result(id: id, result.payload)
    }

    /// Methods answered without touching captured traffic.
    public nonisolated static let standbyMethods = [
        "initialize", "ping", "tools/list", "resources/list", "resources/templates/list", "prompts/list",
    ]

    /// Replies the stdio helper gives while Weaver isn't running, so starting
    /// an assistant doesn't start Weaver. Only a tool call does.
    public func standby() -> JSON {
        .object([
            "supportedVersions": .array(Self.supportedVersions.map(JSON.string)),
            "replies": .object(Dictionary(uniqueKeysWithValues: Self.standbyMethods.compactMap { method in
                immediateResult(method, .object([:])).map { (method, $0) }
            })),
        ])
    }

    private func immediateResult(_ method: String, _ params: JSON) -> JSON? {
        switch method {
        case "initialize": initialize(params)
        case "ping": .object([:])
        case "tools/list": .object(["tools": .array(toolOrder.compactMap { tools[$0]?.listing })])
        case "resources/list": .object(["resources": .array([])])
        case "resources/templates/list": .object(["resourceTemplates": .array([])])
        case "prompts/list": .object(["prompts": .array([])])
        default: nil
        }
    }

    private func initialize(_ params: JSON) -> JSON {
        let requested = params["protocolVersion"]?.string ?? ""
        let version = Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[0]
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
            "serverInfo": .object([
                "name": .string(name),
                "title": .string("Weaver"),
                "version": .string(self.version),
            ]),
            "instructions": .string(instructions),
        ])
    }

    static func result(id: JSON, _ result: JSON) -> JSON {
        .object(["jsonrpc": .string("2.0"), "id": id, "result": result])
    }

    static func error(id: JSON, code: Int, message: String) -> JSON {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(["code": .int(code), "message": .string(message)]),
        ])
    }
}
