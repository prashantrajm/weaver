#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// One request in full. An overview (path, then its facts as chips) scrolls
/// away above Request / Response tabs that stay pinned. Each side is a set of
/// flat sections. The bar at the bottom steps to the previous or next request
/// on the same host and resends this one.
/// When interception failed or the host was bypassed we explain *why* in plain
/// English instead of showing an empty body.
struct FlowDetailScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var marks: FlowMarks
    @EnvironmentObject var mapLocalStore: MapLocalStore

    @State private var currentID: Flow.ID
    @State private var side: Side = .response
    /// The flow whose request is open in the editor sheet.
    @State private var editing: Flow?
    @State private var editingNote: Flow?
    @State private var mapLocalForm: MapLocalForm?
    @State private var breakpointForm: BreakpointForm?
    @State private var mapLocalError: String?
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
                                       showFlow: show)

                        let note = marks[flow.id].note
                        if !note.isEmpty {
                            let tint = marks[flow.id].highlight?.color
                            Button { editingNote = flow } label: {
                                Label(note, systemImage: "note.text")
                                    .font(.subheadline)
                                    .multilineTextAlignment(.leading)
                                    .card(tint?.opacity(0.14) ?? .surface, cornerRadius: 18)
                            }
                            .buttonStyle(.press)
                            .accessibilityHint("Edits the note")
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                        }

                        if flow.bypassed {
                            OpaqueFlowExplainer(
                                icon: "lock.open", tint: .inkMuted,
                                title: "Tunnelled without decryption",
                                message: flow.error ?? "This host is on the bypass list, so its traffic passed through untouched — the app's own TLS is intact and no plaintext was captured.")
                                .padding(16)
                        } else if flow.blocked {
                            OpaqueFlowExplainer(
                                icon: "nosign", tint: .danger,
                                title: "Blocked",
                                message: "This host is on the block list. Weaver answered with 403, so nothing was sent.")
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
                EmptyState("Request gone", message: "This request was cleared.")
            }
        }
        .screen(flow?.host ?? "Request", subtitle: position.map { "\($0 + 1) of \(siblings.count)" }) {
            if let flow { moreMenu(flow) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let flow, !isSaved || flow.canResend { actionBar(flow) }
        }
        .sensoryFeedback(.selection, trigger: currentID)
        .sheet(item: $editing) { flow in
            RequestEditorScreen(flow: flow) { sent in show(sent.id) }
        }
        .sheet(item: $saving) { SavedRequestSheet(form: $0) }
        .sheet(item: $editingNote) { NoteEditorSheet(flow: $0) }
        .sheet(item: $mapLocalForm) { MapLocalRuleSheet(form: $0) }
        .sheet(item: $breakpointForm) { BreakpointRuleSheet(form: $0) }
        .alert("Map Local", isPresented: Binding(get: { mapLocalError != nil },
                                                 set: { if !$0 { mapLocalError = nil } })) {
            Button("OK") {}
        } message: {
            Text(mapLocalError ?? "")
        }
    }

    private func mapLocal(_ flow: Flow) {
        do {
            mapLocalForm = MapLocalForm(rule: try mapLocalStore.addRule(from: flow), isNew: true)
        } catch {
            mapLocalError = "Couldn't save the response: \(error.localizedDescription)"
        }
    }

    private func moreMenu(_ flow: Flow) -> some View {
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
            if flow.canMapLocal {
                Button("Map Local…", systemImage: "arrow.down.doc") { mapLocal(flow) }
            }
            if flow.canBreak {
                BreakpointMenuItems(flow: flow) { breakpointForm = $0 }
            }
            if !flow.bypassed {
                Section { CopyAsMenuItems(flow: flow) }
            }
        } label: {
            RoundIcon(systemImage: "ellipsis")
        }
        .accessibilityLabel("More")
    }

    private func actionBar(_ flow: Flow) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                if !isSaved {
                    barButton("Previous Request", "chevron.up") { step(-1) }
                        .disabled((position ?? 0) == 0)
                    barButton("Next Request", "chevron.down") { step(1) }
                        .disabled(position.map { $0 >= siblings.count - 1 } ?? true)
                    barButton(marks[flow.id].isPinned ? "Unpin" : "Pin",
                              marks[flow.id].isPinned ? "pin.fill" : "pin") { marks.togglePin(flow.id) }
                }
                if flow.canResend {
                    barButton("Edit and Resend", "square.and.pencil") { editing = flow }
                }
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: isSaved ? 90 : 300)
            .floatingSurface(.capsule)
            if store.sender.isSending(flow) {
                roundAction("Stop", "stop.fill", color: .danger) { store.sender.stop(flow) }
            } else if flow.canResend {
                roundAction("Resend", "arrow.clockwise", color: .ink) { resend(flow) }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 4)
        .padding(.top, 18)
        .frame(maxWidth: .infinity)
        .background { BottomFade() }
    }

    private func barButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium)).foregroundStyle(.ink)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(.rect)
        }
        .buttonStyle(.press)
        .accessibilityLabel(title)
    }

    private func roundAction(_ title: String, _ icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(color)
                .frame(width: 54, height: 54)
                .floatingSurface(.circle)
        }
        .buttonStyle(.press)
        .accessibilityLabel(title)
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
}

