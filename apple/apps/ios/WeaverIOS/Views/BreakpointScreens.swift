#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// The breakpoint rules, in match order.
struct BreakpointsScreen: View {
    @EnvironmentObject var store: BreakpointStore
    @State private var form: BreakpointForm?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if store.rules.isEmpty {
                    EmptyState("No rules yet",
                               message: "Open a request, then choose Breakpoint from its menu to stop its URL.")
                } else {
                    Panel("Checked top to bottom") {
                        ForEach(store.rules) { rule in
                            row(rule)
                        }
                    }
                }
                Text("Matching requests stop before they're sent, and responses before the app gets them. Switch to Weaver to edit them, then let them go on or drop them. The app keeps waiting meanwhile and may give up after its own timeout.")
                    .font(.footnote).foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            .padding(16)
        }
        .screen("Breakpoints") {
            RoundButton("Add Rule", systemImage: "plus") { form = .blank() }
        }
        .toggleStyle(SwitchStyle())
        .sheet(item: $form) { BreakpointRuleSheet(form: $0) }
    }

    private func row(_ rule: BreakpointRule) -> some View {
        HStack(spacing: 12) {
            Button {
                form = BreakpointForm(rule: rule, isNew: false)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.method ?? "ANY")
                            .font(.caption.weight(.bold).monospaced())
                            .foregroundStyle(FlowPresentation.methodColor(rule.method ?? ""))
                        Text(rule.url)
                            .font(.footnote.monospaced()).foregroundStyle(.ink)
                            .lineLimit(2).truncationMode(.middle)
                            .multilineTextAlignment(.leading)
                    }
                    Text(BreakpointPresentation.stages(of: rule))
                        .font(.caption).foregroundStyle(.inkFaint)
                }
                .opacity(rule.isEnabled ? 1 : 0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.row)
            .accessibilityHint("Edits the rule")
            Toggle("Enabled", isOn: Binding(get: { rule.isEnabled },
                                            set: { store.setEnabled($0, for: rule) }))
                .labelsHidden()
        }
        .panelPadding()
        .contextMenu {
            Button("Delete Rule", systemImage: "trash", role: .destructive) {
                withAnimation(.snappy) { store.remove(rule) }
            }
        }
    }
}

struct BreakpointRuleSheet: View {
    @EnvironmentObject var store: BreakpointStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: BreakpointForm

