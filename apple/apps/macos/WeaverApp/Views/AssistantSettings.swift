import SwiftUI
import InspectorKit
import WeaverMCP

/// The MCP server that lets AI assistants read captured traffic.
struct AssistantSettings: View {
    @EnvironmentObject var mcp: MCPService
    @State private var client = MCPClientSetup.claudeCode
    @State private var portText = ""
    @State private var confirmingRegenerate = false
    @State private var startsWeaver = true

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup("MCP Server") {
                SettingsToggle("Allow AI assistants", icon: "sparkles",
                               detail: "Runs an MCP server on this Mac so assistants such as Claude and Codex can read the traffic Weaver captures. Only apps on this Mac that have the token can connect.",
                               isOn: $mcp.isEnabled)
                RowDivider()
                SettingsToggle("Hide credentials", icon: "eye.slash",
                               detail: "Authorization headers, cookies and API keys reach assistants as [hidden].",
                               isOn: $mcp.hidesCredentials)
                RowDivider()
                SettingsToggle("Allow assistants to take actions", icon: "arrow.clockwise",
                               detail: "Lets assistants resend captured requests, with changes, to the same server, and route this Mac's traffic through Weaver. Resent requests appear in the traffic list as replays.",
                               isOn: $mcp.allowsSending)
                RowDivider()
                SettingsRow("Port", icon: "number") {
                    TextField("Port", text: $portText)
                        .font(.system(size: 12).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                        .fieldSurface()
                        .onSubmit { mcp.setPort(Int(portText) ?? mcp.endpoint.port); portText = "\(mcp.endpoint.port)" }
                }
                RowDivider()
                SettingsRow("Status", icon: "dot.radiowaves.left.and.right") {
                    Text(mcp.statusText)
                        .font(.system(size: 12)).foregroundStyle(statusColor)
                        .textSelection(.enabled)
                }
            }

            SettingsGroup("Connect an Assistant") {
                VStack(alignment: .leading, spacing: 10) {
                    TabStrip(options: MCPClientSetup.allCases, selection: $client) { $0.rawValue }
                    Text(client.instructions(helperPath: mcp.helperPath))
                        .font(.system(size: 12)).foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if client.canStartWeaver(helperPath: mcp.helperPath) {
                        Toggle("Start Weaver in the background when it's closed", isOn: $startsWeaver)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12)).foregroundStyle(.inkMuted)
                    }
                    if let snippet = client.snippet(endpoint: mcp.endpoint, helperPath: mcp.helperPath,
                                                    headless: startsWeaver) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(verbatim: snippet)
                                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            CopyButton(text: { snippet }, help: "Copy")
                        }
                        .padding(10)
                        .background(.raised, in: .rect(cornerRadius: 8))
                    }
                }
                .padding(14)
            }

            HStack(spacing: 8) {
                Button("New Token…") { confirmingRegenerate = true }.buttonStyle(.pill)
            }

            Text("The server listens on 127.0.0.1 only and turns away browser pages. Assistants can read captured requests, including bodies. They can't change rules or settings, and take no actions unless you allow it above. Weaver started in the background has no window, leaves this Mac's proxy settings alone, and quits when the assistant does.")
                .font(.system(size: 12)).foregroundStyle(.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { portText = "\(mcp.endpoint.port)" }
        .confirmationDialog("Make a new token?", isPresented: $confirmingRegenerate) {
            Button("New Token", role: .destructive, action: mcp.regenerateToken)
        } message: {
            Text("Assistants set up with the URL and token stop connecting until you copy the new setup. Ones that launch weaver-mcp pick it up by themselves.")
        }
    }

    private var statusColor: Color {
        switch mcp.state {
        case .off: .inkMuted
        case .running: .success
        case .failed: .warning
        }
    }
}
