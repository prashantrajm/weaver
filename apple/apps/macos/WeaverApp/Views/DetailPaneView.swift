import SwiftUI
import WeaverCore
import InspectorKit

/// Split Request | Response detail pane with Header/Query/Body/Raw tabs and
/// content-aware pretty-printing (M1.3).
struct DetailPaneView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var breakpoints: BreakpointStore
    let flow: Flow?
    var isSaved = false

    var body: some View {
        if let flow {
            VStack(spacing: 0) {
                summaryBar(flow)
                Hairline()
                if flow.bypassed {
                    NoticeView(icon: "lock.open", tint: .inkMuted,
                               title: "Tunnelled \(flow.host) without decryption",
                               message: flow.error ?? "This host is on the bypass list, so its traffic passed through untouched — the app's own TLS is intact and no plaintext was captured.")
                } else if flow.blocked {
                    NoticeView(icon: "nosign", tint: .danger,
                               title: "Blocked \(flow.host)",
                               message: "This host is on the block list. Weaver answered with 403, so nothing was sent.")
                } else if flow.tlsInterceptionFailed {
                    PinningExplanationView(flow: flow)
                } else if flow.isWebSocket {
                    HSplitView {
                        MessagePane(title: "Handshake",
                                    headers: flow.requestHeaders,
                                    bodyData: nil,
                                    url: flow.url,
                                    contentType: nil,
                                    isRequest: true)
                            .frame(idealWidth: 280)
                        WebSocketInspectorView(flow: flow)
                    }
                } else {
                    HSplitView {
                        let graphQL = flow.graphQL
                        MessagePane(title: "Request",
                                    headers: flow.requestHeaders,
                                    bodyData: flow.displayRequestBody,
                                    url: flow.url,
                                    contentType: flow.requestContentType,
                                    isRequest: true,
                                    decoding: flow.decodedRequestBody,
                                    encodedSize: flow.requestSize,
                                    graphQL: graphQL,
                                    grpc: flow.grpcRequest)
                        MessagePane(title: "Response",
                                    headers: flow.responseHeaders,
                                    bodyData: flow.displayResponseBody,
                                    url: flow.url,
                                    contentType: flow.contentType,
                                    decoding: flow.decodedResponseBody,
                                    encodedSize: flow.responseSize,
                                    showsGraphQLErrors: graphQL != nil,
                                    grpc: flow.grpcResponse,
                                    grpcStatus: flow.grpcStatus,
                                    trailers: flow.responseTrailers,
                                    eventStream: flow.isEventStream ? flow : nil)
                    }
                }
            }
        } else {
            EmptyPane(text: "Select a request to inspect")
        }
    }

    private func summaryBar(_ flow: Flow) -> some View {
        HStack(spacing: 8) {
            Text(flow.method)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(FlowPresentation.methodColor(flow.method))
            if let code = flow.statusCode {
                Text("\(code)").font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(FlowPresentation.statusCodeColor(code))
            }
            if let graphQL = flow.graphQL {
                GraphQLKindBadge(kind: graphQL.operations.first?.kind)
                Text(graphQL.operations.count > 1 ? graphQL.title : (graphQL.operations.first?.name ?? "(anonymous)"))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            if flow.breakpointStage != nil {
                Button("Paused", systemImage: "pause.circle.fill") {
                    breakpoints.pausedHit(forFlow: flow.id).map(controller.review)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.caution)
                .help("Held at a breakpoint. Click to edit it and let it go on.")
            } else if flow.breakpointEdited {
                Label("Edited", systemImage: "pencil.circle.fill")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.caution)
                    .help("Changed at a breakpoint before it went on")
            }
            if let file = flow.mapLocalFile {
                Label("Local", systemImage: "doc.fill")
                    .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.violet)
                    .help("Answered by Map Local with \(file); the server wasn't contacted")
            }
            Text(flow.url.absoluteString)
                .font(.system(size: 11)).foregroundStyle(.inkMuted)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
            CopyButton(text: { flow.url.absoluteString }, help: "Copy URL")
            Spacer()
            if !flow.bypassed, !flow.tlsInterceptionFailed {
                Text(FlowPresentation.exchangeSummary(flow))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(.inkMuted)
                    .fixedSize()
                    .help("Sent \(FlowPresentation.timestamp(flow.startedAt)). Sizes are as transferred.")
            }
            if let error = flow.error {
                Text(error).font(.caption).foregroundStyle(.danger).lineLimit(1)
            }
            if !isSaved {
                Button("Save", systemImage: "bookmark") { controller.savedForm = SavedRequestForm(saving: flow) }
                    .buttonStyle(.icon)
                    .disabled(!SavedRequests.canSave(flow))
                    .help("Keep this request and its response in the app")
            }
            if controller.sender.isSending(flow) {
                Button("Stop", systemImage: "stop.fill") { controller.sender.stop(flow) }
                    .buttonStyle(.pill(.stop))
            }
            if flow.canResend {
                Menu {
                    Button("Edit and Resend…") { controller.edit(flow) }
                } label: {
                    Label("Resend", systemImage: "arrow.clockwise").font(.system(size: 11))
                } primaryAction: {
                    controller.resend(flow)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Send this request again")
            }
            if flow.canBreak {
                BreakpointMenu(flow: flow)
            }
            if flow.canMapLocal {
                Button("Map Local", systemImage: "arrow.down.doc") { controller.mapLocal(flow) }
                    .buttonStyle(.icon)
                    .help("Answer this URL with a local copy of the response from now on")
            }
            if !flow.bypassed {
                CopyAsMenu(flow: flow)
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 42)
    }
}

