#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Per-request detail, laid out flat to give the content the space: a compact
/// overview (method, status, URL, duration, size) that scrolls away, then a
/// Request / Response tab bar that stays pinned under the navigation bar.
/// Each side is a set of plain sections — Query, Authorization (decoded),
/// Headers (with a raw view) and a Body preview that opens the full-screen
/// `BodyViewerScreen`. The toolbar steps to the previous / next request on the
/// same host without going back.
/// When interception failed or the host was bypassed we explain *why* in plain
/// English instead of showing an empty body.
struct FlowDetailScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var marks: FlowMarks

    @State private var currentID: Flow.ID
    @State private var side: Side = .response
    /// The flow whose request is open in the editor sheet.
    @State private var editing: Flow?
    @State private var editingNote: Flow?
    @State private var saving: SavedRequestForm?
    /// Shown instead of a captured flow.
    private let saved: Flow?

    enum Side: String, CaseIterable { case request = "Request", response = "Response" }

    init(flowID: Flow.ID) {
        _currentID = State(initialValue: flowID)
        saved = nil
    }

    init(saved flow: Flow) {
        _currentID = State(initialValue: flow.id)
        saved = flow
    }

    private var flow: Flow? { isSaved ? saved : store.flows.first { $0.id == currentID } }
    /// False once the screen moved on to a resend of the saved request.
    private var isSaved: Bool { saved?.id == currentID }

    /// Requests on the same host, in list order (matching the domain screen,
    /// including its filters), for previous / next.
    private var siblings: [Flow.ID] {
        guard !isSaved, let host = flow?.host else { return [] }
        return marks.pinnedFirst(store.flows.filter { candidate in
            guard candidate.host == host else { return false }
            return inspector.passesFilters(candidate) || candidate.id == currentID
        }).map(\.id)
    }

    private var position: Int? { siblings.firstIndex(of: currentID) }

    var body: some View {
        Group {
            if let flow {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        OverviewHeader(flow: flow,
                                       original: flow.replayOf.flatMap { id in
                                           saved?.id == id ? saved : store.flows.first { $0.id == id }
                                       },
                                       showFlow: show,
                                       resend: flow.canResend ? { resend(flow) } : nil,
                                       edit: flow.canResend ? { editing = flow } : nil,
                                       stop: store.sender.isSending(flow) ? { store.sender.stop(flow) } : nil)

                        let note = marks[flow.id].note
                        if !note.isEmpty {
                            Button { editingNote = flow } label: {
                                Label(note, systemImage: "note.text")
                                    .font(.subheadline)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background((marks[flow.id].highlight?.color ?? .secondary).opacity(0.14),
                                                in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edits the note")
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                        }

                        if flow.bypassed {
                            OpaqueFlowExplainer(
                                icon: "lock.open", tint: .secondary,
                                title: "Tunnelled without decryption",
                                message: flow.error ?? "This host is on the bypass list, so its traffic passed through untouched — the app's own TLS is intact and no plaintext was captured.")
                                .padding(16)
                        } else if flow.tlsInterceptionFailed {
                            PinnedFlowExplainer(flow: flow).padding(16)
                        } else if flow.isWebSocket {
                            WebSocketSections(flow: flow)
                        } else {
                            Section {
                                MessageSections(flow: flow, isResponse: side == .response)
                                    .id("\(flow.id)-\(side.rawValue)")
                                    .padding(.bottom, 24)
                            } header: {
                                SideTabBar(selection: $side)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Request gone", systemImage: "questionmark",
                                       description: Text("This request was cleared."))
            }
        }
        .navigationTitle(flow.map(Self.title) ?? "Request")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !isSaved {
                    Button("Previous Request", systemImage: "chevron.up") { step(-1) }
                        .disabled((position ?? 0) == 0)
                    Button("Next Request", systemImage: "chevron.down") { step(1) }
                        .disabled(position.map { $0 >= siblings.count - 1 } ?? true)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let flow {
                    Menu {
                        Button("Copy URL", systemImage: "link") {
                            UIPasteboard.general.string = flow.url.absoluteString
                        }
                        ShareLink(item: flow.url.absoluteString) {
                            Label("Share URL", systemImage: "square.and.arrow.up")
                        }
                        if !isSaved {
                            Button("Save Request…", systemImage: "bookmark") { saving = SavedRequestForm(saving: flow) }
                                .disabled(!SavedRequests.canSave(flow))
                            Section {
                                FlowMarkMenuItems(flowID: flow.id) { editingNote = flow }
                            }
                        }
                        if flow.canResend {
                            Section {
                                ReplayMenuItems(resend: { resend(flow) }, edit: { editing = flow })
                            }
                        }
                        if !flow.bypassed {
                            Section {
                                CopyAsMenuItems(flow: flow)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: currentID)
        .sheet(item: $editing) { flow in
            RequestEditorScreen(flow: flow) { sent in show(sent.id) }
        }
        .sheet(item: $saving) { SavedRequestSheet(form: $0) }
        .sheet(item: $editingNote) { NoteEditorSheet(flow: $0) }
    }

    private func resend(_ flow: Flow) {
        if let sent = store.resend(flow) { show(sent.id) }
    }

    /// Switch the screen to another flow (a replay just sent, or the
    /// original of a replay), on its response.
    private func show(_ id: Flow.ID) {
        side = .response
        currentID = id
    }

    private func step(_ delta: Int) {
        guard let position else { return }
        let target = position + delta
        guard siblings.indices.contains(target) else { return }
        currentID = siblings[target]
    }

    /// "GET /status": method plus the last path segment, as a compact title.
    private static func title(_ flow: Flow) -> String {
        let last = flow.url.lastPathComponent
        return "\(flow.method) /\(last == "/" ? "" : last)"
    }
}

/// Compact, flat overview at the top of the detail: method, status and send
/// time; the URL; then duration, size, protocol and client on one line. It
/// scrolls away so the headers and body get the screen.
private struct OverviewHeader: View {
    let flow: Flow
    /// The captured flow this one replays, while it's still in the list.
    let original: Flow?
    let showFlow: (Flow.ID) -> Void
    /// Nil when the flow can't be replayed (bypassed, pinned, WebSocket).
    let resend: (() -> Void)?
    let edit: (() -> Void)?
    /// Set while Weaver is sending this request.
    let stop: (() -> Void)?
    @State private var urlExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(flow.method)
                    .font(.subheadline.weight(.bold).monospaced())
                    .foregroundStyle(FlowPresentation.methodColor(flow.method))
                if let code = flow.statusCode {
                    Text("\(code)")
                        .font(.caption.weight(.bold).monospaced())
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .foregroundStyle(FlowPresentation.statusCodeColor(code))
                        .background(FlowPresentation.statusCodeColor(code).opacity(0.14), in: .capsule)
                } else if flow.error != nil {
                    Text("ERR").font(.caption.weight(.bold).monospaced()).foregroundStyle(.red)
                }
                Spacer()
                Text(FlowPresentation.timestamp(flow.startedAt))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let graphQL = flow.graphQL {
                HStack(spacing: 8) {
                    GraphQLKindBadge(kind: graphQL.operations.first?.kind)
                    Text(graphQL.operations.count > 1 ? graphQL.title : (graphQL.operations.first?.name ?? "(anonymous)"))
                        .font(.subheadline.weight(.semibold).monospaced())
                        .lineLimit(1)
                }
            }

            Text(flow.url.absoluteString)
                .font(.footnote.monospaced())
                .lineLimit(urlExpanded ? nil : 2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .onTapGesture { withAnimation(.snappy(duration: 0.2)) { urlExpanded.toggle() } }

            HStack(spacing: 12) {
                if let ms = flow.durationMS, let text = FlowPresentation.durationString(ms) {
                    Label(text, systemImage: "timer")
                        .foregroundStyle(FlowPresentation.durationColor(ms))
                } else if flow.completedAt == nil {
                    Label("In flight", systemImage: "timer").foregroundStyle(.yellow)
                }
                Label(FlowPresentation.sizeLabel(flow), systemImage: flow.isWebSocket ? "arrow.up.arrow.down.circle" : "arrow.down.circle")
                Label(FlowPresentation.protoLabel(flow), systemImage: flow.isTLS ? "lock.fill" : "lock.open")
                Spacer(minLength: 0)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)

            let client = FlowPresentation.clientName(flow)
            if !client.isEmpty, !flow.isReplay {
                Text(client)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            if let error = flow.error, !flow.bypassed, !flow.tlsInterceptionFailed {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            if flow.isReplay {
                ReplayBanner(original: original, showFlow: showFlow)
            }

            if let resend, let edit {
                HStack(spacing: 8) {
                    if let stop {
                        Button("Stop", systemImage: "stop.fill", role: .destructive, action: stop)
                    }
                    Button("Resend", systemImage: "arrow.clockwise", action: resend)
                    Button("Edit and Resend", systemImage: "square.and.pencil", action: edit)
                    Spacer(minLength: 0)
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.glass)
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Marks a replay sent from Weaver, with a jump back to the captured original.
private struct ReplayBanner: View {
    let original: Flow?
    let showFlow: (Flow.ID) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("Sent from Weaver", systemImage: "arrow.clockwise.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Spacer(minLength: 0)
            if let original {
                Button("View Original") { showFlow(original.id) }
                    .font(.caption)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.tint.opacity(0.1), in: .capsule)
    }
}

/// Full-width Request / Response tabs with a sliding underline. Pinned under
/// the navigation bar while the sections scroll beneath it.
private struct SideTabBar: View {
    @Binding var selection: FlowDetailScreen.Side
    @Namespace private var underline

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FlowDetailScreen.Side.allCases, id: \.self) { side in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = side }
                } label: {
                    VStack(spacing: 8) {
                        Text(side.rawValue)
                            .font(.subheadline.weight(selection == side ? .semibold : .regular))
                            .foregroundStyle(selection == side ? .primary : .secondary)
                        ZStack {
                            Capsule().fill(.clear).frame(height: 3)
                            if selection == side {
                                Capsule().fill(.tint).frame(height: 3)
                                    .matchedGeometryEffect(id: "underline", in: underline)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == side ? .isSelected : [])
            }
        }
        .padding(.top, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// The sections for one side of the exchange.
private struct MessageSections: View {
    /// Redraws this view when `flow` changes in place, which SwiftUI can't see.
    @EnvironmentObject private var store: IOSCaptureStore
    let flow: Flow
    let isResponse: Bool

    private var headers: [HTTPHeader] { isResponse ? flow.responseHeaders : flow.requestHeaders }
    private var bodyData: Data? { isResponse ? flow.displayResponseBody : flow.displayRequestBody }
    private var grpc: GRPCBody? { isResponse ? flow.grpcResponse : flow.grpcRequest }
    private var decoding: DecodedBody? { isResponse ? flow.decodedResponseBody : flow.decodedRequestBody }
    private var contentType: String? { isResponse ? flow.contentType : flow.requestContentType }
    private var authorization: AuthorizationInfo? {
        isResponse ? nil : AuthorizationDecoder.decode(headers: flow.requestHeaders)
    }
    private var cookies: [MessageCookie] { MessageCookie.cookies(in: headers) }
    private var queryItems: [(String, String)] {
        URLComponents(url: flow.url, resolvingAgainstBaseURL: false)?.queryItems?
            .map { ($0.name, $0.value ?? "") } ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isResponse, !queryItems.isEmpty {
                DetailSection("Query", count: queryItems.count) {
                    KeyValueRows(pairs: queryItems)
                }
            }
            if !isResponse, let graphQL = flow.graphQL {
                GraphQLRequestSection(request: graphQL)
            }
            if isResponse, flow.graphQL != nil {
                GraphQLErrorsSection(data: flow.displayResponseBody)
            }
            if isResponse, flow.isEventStream {
                EventStreamSection(flow: flow, key: EventStreamModel.key(for: flow))
            }
            if isResponse, let status = flow.grpcStatus {
                GRPCStatusSection(status: status)
            }
            if let authorization {
                DetailSection("Authorization") {
                    AuthorizationView(info: authorization)
                }
            }
            if !cookies.isEmpty {
                DetailSection("Cookies", count: cookies.count) {
                    KeyValueRows(pairs: cookies.map { cookie in
                        (cookie.name, [cookie.value, cookie.attributeSummary].compactMap { $0 }.joined(separator: "\n"))
                    })
                }
            }
            HeadersSection(headers: headers, raw: FlowPresentation.rawHead(flow, response: isResponse))
            if isResponse, !flow.responseTrailers.isEmpty {
                DetailSection("Trailers", count: flow.responseTrailers.count) {
                    KeyValueRows(pairs: flow.responseTrailers.map { ($0.name, $0.value) })
                }
            }
            if let fields = FormField.fields(bodyData, contentType: contentType) {
                DetailSection("Form", count: fields.count) {
                    KeyValueRows(pairs: fields.map { ($0.name, $0.value) })
                }
            }
            let size = isResponse ? flow.responseSize : flow.requestSize
            let title = isResponse ? "Response Body" : "Request Body"
            if let grpc {
                BodySection(data: grpc.json, contentType: GRPCPresentation.readableContentType,
                            decodingNote: GRPCPresentation.note(grpc, size: size),
                            title: title,
                            footnote: GRPCPresentation.schemaNote(grpc),
                            raw: bodyData.map { .init(data: $0, contentType: contentType) })
            } else {
                BodySection(data: bodyData, contentType: contentType,
                            decodingNote: decoding.map { FlowPresentation.decodingNote($0, encodedSize: size) },
                            title: title)
            }
        }
    }
}

/// A titled, collapsible section: bold title, optional count and accessory,
/// chevron; content laid out flat beneath it (no card).
struct DetailSection<Accessory: View, Content: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content
    @State private var expanded = true

    init(_ title: String, count: Int? = nil,
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.count = count
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(title).font(.title3.weight(.bold))
                        if let count {
                            Text("\(count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 0 : -90))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if expanded { accessory() }
            }
            if expanded {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }
}

/// Header name over value, one per row; long-press a row to copy.
private struct KeyValueRows: View {
    let pairs: [(String, String)]

    var body: some View {
        if pairs.isEmpty {
            Text("None").font(.caption).foregroundStyle(.tertiary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.0).font(.subheadline.weight(.medium))
                        Text(pair.1)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Copy Value", systemImage: "doc.on.doc") { UIPasteboard.general.string = pair.1 }
                        Button("Copy Name", systemImage: "textformat") { UIPasteboard.general.string = pair.0 }
                        Button("Copy Both", systemImage: "text.alignleft") {
                            UIPasteboard.general.string = "\(pair.0): \(pair.1)"
                        }
                    }
                    if index < pairs.count - 1 { Divider() }
                }
            }
        }
    }
}

/// Headers as rows, or the raw message head (request/status line + headers).
struct HeadersSection: View {
    let headers: [HTTPHeader]
    let raw: String
    @State private var showRaw = false

    var body: some View {
        DetailSection("Headers", count: headers.count) {
            HStack(spacing: 6) {
                Button(showRaw ? "View Rows" : "View Raw") {
                    withAnimation(.snappy(duration: 0.2)) { showRaw.toggle() }
                }
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = raw }
                    .labelStyle(.iconOnly)
            }
            .font(.caption)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
        } content: {
            if showRaw {
                Text(raw)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
            } else {
                KeyValueRows(pairs: headers.map { ($0.name, $0.value) })
            }
        }
    }
}

/// Decoded Authorization header: JWT header + payload (with claim dates and an
/// expiry badge), Basic credentials, or the raw scheme/credentials.
private struct AuthorizationView: View {
    let info: AuthorizationInfo
    @State private var revealPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(info.schemeName, systemImage: "key.fill")
                    .font(.subheadline.weight(.semibold))
                if case .bearerJWT(let jwt) = info, let alg = jwt.algorithm {
                    Text(alg).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                if case .bearerJWT(let jwt) = info, let exp = jwt.expiresAt {
                    let expired = jwt.isExpired()
                    Text(AuthorizationDecoder.relativeExpiry(exp))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((expired ? Color.red : Color.green).opacity(0.15), in: .capsule)
                        .foregroundStyle(expired ? .red : .green)
                }
            }

            switch info {
            case .bearerJWT(let jwt):
                claimDates(jwt)
                jsonBlock("Header", jwt.header)
                jsonBlock("Payload", jwt.payload)
                token(jwt.token)
                Text("Decoded, not verified: the signature can't be checked without the issuer's key.")
                    .font(.caption2).foregroundStyle(.tertiary)
            case .bearer(let value):
                token(value)
            case .basic(let username, let password):
                labeled("Username", username)
                HStack {
                    labeled("Password", revealPassword ? password : String(repeating: "•", count: min(password.count, 12)))
                    Spacer()
                    Button(revealPassword ? "Hide" : "Show") { revealPassword.toggle() }
                        .font(.caption).buttonStyle(.glass).buttonBorderShape(.capsule)
                }
            case .other(_, let credentials):
                token(credentials)
            }
        }
    }

    @ViewBuilder
    private func claimDates(_ jwt: AuthorizationInfo.JWT) -> some View {
        let dates: [(String, Date)] = [("Issued", jwt.issuedAt), ("Not before", jwt.notBefore), ("Expires", jwt.expiresAt)]
            .compactMap { label, date in date.map { (label, $0) } }
        if !dates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(dates, id: \.0) { label, date in
                    HStack {
                        Text(label).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(date.formatted(date: .abbreviated, time: .standard))
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    private func jsonBlock(_ title: String, _ value: JSONValue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(SyntaxTheme.attributed(
                SyntaxHighlighter.highlightedChunks(value.prettyPrinted(), language: .json,
                                                    maxLines: .max, maxCharacters: .max).joined().map { $0 }))
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    private func token(_ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Token").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value }
                    .labelStyle(.iconOnly).font(.caption)
            }
            Text(value)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .textSelection(.enabled)
        }
    }

    private func labeled(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}

/// Inline body preview (first lines, highlighted, line-numbered) with a button
/// into the full-screen viewer. Images, media, fonts, web pages and Rive
/// animations show inline; empty bodies say so.
private struct BodySection: View {
    let data: Data?
    let contentType: String?
    /// "gzip · 1.2 KB → 4.5 KB" when the body is shown decoded.
    var decodingNote: String? = nil
    let title: String
    var footnote: String? = nil
    /// The captured bytes, when `data` is a readable form of them.
    var raw: BodyViewerScreen.RawBody? = nil

    static let previewRows = 12

    @State private var document: BodyDocument?
    /// `.riv` bytes when the body is a Rive file (possibly gzip-encoded).
    @State private var riveData: Data?

    private var preview: BodyPreview? { BodyPreview.kind(data, contentType: contentType) }

    var body: some View {
        if let data, !data.isEmpty {
            DetailSection("Body") {
                Text(decodingNote ?? FlowPresentation.byteString(data.count))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if let riveData {
                        RivePreviewView(data: riveData)
                        NavigationLink {
                            RivePreviewScreen(title: title, data: riveData)
                        } label: {
                            Label("Open Player", systemImage: "play.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    } else if let preview {
                        BodyPreviewCard(kind: preview, data: data, contentType: contentType, title: title)
                    } else if let document {
                        let preview = document.preview(rows: Self.previewRows)
                        BodyLinesView(rows: preview.rows, lineCount: document.lineCount)
                            .padding(.vertical, 8)
                            .padding(.trailing, 8)
                            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
                        if preview.truncated {
                            Text("\(document.lineCount) lines")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let footnote {
                        Text(footnote).font(.caption2).foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        BodyViewerScreen(title: title, data: data, contentType: contentType, rawBody: raw)
                    } label: {
                        Label("View Body", systemImage: "arrow.up.left.and.arrow.down.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                }
            }
            .task(id: data) {
                let contentType = contentType
                let (rive, doc) = await Task.detached(priority: .userInitiated) {
                    if let rive = RiveDetector.riveData(from: data) { return (Optional(rive), BodyDocument?.none) }
                    let text = BodyRenderer.text(data, contentType: contentType, raw: false)
                    return (nil, BodyDocument(text: text,
                                              language: SyntaxLanguage.detect(contentType: contentType, text: text)))
                }.value
                riveData = rive
                document = doc
            }
        } else {
            DetailSection("Body") {
                Text("No body").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct PinnedFlowExplainer: View {
    let flow: Flow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Couldn't decrypt \(flow.host)", systemImage: "lock.trianglebadge.exclamationmark.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(flow.error ?? "The TLS handshake with the client failed.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Most likely one of:").font(.subheadline.weight(.medium))
                bullet("The app pins its certificate and rejects any CA it doesn't ship with. Expected for banking and hardened apps — it can't be bypassed here.")
                bullet("Our CA isn't fully trusted on this device yet. Open the Certificate tab and finish setup, then retry.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(.orange.opacity(0.12)), in: .rect(cornerRadius: 18))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct OpaqueFlowExplainer: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(tint)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

struct EmptyCard: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, minHeight: 60)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}
#endif
