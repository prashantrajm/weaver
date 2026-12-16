#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Edit a captured request and send it again, or write a new one. Presented as a sheet: method
/// and URL up top, then query parameters, headers (each can be switched off
/// without deleting it) and the body. A summary of what changed sits above,
/// with Reset. Send hands the request to the store, which adds it to the
/// list as a new, replayed flow; `onSend` gets that flow.
struct RequestEditorScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var editor: RequestEditorViewModel
    let onSend: (Flow) -> Void

    @State private var confirmDiscard = false
    @FocusState private var focus: Field?

    enum Field: Hashable {
        case url
        case headerName(RequestDraft.Header.ID)
        case queryName(Int)
        case body
    }

    init(flow: Flow, onSend: @escaping (Flow) -> Void = { _ in }) {
        _editor = StateObject(wrappedValue: RequestEditorViewModel(flow: flow))
        self.onSend = onSend
    }

    init(composing onSend: @escaping (Flow) -> Void) {
        _editor = StateObject(wrappedValue: .compose())
        self.onSend = onSend
    }

    var body: some View {
        SheetFrame(title: editor.title,
                   confirm: .init(title: "Send", systemImage: "arrow.up", isEnabled: editor.canSend, perform: send),
                   close: { if editor.isModified { confirmDiscard = true } else { dismiss() } }) {
            Form {
                Group {
                    requestLine
                    if editor.isModified, !editor.isNew { changesSection }
                    if editor.draft.bodyIsIncomplete { incompleteBodySection }
                    if editor.canEditQuery { querySection }
                    headersSection
                    bodySection
                }
                .listRowBackground(Color.raised.opacity(0.7))
                .listRowSeparatorTint(.hairline)
            }
            .weaverForm()
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if focus != nil {
                    Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { focus = nil }
                        .labelStyle(.iconOnly)
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(.ink)
                        .frame(width: 52, height: 44)
                        .floatingSurface(.capsule, fill: .raised)
                        .buttonStyle(.press)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }
            }
        }
        .interactiveDismissDisabled(editor.isModified)
        .onAppear { if editor.isNew { focus = .url } }
        .confirmationDialog(editor.isNew ? "Discard this request?" : "Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(editor.isNew ? "Discard Request" : "Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func send() {
        guard let request = editor.validatedRequest() else { return }
        let flow = store.replay(request)
        onSend(flow)
        dismiss()
    }

    // MARK: - Request line

    private var requestLine: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Menu {
                    Picker("Method", selection: $editor.draft.method) {
                        ForEach(editor.methodOptions, id: \.self) { Text($0).tag($0) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(editor.draft.method)
                            .font(.subheadline.weight(.bold).monospaced())
                            .foregroundStyle(FlowPresentation.methodColor(editor.draft.method))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.inkMuted)
                    }
                }
                .accessibilityLabel("Method, \(editor.draft.method)")

                TextField("https://example.com/path", text: $editor.draft.url, axis: .vertical)
                    .font(.footnote.monospaced())
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .url)
                    .lineLimit(1...6)
            }
        } footer: {
            if let error = editor.visibleError {
                Label(error.localizedDescription, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.danger)
            }
        }
    }

    // MARK: - Changes

    private var changesSection: some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "pencil.circle.fill")
                    .foregroundStyle(.brand)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Edited").font(.subheadline.weight(.semibold))
                    Text(editor.changeSummary.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                }
                Spacer()
                Button("Reset") {
                    withAnimation(.snappy) { editor.reset() }
                }
                .buttonStyle(.pill)
            }
        }
    }

    private var incompleteBodySection: some View {
        Section {
            Label {
                Text("Only the start of this body was captured, so the request would send less than the app did.")
                    .font(.footnote)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warning)
            }
        }
    }

    // MARK: - Query

    private var querySection: some View {
        Section {
            ForEach(editor.queryRows) { row in
                HStack(spacing: 8) {
                    TextField("name", text: Binding(
                        get: { row.name }, set: { editor.setQueryName($0, at: row.id) }))
                        .font(.subheadline.weight(.medium))
                        .focused($focus, equals: .queryName(row.id))
                    Text("=").foregroundStyle(.inkFaint)
                    TextField("value", text: Binding(
                        get: { row.value }, set: { editor.setQueryValue($0, at: row.id) }))
                        .font(.footnote.monospaced())
                        .foregroundStyle(.inkMuted)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            }
            .onDelete { editor.removeQueryItems(at: $0) }

            Button("Add Parameter", systemImage: "plus") {
                editor.addQueryItem()
                focus = .queryName(editor.queryRows.count - 1)
            }
        } header: {
            SectionTitle("Query", count: editor.queryRows.count)
        }
    }

    // MARK: - Headers

    private var headersSection: some View {
        Section {
            ForEach($editor.draft.headers) { $header in
                HeaderEditorRow(header: $header, focus: $focus)
            }
            .onDelete { editor.removeHeaders(at: $0) }
            .onMove { editor.moveHeaders(from: $0, to: $1) }

            Menu {
                Button("Empty Header", systemImage: "plus") { addHeader("") }
                Section("Common") {
                    ForEach(RequestEditorViewModel.commonHeaderNames, id: \.self) { name in
                        Button(name) { addHeader(name) }
                    }
                }
            } label: {
                Label("Add Header", systemImage: "plus")
            } primaryAction: {
                addHeader("")
            }
        } header: {
            SectionTitle("Headers", count: editor.draft.headers.count,
                         detail: editor.enabledHeaderCount < editor.draft.headers.count
                            ? "\(editor.enabledHeaderCount) on" : nil)
        } footer: {
            Text("Host and Content-Length are set from the URL and body when sent. Tap a header's circle to leave it out without deleting it.")
        }
    }

    private func addHeader(_ name: String) {
        let id = editor.addHeader(name: name)
        focus = .headerName(id)
    }

    // MARK: - Body

    private var bodySection: some View {
        Section {
            if editor.isBinaryBody {
                Label(editor.bodySummary, systemImage: "doc.zipper")
                    .font(.footnote)
                Button("Remove Body", systemImage: "trash", role: .destructive) {
                    withAnimation(.snappy) { editor.clearBody() }
                }
            } else {
                TextEditor(text: $editor.bodyText)
                    .scrollContentBackground(.hidden)
                    .font(.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 160)
                    .focused($focus, equals: .body)
                    .overlay(alignment: .topLeading) {
                        if editor.bodyText.isEmpty {
                            Text("No body")
                                .font(.footnote.monospaced())
                                .foregroundStyle(.inkFaint)
                                .padding(.top, 8).padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                bodyTools
            }
        } header: {
            HStack {
                SectionTitle("Body")
                Spacer()
                if editor.hasBody, !editor.isBinaryBody {
                    Text(editor.bodySummary)
                        .font(.caption.monospacedDigit())
                        .textCase(nil)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = editor.jsonProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.warning)
                }
                if let warning = editor.bodyIgnoredWarning {
                    Label(warning, systemImage: "info.circle")
                }
            }
        }
    }

    private var bodyTools: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(RequestEditorViewModel.contentTypePresets, id: \.value) { preset in
                    Button {
                        editor.setContentType(preset.value)
                    } label: {
                        if editor.draft.headerValue("Content-Type") == preset.value {
                            Label(preset.label, systemImage: "checkmark")
                        } else {
                            Text(preset.label)
                        }
                    }
                }
            } label: {
                Label(contentTypeLabel, systemImage: "doc.text")
                    .lineLimit(1)
            }
            Spacer()
            if editor.isJSONBody {
                Button("Format") { editor.formatJSON() }
                    .disabled(editor.jsonProblem != nil || editor.bodyText.isEmpty)
                Button("Minify") { editor.minifyJSON() }
                    .disabled(editor.jsonProblem != nil || editor.bodyText.isEmpty)
            }
        }
        .buttonStyle(.pill)
    }

    private var contentTypeLabel: String {
        guard let value = editor.draft.headerValue("Content-Type") else { return "Content Type" }
        return value.split(separator: ";").first.map(String.init) ?? value
    }
}