    var body: some View {
        SheetFrame(title: form.isNew ? "New Breakpoint" : "Breakpoint",
                   confirm: .init(title: "Save", isEnabled: form.canSave) {
                       store.save(form)
                       dismiss()
                   },
                   close: {
                       store.discard(form)
                       dismiss()
                   }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PausedField("URL") {
                        TextField("", text: $form.url, prompt: Text("https://api.example.com/v1/*").foregroundStyle(.inkFaint),
                                  axis: .vertical)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .background(.raised, in: .rect(cornerRadius: 14))
                            .accessibilityLabel("URL")
                    }
                    HStack(spacing: 10) {
                        Menu {
                            Picker("Method", selection: $form.method) {
                                Text("Any method").tag("")
                                ForEach(MapLocalForm.methods, id: \.self) { Text($0).tag($0) }
                            }
                        } label: {
                            PausedCapsule(form.method.isEmpty ? "Any method" : form.method, icon: "chevron.up.chevron.down")
                        }
                        .accessibilityLabel("Method, \(form.method.isEmpty ? "any" : form.method)")
                        Spacer(minLength: 0)
                        Toggle("Enabled", isOn: $form.isEnabled).labelsHidden()
                    }
                    Panel("Pause") {
                        PanelRow("Request", icon: "arrow.up.circle", subtitle: "Before it's sent to the server") {
                            Toggle("Request", isOn: $form.pausesRequest).labelsHidden()
                        }
                        PanelRow("Response", icon: "arrow.down.circle", subtitle: "Before the app gets it") {
                            Toggle("Response", isOn: $form.pausesResponse).labelsHidden()
                        }
                    }
                    Text("`*` matches anything. Leave out the scheme to match both http and https; leave out the query to match any query.")
                        .font(.caption).foregroundStyle(.inkFaint)
                    if !form.isNew, let rule = store.rule(withID: form.id) {
                        Button("Delete Rule", role: .destructive) {
                            store.remove(rule)
                            dismiss()
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(.danger)
                        .buttonStyle(.press)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .toggleStyle(SwitchStyle())
        .interactiveDismissDisabled()
    }
}

/// A paused request or response: edit it, then let it go on or drop it.
struct PausedEditorSheet: View {
    @EnvironmentObject var store: BreakpointStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: PausedEditor

    var body: some View {
        SheetFrame(title: BreakpointPresentation.label(editor.stage),
                   confirm: .init(title: editor.isEdited ? "Send Edited" : "Resume", systemImage: "play.fill",
                                  isEnabled: editor.canResume) {
                       store.resume(editor.edited)
                       dismiss()
                   },
                   close: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if editor.stage == .request {
                        PausedField("Method") {
                            TextField("", text: $editor.method)
                                .font(.footnote.weight(.semibold).monospaced())
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(.raised, in: .rect(cornerRadius: 14))
                                .accessibilityLabel("Method")
                        }
                        PausedField("URL") {
                            TextField("", text: $editor.url, axis: .vertical)
                                .font(.footnote.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .background(.raised, in: .rect(cornerRadius: 14))
                                .accessibilityLabel("URL")
                        }
                    } else {
                        Text(editor.hit.request.url)
                            .font(.caption.monospaced()).foregroundStyle(.inkMuted)
                            .lineLimit(2).truncationMode(.middle)
                        PausedField("Status") {
                            TextField("", text: $editor.statusText)
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .keyboardType(.numberPad)
                                .padding(.horizontal, 14).frame(width: 100, height: 44)
                                .background(.raised, in: .rect(cornerRadius: 14))
                                .accessibilityLabel("Status code")
                        }
                    }
                    PausedField("Headers · one per line") {
                        editorField($editor.headersText, label: "Headers", minHeight: 120)
                    }
                    PausedField("Body") {
                        if editor.isBinaryBody {
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(editor.bodySize), countStyle: .file)) of binary data, passed on as it is.")
                                .font(.footnote).foregroundStyle(.inkMuted)
                                .card(.raised, cornerRadius: 14)
                        } else {
                            editorField($editor.bodyText, label: "Body", minHeight: 200)
                            if !editor.bodyText.isEmpty {
                                Button { editor.prettyPrintBody() } label: {
                                    PausedCapsule("Format JSON", icon: "curlybraces")
                                }
                                .buttonStyle(.press)
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        Button("Drop", role: .destructive) {
                            store.drop(editor.hit)
                            dismiss()
                        }
                        .buttonStyle(.block(.stop))
                        if editor.isEdited {
                            Button("Revert", action: editor.revert).buttonStyle(.block(.plain))
                        }
                    }
                    if store.paused.count > 1 {
                        Button("Resume All \(store.paused.count)") {
                            store.resume(editor.edited)
                            store.resumeAll()
                            dismiss()
                        }
                        .buttonStyle(.block(.plain))
                    }
                    Text("Drop answers the app with an error and sends nothing on. Close keeps it paused.")
                        .font(.caption).foregroundStyle(.inkFaint)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .interactiveDismissDisabled()
    }

    private func editorField(_ text: Binding<String>, label: String, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.footnote.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: minHeight)
            .background(.raised, in: .rect(cornerRadius: 14))
            .accessibilityLabel(label)
    }
}

/// Opens new pauses as they arrive and keeps a bar up while any wait.
struct PausedBreakpoints: ViewModifier {
    @ObservedObject var store: BreakpointStore
    @ObservedObject private var notifications = PauseNotifications.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var editor: PausedEditor?
    /// Pauses already opened once; closed, they wait for the bar.
    @State private var shown: Set<UUID> = []

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if !store.paused.isEmpty {
                    bar.transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: store.paused.isEmpty)
            .sheet(item: $editor, onDismiss: showNext) { PausedEditorSheet(editor: $0) }
            .onChange(of: store.paused) { showNext() }
            .onChange(of: scenePhase) { _, phase in
                // Darwin notifications sent while suspended are lost.
                if phase == .active { store.reloadShared() }
            }
            .onChange(of: store.rules.isEmpty, initial: true) { _, isEmpty in
                if !isEmpty { notifications.requestPermission() }
            }
            .onChange(of: notifications.opening, initial: true) { _, id in
                guard let id else { return }
                notifications.opening = nil
                store.reloadShared()
                store.hit(withID: id).map(open)
            }
    }

    private var bar: some View {
        Button {
            store.paused.first.map(open)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pause.circle.fill").foregroundStyle(.caution)
                Text(store.paused.count == 1 ? "1 request paused" : "\(store.paused.count) requests paused")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.ink)
                Spacer()
                Text("Review").font(.footnote.weight(.semibold)).foregroundStyle(.caution)
            }
            .padding(.horizontal, 16).frame(minHeight: 40)
            .background(Color.caution.opacity(0.12))
        }
        .buttonStyle(.press)
        .accessibilityHint("Opens the oldest paused request")
    }

    private func open(_ hit: BreakpointHit) {
        shown.insert(hit.id)
        editor = PausedEditor(hit: hit)
    }

    private func showNext() {
        let waiting = Set(store.paused.map(\.id))
        shown.formIntersection(waiting)
        if let editor, !waiting.contains(editor.id) { self.editor = nil }
        guard editor == nil, let next = store.paused.first(where: { !shown.contains($0.id) }) else { return }
        open(next)
    }
}

/// Add a breakpoint for a request's URL.
struct BreakpointMenuItems: View {
    let flow: Flow
    let add: (BreakpointForm) -> Void
    @EnvironmentObject var store: BreakpointStore

    var body: some View {
        Menu {
            Button("Pause Requests", systemImage: "arrow.up.circle") { add(flow, request: true, response: false) }
            Button("Pause Responses", systemImage: "arrow.down.circle") { add(flow, request: false, response: true) }
            Button("Pause Both", systemImage: "arrow.up.arrow.down.circle") { add(flow, request: true, response: true) }
        } label: {
            Label("Breakpoint", systemImage: "pause.circle")
        }
    }

    private func add(_ flow: Flow, request: Bool, response: Bool) {
        let rule = BreakpointStore.rule(for: flow, request: request, response: response)
        store.save(rule)
        add(BreakpointForm(rule: rule, isNew: true))
    }
}

private struct PausedField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(.inkMuted)
                .lineLimit(1).truncationMode(.middle)
            content
        }
    }
}

private struct PausedCapsule: View {
    let title: String
    let icon: String

    init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
            Image(systemName: icon).font(.caption2).foregroundStyle(.inkFaint)
        }
        .font(.footnote.weight(.medium)).foregroundStyle(.ink)
        .padding(.horizontal, 14).frame(minHeight: 38)
        .background(.raised, in: .capsule)
    }
}
#endif
