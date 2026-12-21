import Foundation

/// Tools that act on Weaver itself rather than on captured traffic.
extension WeaverTools {
    static let actionsOff = "Actions are off. Ask the user to turn on Allow assistants to take actions in Weaver › Settings › AI Assistants."
    static let thisMacWaitSeconds = 120

    static func openWindow(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(name: "open_weaver", title: "Open Weaver",
                description: "Show Weaver's window so the user can look at the traffic. Ends a headless run; captured traffic stays.",
                inputSchema: schema([:]), readOnly: false) { [weak source] _ in
            guard let source else { return .failure("Weaver is closing.") }
            source.mcpShowWindow()
            return .text("Weaver's window is open.")
        }
    }

    static func quit(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(name: "quit_weaver", title: "Quit Weaver",
                description: "Quit Weaver when it runs headless. Captured traffic that wasn't saved is lost. Weaver also quits by itself when the assistant disconnects.",
                inputSchema: schema([:]), readOnly: false, destructive: true) { [weak source] _ in
            guard let source else { return .failure("Weaver is closing.") }
            guard source.mcpQuit() else {
                return .failure("Weaver is open in a window, so the user quits it.")
            }
            return .text("Weaver is quitting.")
        }
    }

    static func captureThisMac(_ source: MCPCaptureSource) -> MCPTool {
        MCPTool(
            name: "capture_this_mac", title: "Capture this Mac",
            description: """
                Route this Mac's own traffic through Weaver (on: true), or stop (on: false). Without it, \
                only apps pointed at Weaver's proxy are captured. macOS asks the user for their password \
                the first time. Only works when the user has turned on Allow assistants to take actions.
                """,
            inputSchema: schema(["on": prop("boolean", "Route this Mac's traffic through Weaver.")], required: ["on"]),
            readOnly: false, destructive: true) { [weak source] arguments in
            guard let source else { return .failure("Weaver is closing.") }
            guard let on = arguments["on"]?.bool else { throw MCPArgumentError("on must be true or false") }
            guard source.mcpAllowsSending else { return .failure(actionsOff) }
            source.mcpSetCaptureThisMac(on)
            let deadline = Date().addingTimeInterval(TimeInterval(thisMacWaitSeconds))
            while source.mcpStatus.thisMacState == "configuring", Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let status = source.mcpStatus
            var result: [String: JSON] = ["thisMac": .string(status.thisMacState)]
            if on, !status.isCapturing {
                result["note"] = .string("Capture is stopped, so nothing is routed until it starts.")
            }
            return .json(.object(result))
        }
    }
}