/// One header: a circle that switches it on or off, the name over the value.
private struct HeaderEditorRow: View {
    @Binding var header: RequestDraft.Header
    var focus: FocusState<RequestEditorScreen.Field?>.Binding

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { header.isEnabled.toggle() }
            } label: {
                Image(systemName: header.isEnabled ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(header.isEnabled ? Color.brand : .inkFaint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(header.isEnabled ? "Sent" : "Not sent")
            .accessibilityHint("Toggles whether this header is sent")

            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $header.name)
                    .font(.subheadline.weight(.medium))
                    .focused(focus, equals: .headerName(header.id))
                TextField("Value", text: $header.value, axis: .vertical)
                    .font(.caption.monospaced())
                    .foregroundStyle(.inkMuted)
                    .lineLimit(1...5)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .opacity(header.isEnabled ? 1 : 0.45)
            .strikethrough(!header.isEnabled)
        }
        .sensoryFeedback(.selection, trigger: header.isEnabled)
    }
}

/// A form section title with an optional count and detail.
private struct SectionTitle: View {
    let title: String
    var count: Int?
    var detail: String?

    init(_ title: String, count: Int? = nil, detail: String? = nil) {
        self.title = title
        self.count = count
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let count, count > 0 {
                Text("\(count)").monospacedDigit().foregroundStyle(.inkMuted)
            }
            if let detail {
                Text("· \(detail)").foregroundStyle(.inkMuted)
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.inkMuted)
    }
}
#endif
