#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// A WebSocket connection's detail: totals, the handshake headers, and the
/// messages as they arrive — filterable by direction and text. Tap a message
/// to open its payload in the full-screen viewer (JSON tree, search, copy).
struct WebSocketSections: View {
    /// Redraws this view when `flow` changes in place, which SwiftUI can't see.
    @EnvironmentObject private var store: IOSCaptureStore
    let flow: Flow

    @State private var direction: WebSocketDirectionFilter = .all
    @State private var query = ""

    var body: some View {
        let messages = WebSocketPresentation.filter(flow.webSocketMessages, direction: direction, query: query)
        VStack(alignment: .leading, spacing: 0) {
            DetailSection("Messages", count: flow.webSocketMessages.count) {
                if flow.completedAt == nil {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(WebSocketPresentation.summary(flow))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Picker("Direction", selection: $direction) {
                        ForEach(WebSocketDirectionFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Filter payloads", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)

                    if flow.webSocketMessages.isEmpty {
                        EmptyCard(text: flow.completedAt == nil ? "Waiting for messages…" : "No messages")
                    } else if messages.isEmpty {
                        EmptyCard(text: "No messages match")
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(messages) { message in
                                NavigationLink {
                                    WebSocketMessageScreen(message: message, start: flow.startedAt)
                                } label: {
                                    WebSocketMessageRow(message: message, start: flow.startedAt)
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                }
            }
            HeadersSection(headers: flow.requestHeaders, raw: FlowPresentation.rawHead(flow, response: false))
        }
        .padding(.bottom, 24)
    }
}

private struct WebSocketMessageRow: View {
    let message: WebSocketMessage
    let start: Date

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: WebSocketPresentation.symbol(message.direction))
                .foregroundStyle(WebSocketPresentation.color(message.direction))
                .accessibilityLabel(message.direction == .sent ? "Sent" : "Received")
            VStack(alignment: .leading, spacing: 3) {
                if let label = WebSocketPresentation.graphQLLabel(message) {
                    Text(label)
                        .font(.caption.weight(.semibold).monospaced())
                        .foregroundStyle(.purple)
                        .lineLimit(1)
                }
                Text(WebSocketPresentation.preview(message))
                    .font(.caption.monospaced())
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Text(WebSocketPresentation.offset(message, from: start))
                    Text(message.kind.rawValue.uppercased())
                    Text(FlowPresentation.byteString(message.size))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// One message's payload. A GraphQL-over-WebSocket `subscribe` shows its
/// operation decoded above the payload.
private struct WebSocketMessageScreen: View {
    let message: WebSocketMessage
    let start: Date

    var body: some View {
        let contentType = WebSocketPresentation.contentType(message)
        let payload = message.displayPayload
        if let operation = GraphQL.webSocketMessage(payload)?.operation {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DetailSection("GraphQL") { GraphQLOperationCard(operation: operation) }
                    DetailSection("Payload") {
                        CodePreview(title: metadata, text: BodyRenderer.text(payload, contentType: contentType, raw: false),
                                    contentType: contentType ?? "text/plain", viewerTitle: title)
                    }
                }
                .padding(.bottom, 24)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            BodyViewerScreen(title: title, data: payload, contentType: contentType)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Text(metadata)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.bar)
                }
        }
    }

    private var title: String { message.direction == .sent ? "Sent Message" : "Received Message" }

    private var metadata: String {
        var text = "\(message.kind.rawValue) · \(FlowPresentation.byteString(message.size)) · "
            + "\(WebSocketPresentation.time(message.timestamp)) (\(WebSocketPresentation.offset(message, from: start)))"
        if message.isTruncated { text += " · first \(FlowPresentation.byteString(message.payload.count)) kept" }
        return text
    }
}
#endif