/// The path (or GraphQL operation) as a title over the full URL, then the
/// request's facts as chips.
private struct OverviewHeader: View {
    let flow: Flow
    /// The captured flow this one replays, while it's still in the list.
    let original: Flow?
    let showFlow: (Flow.ID) -> Void
    @State private var urlExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.ink)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Text(flow.url.absoluteString)
                .font(.caption.monospaced())
                .foregroundStyle(.inkMuted)
                .lineLimit(urlExpanded ? nil : 2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .onTapGesture { withAnimation(.snappy(duration: 0.2)) { urlExpanded.toggle() } }

            facts.padding(.horizontal, -6)

            if let error = flow.error, !flow.bypassed, !flow.blocked, !flow.tlsInterceptionFailed {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.danger)
                    .textSelection(.enabled)
            }

            if let stage = flow.breakpointStage {
                Label("\(BreakpointPresentation.label(stage)). Use the bar at the top to edit it.",
                      systemImage: "pause.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.caution)
            } else if flow.breakpointEdited {
                Label("Edited at a breakpoint before it went on.", systemImage: "pencil.circle")
                    .font(.footnote)
                    .foregroundStyle(.caution)
            }

            if let file = flow.mapLocalFile, flow.error == nil {
                Label("Answered by Map Local with \((file as NSString).lastPathComponent). The server wasn't contacted.",
                      systemImage: "arrow.down.doc")
                    .font(.footnote)
                    .foregroundStyle(.violet)
            }

            if flow.isReplay {
                ReplayBanner(original: original, showFlow: showFlow)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        if let graphQL = flow.graphQL {
            return graphQL.operations.count > 1 ? graphQL.title : (graphQL.operations.first?.name ?? "(anonymous)")
        }
        return flow.url.path().isEmpty ? "/" : flow.url.path()
    }

    private var facts: some View {
        let outcome = FlowPresentation.outcome(flow)
        let status = FlowPresentation.statusText(flow)
        let client = FlowPresentation.clientName(flow)
        return WrapLayout(spacing: 6) {
            fact(flow.method, color: FlowPresentation.methodColor(flow.method), isStrong: true)
            fact(status.text == "…" ? outcome.label : status.text, icon: outcome.symbol, iconColor: outcome.color, isStrong: true)
            if let graphQL = flow.graphQL {
                GraphQLKindBadge(kind: graphQL.operations.first?.kind)
            }
            if let ms = flow.durationMS, let text = FlowPresentation.durationString(ms) {
                fact(text, icon: "timer", iconColor: FlowPresentation.durationColor(ms))
            }
            fact(FlowPresentation.sizeLabel(flow), icon: flow.isWebSocket ? "arrow.up.arrow.down" : "arrow.down")
            fact(FlowPresentation.protoLabel(flow), icon: flow.isTLS ? "lock.fill" : "lock.open")
            fact(FlowPresentation.timestamp(flow.startedAt), icon: "clock")
            if !client.isEmpty, client != "—", !flow.isReplay {
                fact(client, icon: "app.dashed")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.surface, in: .rect(cornerRadius: 22))
    }

    private func fact(_ text: String, icon: String? = nil, iconColor: Color = .inkFaint,
                      color: Color = .ink, isStrong: Bool = false) -> some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.caption2.weight(.semibold)).foregroundStyle(iconColor)
            }
            Text(text).lineLimit(1)
        }
        .font(.footnote.weight(isStrong ? .semibold : .regular).monospacedDigit())
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .background(.raised, in: .capsule)
    }
}

/// Marks a replay sent from Weaver, with a jump back to the captured original.
private struct ReplayBanner: View {
    let original: Flow?
    let showFlow: (Flow.ID) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("Sent from Weaver", systemImage: "arrow.clockwise.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.brand)
            Spacer(minLength: 0)
            if let original {
                Button("View Original") { showFlow(original.id) }.buttonStyle(.pill)
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(.brand.opacity(0.12), in: .capsule)
    }
}

/// Request / Response, pinned under the top bar while the sections scroll.
private struct SideTabBar: View {
    @Binding var selection: FlowDetailScreen.Side