private struct MessagePane: View {
    let title: String
    let headers: [HTTPHeader]
    let bodyData: Data?
    let url: URL
    let contentType: String?
    /// Query parameters and credentials belong to the request.
    var isRequest = false
    /// Set when `bodyData` was decoded from a `Content-Encoding`.
    var decoding: DecodedBody? = nil
    /// Bytes on the wire, before decoding.
    var encodedSize = 0
    var graphQL: GraphQLRequest? = nil
    /// Show a GraphQL response's `errors` above the tabs.
    var showsGraphQLErrors = false
    /// The decoded messages of a gRPC body, shown in Body and Tree; Raw keeps
    /// the bytes.
    var grpc: GRPCBody? = nil
    var grpcStatus: GRPCStatus? = nil
    var trailers: [HTTPHeader] = []
    var eventStream: Flow? = nil

    enum Tab: String, CaseIterable {
        case header = "Header", query = "Query", auth = "Auth", cookies = "Cookies", form = "Form", events = "Events", graphql = "GraphQL", body = "Body", tree = "Tree", raw = "Raw", preview = "Preview"
    }
    /// Nil until the user picks one.
    @State private var tab: Tab?
    @StateObject private var events = EventStreamModel()

    private var queryItems: [(String, String)] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .map { ($0.name, $0.value ?? "") } ?? []
    }

    private var authorization: AuthorizationInfo? { isRequest ? AuthorizationDecoder.decode(headers: headers) : nil }
    private var cookies: [MessageCookie] { MessageCookie.cookies(in: headers) }
    private var formFields: [FormField]? { FormField.fields(bodyData, contentType: contentType) }
    private var preview: BodyPreview? { grpc == nil ? BodyPreview.kind(bodyData, contentType: contentType) : nil }

    // Only the tabs this message has something for.
    private var tabs: [Tab] {
        var t: [Tab] = isRequest ? [.header, .query] : [.header]
        if eventStream != nil { t.append(.events) }
        if authorization != nil { t.append(.auth) }
        if !cookies.isEmpty { t.append(.cookies) }
        if FormField.isForm(contentType), !(bodyData?.isEmpty ?? true) { t.append(.form) }
        if graphQL != nil { t.append(.graphql) }
        t.append(.body)
        if BodyTree.format(readableData, contentType: readableType) != nil { t.append(.tree) }
        t.append(.raw)
        if preview != nil { t.append(.preview) }
        return t
    }

    private var readableData: Data? { grpc?.json ?? bodyData }
    private var readableType: String? { grpc == nil ? contentType : GRPCPresentation.readableContentType }

    private var activeTab: Tab {
        if let tab, tabs.contains(tab) { return tab }
        return eventStream == nil ? .header : .events
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.inkMuted)
                if activeTab != .preview {
                    CopyButton(text: copyableText, help: "Copy \(activeTab.rawValue.lowercased())")
                }
                if let grpc {
                    Text(GRPCPresentation.note(grpc, size: encodedSize))
                        .font(.system(size: 10)).foregroundStyle(.inkFaint)
                        .lineLimit(1)
                        .help(GRPCPresentation.schemaNote(grpc) ?? "")
                } else if let decoding {
                    Text(FlowPresentation.decodingNote(decoding, encodedSize: encodedSize))
                        .font(.system(size: 10)).foregroundStyle(.inkFaint)
                        .lineLimit(1)
                        .help("Shown decoded. The proxy relays the body to the app exactly as the server sent it.")
                }
                Spacer()
                ScrollView(.horizontal, showsIndicators: false) {
                    TabStrip(options: tabs, selection: Binding(get: { activeTab }, set: { tab = $0 })) { $0.rawValue }
                }
                .defaultScrollAnchor(.trailing)
                .frame(maxWidth: 520)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            Hairline()
            if let grpcStatus {
                GRPCStatusBanner(status: grpcStatus)
            }
            if showsGraphQLErrors {
                GraphQLErrorsBanner(data: bodyData)
            }
            content
        }
        .frame(minWidth: 260)
    }

    @ViewBuilder
    private var content: some View {
        switch activeTab {
        case .header:
            KeyValueList(pairs: headers.map { ($0.name, $0.value) },
                         trailers: trailers.map { ($0.name, $0.value) })
        case .query:
            KeyValueList(pairs: queryItems)
        case .auth:
            if let authorization { AuthorizationPane(info: authorization) }
        case .cookies:
            KeyValueList(pairs: cookies.map { cookie in
                (cookie.name, [cookie.value, cookie.attributeSummary].compactMap { $0 }.joined(separator: "\n"))
            })
        case .form:
            KeyValueList(pairs: (formFields ?? []).map { ($0.name, $0.value) })
        case .events:
            if let eventStream { EventStreamView(flow: eventStream, key: EventStreamModel.key(for: eventStream), model: events) }
        case .graphql:
            GraphQLOperationsView(operations: graphQL?.operations ?? [])
        case .body:
            VStack(spacing: 0) {
                if let note = grpc.flatMap(GRPCPresentation.schemaNote) {
                    Text(note)
                        .font(.system(size: 10)).foregroundStyle(.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                    Hairline()
                }
                BodyView(data: readableData, contentType: readableType, raw: false)
            }
        case .tree:
            JSONTreeView(data: readableData, contentType: readableType)
        case .raw:
            BodyView(data: bodyData, contentType: contentType, raw: true)
        case .preview:
            if let preview, let bodyData {
                BodyPreviewPane(kind: preview, data: bodyData, contentType: contentType)
            }
        }
    }

    /// Beautified text of the current tab, for the copy button.
    private func copyableText() -> String {
        switch activeTab {
        case .header:
            return (headers + trailers).map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        case .query:
            return queryItems.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        case .auth:
            return headers.first { $0.name.lowercased().hasSuffix("authorization") }?.value ?? ""
        case .cookies:
            return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
        case .form:
            return (formFields ?? []).map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        case .events:
            return events.events.map(\.data).joined(separator: "\n")
        case .graphql:
            return (graphQL?.operations ?? []).map(GraphQLPresentation.copyText).joined(separator: "\n\n")
        case .body, .tree:
            guard let d = readableData, !d.isEmpty else { return "" }
            return BodyRenderer.text(d, contentType: readableType, raw: false)
        case .raw:
            guard let d = bodyData, !d.isEmpty else { return "" }
            return BodyRenderer.text(d, contentType: contentType, raw: true)
        case .preview:
            return ""
        }
    }
}

