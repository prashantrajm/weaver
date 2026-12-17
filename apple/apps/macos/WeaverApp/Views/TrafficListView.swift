import SwiftUI
import WeaverCore
import InspectorKit

/// Type-filter quick tabs above the traffic list (All · HTTP · HTTPS · JSON …).
struct TypeFilterTabs: View {
    @Binding var selection: FlowKind?

    private let kinds: [FlowKind] = [.http, .https, .websocket, .graphql, .grpc, .eventStream, .json, .form, .xml, .js, .css, .document, .media]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                TabButton(title: "All", isSelected: selection == nil) { selection = nil }
                ForEach(kinds, id: \.self) { kind in
                    TabButton(title: kind.rawValue, isSelected: selection == kind) {
                        selection = (selection == kind) ? nil : kind
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }
}

/// The main traffic table (M1.3). Columns: outcome · method · URL · client ·
/// status · duration · size · protocol. Row formatting lives in
/// `FlowPresentation` so this view stays declarative.
struct TrafficListView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var marks: FlowMarks
    let flows: [Flow]
    @Binding var selection: Flow.ID?
    @State private var editingNote: Flow?

    var body: some View {
        Table(flows, selection: $selection) {
            TableColumn("") { flow in
                let outcome = FlowPresentation.outcome(flow)
                HStack(spacing: 4) {
                    Image(systemName: outcome.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(outcome.color)
                        .accessibilityLabel(outcome.label)
                    if marks[flow.id].isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9)).foregroundStyle(.warning)
                            .accessibilityLabel("Pinned")
                    }
                }
            }
            .width(32)

            TableColumn("Method") { flow in
                Text(flow.method)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FlowPresentation.methodColor(flow.method))
            }
            .width(min: 50, ideal: 60)

            TableColumn("URL") { flow in
                let mark = marks[flow.id]
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !flow.isTLS {
                            Image(systemName: "lock.open").font(.system(size: 10)).foregroundStyle(.inkFaint)
                                .help("Sent without encryption")
                        }
                        endpoint(flow)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !mark.note.isEmpty {
                        Label(mark.note, systemImage: "note.text")
                            .font(.system(size: 11)).foregroundStyle(.inkFaint)
                            .lineLimit(1)
                            .help(mark.note)
                    }
                }
                .font(.system(size: 12.5))
                .padding(.vertical, 3)
                .frame(minHeight: 22)
                .help(flow.url.absoluteString)
                .padding(.horizontal, mark.highlight == nil ? 0 : 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(mark.highlight?.color.opacity(0.25) ?? .clear, in: .rect(cornerRadius: 4))
            }
            .width(min: 200, ideal: 340)

            TableColumn("Client") { flow in
                Text(FlowPresentation.clientName(flow)).font(.system(size: 11)).foregroundStyle(.inkMuted).lineLimit(1)
            }
            .width(min: 80, ideal: 110)

            TableColumn("Status") { flow in
                let status = FlowPresentation.statusText(flow)
                Text(status.text)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(status.color)
                    .help(statusHelp(flow))
            }
            .width(min: 50, ideal: 60)

            TableColumn("Duration") { flow in
                Text(flow.durationMS.map { String(format: "%.0f ms", $0) } ?? "–")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.inkMuted)
            }
            .width(min: 60, ideal: 74)

            TableColumn("Size") { flow in
                Text(FlowPresentation.sizeLabel(flow))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.inkMuted)
            }
            .width(min: 60, ideal: 74)

            TableColumn("Proto") { flow in
                HStack(spacing: 3) {
                    Text(FlowPresentation.protoLabel(flow))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(flow.isWebSocket ? .violet : .inkMuted)
                    if flow.serverAdvertisedHTTP3 {
                        Text("h3")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(.warning)
                            .help("Server offered HTTP/3; kept on TCP so it stayed capturable")
                    }
                }
            }
            .width(60)
        }
        .tableStyle(.inset)
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .font(.system(size: 12))
        .contextMenu(forSelectionType: Flow.ID.self) { ids in
            if let id = ids.first, let flow = flows.first(where: { $0.id == id }) {
                FlowMarkMenuItems(flowID: id) { editingNote = flow }
                Divider()
                Button("Save Request…") { controller.savedForm = SavedRequestForm(saving: flow) }
                    .disabled(!SavedRequests.canSave(flow))
                if flow.canResend {
                    Button("Resend") { controller.resend(flow) }
                    Button("Edit and Resend…") { controller.edit(flow) }
                    Divider()
                }
                if flow.canMapLocal {
                    Button("Map Local…") { controller.mapLocal(flow) }
                }
                if flow.canBreak {
                    Menu("Breakpoint") { BreakpointMenuItems(flow: flow) }
                }
                if flow.canMapLocal || flow.canBreak {
                    Divider()
                }
                if !flow.bypassed {
                    Menu("Copy as") {
                        CopyAsMenuItems(flow: flow)
                    }
                    Divider()
                }
                Button("Bypass \(flow.host)") { controller.addBypass(flow.host) }
                if let wildcard = FlowPresentation.parentWildcard(of: flow.host) {
                    Button("Bypass \(wildcard)") { controller.addBypass(wildcard) }
                }
                Button("Block \(flow.host)") { controller.add(flow.host, to: .block) }
                Button("Capture Only \(flow.host)") { controller.add(flow.host, to: .allow) }
            }
        }
        .sheet(item: $editingNote) { NoteEditorView(flow: $0) }
    }

    /// Host then the whole path, wrapped rather than cut, with the query quietened.
    private func endpoint(_ flow: Flow) -> Text {
        let host = Text(verbatim: flow.host).foregroundStyle(.inkMuted)
        if let graphQL = flow.graphQL {
            let title = Text(graphQL.title).fontWeight(.medium)
                .foregroundStyle(GraphQLPresentation.kindColor(graphQL.operations.first?.kind))
            return Text("\(host) \(title)")
        }
        let parts = FlowPresentation.pathAndQuery(flow.path)
        let path = Text(verbatim: parts.path).foregroundStyle(.ink)
        guard let query = parts.query else { return Text("\(host)\(path)") }
        return Text("\(host)\(path)\(Text(verbatim: query).foregroundStyle(.inkMuted))")
    }

    private func statusHelp(_ flow: Flow) -> String {
        if flow.bypassed { return "Tunnelled without decryption (host on bypass list)" }
        if flow.blocked { return "Refused (host on block list)" }
        if flow.tlsInterceptionFailed { return "Client rejected our certificate — likely pinning or CA not trusted on the device" }
        if let status = GRPCPresentation.failure(flow) { return status.message ?? "gRPC status \(status.code)" }
        if let file = flow.mapLocalFile, flow.error == nil { return "Answered by Map Local with \(file)" }
        return flow.error ?? ""
    }
}
