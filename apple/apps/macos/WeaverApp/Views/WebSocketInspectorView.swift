import SwiftUI
import WeaverCore
import InspectorKit

/// A WebSocket connection's messages as they arrive: a table (time since
/// open, direction, type, size, payload preview) filtered by direction and
/// text, over a detail pane that renders the selected payload — JSON
/// pretty-printed or as a tree, text as is, binary as a hex dump, and
/// GraphQL-over-WebSocket operations decoded.
struct WebSocketInspectorView: View {
    /// Redraws this view when `flow` changes in place, which SwiftUI can't see.
    @EnvironmentObject private var controller: CaptureController
    let flow: Flow

    @State private var direction: WebSocketDirectionFilter = .all
    @State private var query = ""
    @State private var selection: WebSocketMessage.ID?

    var body: some View {
        let messages = WebSocketPresentation.filter(flow.webSocketMessages, direction: direction, query: query)
        VSplitView {
            VStack(spacing: 0) {
                toolbar
                Divider()
                if flow.webSocketMessages.isEmpty {
                    EmptyPane(text: flow.completedAt == nil ? "Waiting for messages…" : "No messages")
                } else if messages.isEmpty {
                    EmptyPane(text: "No messages match")
                } else {
                    MessageTable(messages: messages, start: flow.startedAt, selection: $selection)
                }
            }
            .frame(minHeight: 140)

            Group {
                if let id = selection, let message = flow.webSocketMessages.first(where: { $0.id == id }) {
                    WebSocketMessageDetail(message: message, start: flow.startedAt)
                } else {
                    EmptyPane(text: "Select a message to see its payload")
                }
            }
            .frame(minHeight: 140)
        }
        .frame(minWidth: 320)
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Messages").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(WebSocketPresentation.summary(flow))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                if flow.completedAt == nil {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                }
            }
            HStack(spacing: 8) {
                Picker("", selection: $direction) {
                    ForEach(WebSocketDirectionFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
                TextField("Filter payloads", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

private struct MessageTable: View {
    let messages: [WebSocketMessage]
    let start: Date
    @Binding var selection: WebSocketMessage.ID?

    var body: some View {
        Table(messages, selection: $selection) {
            TableColumn("Time") { message in
                Text(WebSocketPresentation.offset(message, from: start))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .help(WebSocketPresentation.time(message.timestamp))
            }
            .width(min: 70, ideal: 80)

            TableColumn("") { message in
                Image(systemName: WebSocketPresentation.symbol(message.direction))
                    .foregroundStyle(WebSocketPresentation.color(message.direction))
                    .help(message.direction == .sent ? "Sent by the client" : "Received from the server")
            }
            .width(18)

            TableColumn("Type") { message in
                Text(message.kind.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 44, ideal: 50)

            TableColumn("Size") { message in
                Text(FlowPresentation.byteString(message.size))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 60)

            TableColumn("Payload") { message in
                HStack(spacing: 6) {
                    if let label = WebSocketPresentation.graphQLLabel(message) {
                        Text(label)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.purple)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    Text(WebSocketPresentation.preview(message))
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                }
            }
        }
        .tableStyle(.inset)
    }
}

/// The selected message: metadata, then its payload in Body / Tree / Raw
/// (and GraphQL, for a GraphQL-over-WebSocket `subscribe`).
private struct WebSocketMessageDetail: View {
    let message: WebSocketMessage
    let start: Date

    enum Tab: String, CaseIterable { case body = "Body", tree = "Tree", graphql = "GraphQL", raw = "Raw" }
    @State private var tab: Tab = .body

    private var contentType: String? { WebSocketPresentation.contentType(message) }
    private var graphQLOperation: GraphQLOperation? {
        GraphQL.webSocketMessage(message.displayPayload)?.operation
    }

    private var tabs: [Tab] {
        var tabs: [Tab] = [.body]
        if contentType == "application/json" { tabs.append(.tree) }
        if graphQLOperation != nil { tabs.append(.graphql) }
        tabs.append(.raw)
        return tabs
    }

    private var activeTab: Tab { tabs.contains(tab) ? tab : .body }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: WebSocketPresentation.symbol(message.direction))
                    .foregroundStyle(WebSocketPresentation.color(message.direction))
                Text(message.direction == .sent ? "Sent" : "Received")
                    .font(.system(size: 11, weight: .semibold))
                Text("\(message.kind.rawValue) · \(FlowPresentation.byteString(message.size)) · \(WebSocketPresentation.time(message.timestamp)) (\(WebSocketPresentation.offset(message, from: start)))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if message.isTruncated {
                    Text("first \(FlowPresentation.byteString(message.payload.count)) kept")
                        .font(.system(size: 10)).foregroundStyle(.orange)
                }
                CopyButton(text: copyText, help: "Copy payload")
                Spacer()
                Picker("", selection: $tab) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            switch activeTab {
            case .body:
                BodyView(data: message.displayPayload, contentType: contentType, raw: false)
            case .tree:
                JSONTreeView(data: message.displayPayload)
            case .graphql:
                GraphQLOperationsView(operations: graphQLOperation.map { [$0] } ?? [])
            case .raw:
                BodyView(data: message.displayPayload, contentType: contentType, raw: true)
            }
        }
    }

    private func copyText() -> String {
        BodyRenderer.text(message.displayPayload, contentType: contentType, raw: activeTab == .raw)
    }
}