    var body: some View {
        SegmentedBar(options: FlowDetailScreen.Side.allCases, selection: $selection) { $0.rawValue }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(.canvas)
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
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.ink)
                        if let count {
                            Text("\(count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.inkMuted)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.inkFaint)
                            .rotationEffect(.degrees(expanded ? 0 : -90))
                    }
                    .frame(minHeight: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Spacer()
                if expanded { accessory() }
            }
            if expanded {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Header name over value, one per row; long-press a row to copy.
private struct KeyValueRows: View {
    let pairs: [(String, String)]

    var body: some View {
        if pairs.isEmpty {
            Text("None").font(.caption).foregroundStyle(.inkFaint)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.0).font(.caption).foregroundStyle(.inkMuted)
                        Text(pair.1)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.ink)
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
                    if index < pairs.count - 1 { Hairline() }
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
            .buttonStyle(.pill)
        } content: {
            if showRaw {
                Text(raw)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.surface, in: .rect(cornerRadius: 16))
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
                    Text(alg).font(.caption2.monospaced()).foregroundStyle(.inkMuted)
                }
                Spacer()
                if case .bearerJWT(let jwt) = info, let exp = jwt.expiresAt {
                    let expired = jwt.isExpired()
                    Text(AuthorizationDecoder.relativeExpiry(exp))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((expired ? Color.danger : Color.success).opacity(0.15), in: .capsule)
                        .foregroundStyle(expired ? .danger : .success)
                }
            }

            switch info {
            case .bearerJWT(let jwt):
                claimDates(jwt)
                jsonBlock("Header", jwt.header)
                jsonBlock("Payload", jwt.payload)
                token(jwt.token)
                Text("Decoded, not verified: the signature can't be checked without the issuer's key.")
                    .font(.caption2).foregroundStyle(.inkFaint)
            case .bearer(let value):
                token(value)
            case .basic(let username, let password):
                labeled("Username", username)
                HStack {
                    labeled("Password", revealPassword ? password : String(repeating: "•", count: min(password.count, 12)))
                    Spacer()
                    Button(revealPassword ? "Hide" : "Show") { revealPassword.toggle() }
                        .buttonStyle(.pill)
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
                        Text(label).font(.caption).foregroundStyle(.inkMuted)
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
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.inkMuted)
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
                Text("Token").font(.caption.weight(.semibold)).foregroundStyle(.inkMuted)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value }
                    .labelStyle(.iconOnly).font(.caption)
            }
            Text(value)
                .font(.caption2.monospaced())
                .foregroundStyle(.inkMuted)
                .lineLimit(4)
                .textSelection(.enabled)
        }
    }

    private func labeled(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.inkMuted)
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
                    .foregroundStyle(.inkMuted)
                    .lineLimit(1)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if let riveData {
                        RivePreviewView(data: riveData)
                        NavigationLink {
                            RivePreviewScreen(title: title, data: riveData)
                        } label: {
                            Label("Open Player", systemImage: "play.rectangle")
                        }
                        .buttonStyle(.block(.plain))
                    } else if let preview {
                        BodyPreviewCard(kind: preview, data: data, contentType: contentType, title: title)
                    } else if let document {
                        let preview = document.preview(rows: Self.previewRows)
                        BodyLinesView(rows: preview.rows, lineCount: document.lineCount)
                            .padding(.vertical, 8)
                            .padding(.trailing, 8)
                            .background(.surface, in: .rect(cornerRadius: 16))
                        if preview.truncated {
                            Text("\(document.lineCount) lines")
                                .font(.caption2).foregroundStyle(.inkFaint)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let footnote {
                        Text(footnote).font(.caption2).foregroundStyle(.inkMuted)
                    }
                    NavigationLink {
                        BodyViewerScreen(title: title, data: data, contentType: contentType, rawBody: raw)
                    } label: {
                        Label("View Body", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.block)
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
                Text("No body").font(.caption).foregroundStyle(.inkFaint)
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
                .foregroundStyle(.warning)
            Text(flow.error ?? "The TLS handshake with the client failed.")
                .font(.subheadline).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Most likely one of:").font(.subheadline.weight(.medium))
                bullet("The app pins its certificate and rejects any CA it doesn't ship with. Expected for banking and hardened apps — it can't be bypassed here.")
                bullet("Our CA isn't fully trusted on this device yet. Open Certificates from the dock menu and finish setup, then retry.")
            }
        }
        .card(.warning.opacity(0.1))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").font(.subheadline.weight(.bold)).foregroundStyle(.inkMuted)
            Text(text).font(.subheadline).foregroundStyle(.inkMuted)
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
            Text(message).font(.subheadline).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

struct EmptyCard: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption).foregroundStyle(.inkFaint)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(.surface, in: .rect(cornerRadius: 16))
    }
}
#endif
