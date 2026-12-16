import SwiftUI
import WeaverCore
import InspectorKit

/// Sheet for writing a new request, or editing a captured one, and sending it.
struct RequestEditorView: View {
    @EnvironmentObject var controller: CaptureController
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: RequestEditorViewModel

    enum Tab: String, CaseIterable { case query = "Query", headers = "Headers", body = "Body" }
    @State private var tab: Tab = .headers
    @State private var confirmsDiscard = false
    @FocusState private var isURLFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editor.title).font(.headline)
            requestLine
            if editor.draft.bodyIsIncomplete {
                note("Only the start of this body was captured, so the request would send less than the app did.",
                     icon: "exclamationmark.triangle.fill", color: .warning)
            }
            TabStrip(options: Tab.allCases, selection: $tab) { title($0) }
            Group {
                switch tab {
                case .query: queryRows
                case .headers: headerRows
                case .body: bodyEditor
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(16)
        .frame(minWidth: 620, idealWidth: 720, minHeight: 440, idealHeight: 520)
        .sheetSurface()
        .interactiveDismissDisabled(editor.isModified)
        .onAppear { isURLFocused = editor.isNew }
        .confirmationDialog(editor.isNew ? "Discard this request?" : "Discard your changes?",
                            isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private var requestLine: some View {
        HStack(spacing: 8) {
            Picker("Method", selection: $editor.draft.method) {
                ForEach(editor.methodOptions, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .menuSurface()
            TextField("https://example.com/path", text: $editor.draft.url)
                .fieldSurface()
                .font(.system(size: 12, design: .monospaced))
                .focused($isURLFocused)
        }
    }

    private func title(_ tab: Tab) -> String {
        switch tab {
        case .query: return count("Query", editor.queryRows.count)
        case .headers: return count("Headers", editor.enabledHeaderCount)
        case .body: return editor.hasBody ? "Body •" : "Body"
        }
    }

    private func count(_ title: String, _ count: Int) -> String { count == 0 ? title : "\(title) (\(count))" }

    private var queryRows: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(editor.queryRows) { row in
                    HStack(spacing: 8) {
                        field("Name", Binding(get: { row.name }, set: { editor.setQueryName($0, at: row.id) }))
                            .frame(width: 200)
                        field("Value", Binding(get: { row.value }, set: { editor.setQueryValue($0, at: row.id) }))
                        removeButton { editor.removeQueryItems(at: [row.id]) }
                    }
                }
                Button("Add Parameter", systemImage: "plus") { editor.addQueryItem() }
                    .buttonStyle(.pill)
                    .disabled(!editor.canEditQuery)
            }
            .padding(1)
        }
    }

    private var headerRows: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach($editor.draft.headers) { $header in
                    HStack(spacing: 8) {
                        Toggle("Send this header", isOn: $header.isEnabled).labelsHidden()
                        Group {
                            field("Name", $header.name).frame(width: 180)
                            field("Value", $header.value)
                        }
                        .opacity(header.isEnabled ? 1 : 0.5)
                        removeButton { editor.removeHeader(header.id) }
                    }
                }
                Menu("Add Header") {
                    ForEach(RequestEditorViewModel.commonHeaderNames, id: \.self) { name in
                        Button(name) { editor.addHeader(name: name) }
                    }
                } primaryAction: {
                    editor.addHeader()
                }
                .menuSurface()
                Text("Host and Content-Length are set from the URL and body when sent.")
                    .font(.caption).foregroundStyle(.inkMuted)
            }
            .padding(1)
        }
    }

    @ViewBuilder
    private var bodyEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editor.isBinaryBody {
                Label(editor.bodySummary, systemImage: "doc.zipper")
                Button("Remove Body", role: .destructive) { editor.clearBody() }.buttonStyle(.pill)
            } else {
                TextEditor(text: $editor.bodyText)
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                    .editorSurface()
                HStack(spacing: 8) {
                    Menu(editor.draft.headerValue("Content-Type") ?? "Content Type") {
                        ForEach(RequestEditorViewModel.contentTypePresets, id: \.value) { preset in
                            Button(preset.label) { editor.setContentType(preset.value) }
                        }
                    }
                    .menuSurface()
                    if editor.isJSONBody {
                        Group {
                            Button("Format") { editor.formatJSON() }
                            Button("Minify") { editor.minifyJSON() }
                        }
                        .buttonStyle(.pill)
                        .disabled(editor.jsonProblem != nil || editor.bodyText.isEmpty)
                    }
                    Spacer()
                    Text(editor.bodySummary).font(.caption.monospacedDigit()).foregroundStyle(.inkMuted)
                }
                .controlSize(.small)
                if let problem = editor.jsonProblem {
                    note(problem, icon: "exclamationmark.triangle", color: .warning)
                }
                if let warning = editor.bodyIgnoredWarning {
                    note(warning, icon: "info.circle", color: .inkMuted)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let error = editor.visibleError {
                note(error.localizedDescription, icon: "exclamationmark.circle", color: .danger)
            } else if editor.isModified, !editor.isNew {
                Text("Edited: \(editor.changeSummary.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.inkMuted).lineLimit(1)
                Button("Reset") { editor.reset() }.buttonStyle(.pill)
            }
            Spacer()
            Button("Cancel", role: .cancel) {
                if editor.isModified { confirmsDiscard = true } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.pill)
            Button("Send", action: send)
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.pill(.primary))
                .disabled(!editor.canSend)
        }
    }

    private func send() {
        guard let request = editor.validatedRequest() else { return }
        controller.send(request)
        dismiss()
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .fieldSurface()
            .font(.system(size: 11, design: .monospaced))
            .autocorrectionDisabled()
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button("Remove", systemImage: "xmark", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.inkMuted)
    }

    private func note(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon).font(.caption).foregroundStyle(color).lineLimit(2)
    }
}