private struct KeyValueList: View {
    let pairs: [(String, String)]
    var trailers: [(String, String)] = []

    var body: some View {
        if pairs.isEmpty, trailers.isEmpty {
            EmptyPane(text: "None")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    rows(pairs)
                    if !trailers.isEmpty {
                        Text("Trailers")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                        rows(trailers)
                    }
                }
            }
        }
    }

    private func rows(_ pairs: [(String, String)]) -> some View {
        ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
            HStack(alignment: .top, spacing: 8) {
                Text(pair.0)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.inkMuted)
                    .frame(width: 160, alignment: .leading)
                Text(pair.1)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            Hairline().padding(.leading, 14)
        }
    }
}

/// Shown when the client rejected our certificate — explains why there's no
/// decrypted content and what the user can do.
private struct PinningExplanationView: View {
    let flow: Flow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 20)).foregroundStyle(.warning)
                Text("Couldn't decrypt \(flow.host)")
                    .font(.system(size: 14, weight: .semibold))
            }

            Text(flow.error ?? "The TLS handshake with the client failed.")
                .font(.system(size: 12)).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Most likely one of:").font(.system(size: 12, weight: .medium))
                bullet("The app pins its certificate and rejects any CA it doesn't ship with. This is expected for banking and hardened apps and can't be bypassed here.")
                bullet("Our CA isn't installed and trusted on the device yet. Install the CA certificate and enable full trust, then retry.")
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").font(.system(size: 12, weight: .bold)).foregroundStyle(.inkMuted)
            Text(text).font(.system(size: 12)).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Simple centered notice for flows with no decrypted content to show.
private struct NoticeView: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(tint)
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            Text(message).font(.system(size: 12)).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct EmptyPane: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.inkFaint).font(.caption)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
