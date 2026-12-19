import SwiftUI
import WeaverCore
import InspectorKit

/// The breakpoint rules, in match order.
struct BreakpointListView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var store: BreakpointStore
    var close: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if close != nil {
                    Text("Breakpoints").font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                Button("Add Rule", systemImage: "plus") { open(.blank()) }
                    .buttonStyle(.pill)
            }
            Text("Matching requests stop before they're sent, and responses before the app gets them, so you can edit them, then let them go on or drop them. The app keeps waiting meanwhile and may give up after its own timeout.")
                .font(.caption).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            if store.rules.isEmpty {
                Text("No rules yet. Right-click a request and choose Breakpoint to stop its URL.")
                    .font(.caption).foregroundStyle(.inkFaint)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 70)
            } else {
                List {
                    ForEach(store.rules) { rule in
                        row(rule)
                    }
                    .onMove(perform: store.move)
                }
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120, maxHeight: 280)
            }

            if let close {
                HStack {
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.defaultAction).buttonStyle(.pill(.primary))
                }
            }
        }
        .popoverChrome(width: 460, isEmbedded: close == nil)
    }

    private func row(_ rule: BreakpointRule) -> some View {
        HStack(spacing: 10) {
            Toggle("Enabled", isOn: Binding(get: { rule.isEnabled },
                                            set: { store.setEnabled($0, for: rule) }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(rule.method ?? "ANY")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(FlowPresentation.methodColor(rule.method ?? ""))
                    Text(rule.url).font(.system(size: 12, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(BreakpointPresentation.stages(of: rule))
                    .font(.caption).foregroundStyle(.inkFaint)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
            Spacer()
            Button("Edit \(rule.url)", systemImage: "pencil") { open(BreakpointForm(rule: rule, isNew: false)) }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.inkMuted)
            Button("Remove \(rule.url)", systemImage: "xmark") { store.remove(rule) }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.inkFaint)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) { open(BreakpointForm(rule: rule, isNew: false)) }
    }

    /// The sheet can't open while the popover is still on screen.
    private func open(_ form: BreakpointForm) {
        close?()
        Task { @MainActor in controller.breakpointForm = form }
    }
}

struct BreakpointRuleSheet: View {
    @EnvironmentObject var store: BreakpointStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: BreakpointForm

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(form.isNew ? "New Breakpoint" : "Breakpoint").font(.headline)
            Form {
                Picker("Method", selection: $form.method) {
                    Text("Any").tag("")
                    Divider()
                    ForEach(MapLocalForm.methods, id: \.self) { Text($0).tag($0) }
                }
                TextField("URL", text: $form.url, prompt: Text("https://api.example.com/v1/*"))
                    .font(.system(size: 12, design: .monospaced))
                    .fieldSurface()
                LabeledContent("Pause") {
                    HStack(spacing: 14) {
                        Toggle("Request", isOn: $form.pausesRequest)
                        Toggle("Response", isOn: $form.pausesResponse)
                    }
                }
                Toggle("Enabled", isOn: $form.isEnabled)
            }
            Text("`*` matches anything. Leave out the scheme to match both http and https; leave out the query to match any query.")
                .font(.caption).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let rule = store.rule(withID: form.id), !form.isNew {
                    Button("Delete Rule", role: .destructive) {
                        store.remove(rule)
                        dismiss()
                    }
                    .buttonStyle(.pill)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    store.discard(form)
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.pill)
                Button("Save") {
                    store.save(form)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.pill(.primary))
                .disabled(!form.canSave)
            }
        }
        .padding(16)
        .frame(width: 500)
        .sheetSurface()
    }
}

/// A paused request or response: edit it, then let it go on or drop it.
struct PausedEditorSheet: View {
    @EnvironmentObject var store: BreakpointStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: PausedEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if editor.stage == .request {
                HStack(spacing: 8) {
                    TextField("Method", text: $editor.method)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .fieldSurface()
                        .frame(width: 90)
                    TextField("URL", text: $editor.url)
                        .font(.system(size: 12, design: .monospaced))
                        .fieldSurface()
                }
            } else {
                HStack(spacing: 8) {
                    Text("Status").font(.system(size: 12)).foregroundStyle(.inkMuted)
                    TextField("Status", text: $editor.statusText)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .fieldSurface()
                        .frame(width: 70)
                    Text(editor.hit.request.url)
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.inkFaint)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            section("Headers")
            TextEditor(text: $editor.headersText)
                .font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled()
                .editorSurface()
                .frame(minHeight: 90, maxHeight: 160)
            HStack {
                section("Body")
                Spacer()
                if !editor.isBinaryBody, !editor.bodyText.isEmpty {
                    Button("Format JSON", action: editor.prettyPrintBody).buttonStyle(.pill)
                }
            }
            if editor.isBinaryBody {
                Text("\(ByteCountFormatter.string(fromByteCount: Int64(editor.bodySize), countStyle: .file)) of binary data, passed on as it is.")
                    .font(.caption).foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(.raised, in: .rect(cornerRadius: 8))
            } else {
                TextEditor(text: $editor.bodyText)
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                    .editorSurface()
                    .frame(minHeight: 140)
            }
            footer
        }
        .padding(16)
        .frame(width: 640, height: 600)
        .sheetSurface()
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill").foregroundStyle(.caution)
            Text(BreakpointPresentation.label(editor.stage)).font(.headline)
            Spacer()
            let waiting = store.paused.count
            if waiting > 1 {
                Text("\(waiting) paused").font(.caption).foregroundStyle(.inkMuted)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Drop", role: .destructive) {
                store.drop(editor.hit)
                dismiss()
            }
            .buttonStyle(.pill)
            .help("Answer the app with an error; nothing more is sent on")
            if editor.isEdited {
                Button("Revert", action: editor.revert).buttonStyle(.pill)
            }
            Spacer()
            Button("Later") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.pill)
                .help("Keep it paused and come back from the banner")
            if store.paused.count > 1 {
                Button("Resume All") {
                    store.resume(editor.edited)
                    store.resumeAll()
                    dismiss()
                }
                .buttonStyle(.pill)
            }
            Button(editor.isEdited ? "Send Edited" : "Resume") {
                store.resume(editor.edited)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.pill(.primary))
            .disabled(!editor.canResume)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.inkMuted)
    }
}

/// Shown while requests wait at breakpoints.
struct PausedBanner: View {
    let count: Int
    let isReviewing: Bool
    let review: () -> Void
    let resumeAll: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill").foregroundStyle(.caution)
            Text(count == 1 ? "1 request is paused at a breakpoint" : "\(count) requests are paused at breakpoints")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Button("Resume All", action: resumeAll).buttonStyle(.pill)
            Button("Review", action: review).buttonStyle(.pill(.primary)).disabled(isReviewing)
        }
        .font(.system(size: 11))
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 6)
        .background(Color.caution.opacity(0.1))
    }
}

/// Add a breakpoint for a request's URL.
struct BreakpointMenuItems: View {
    @EnvironmentObject var controller: CaptureController
    let flow: Flow

    var body: some View {
        Button("Pause Requests to This URL…") { controller.addBreakpoint(for: flow, request: true, response: false) }
        Button("Pause Responses from This URL…") { controller.addBreakpoint(for: flow, request: false, response: true) }
        Button("Pause Both…") { controller.addBreakpoint(for: flow, request: true, response: true) }
    }
}

struct BreakpointMenu: View {
    let flow: Flow

    var body: some View {
        Menu {
            BreakpointMenuItems(flow: flow)
        } label: {
            Image(systemName: "pause.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Pause this URL's requests or responses from now on")
    }
}
