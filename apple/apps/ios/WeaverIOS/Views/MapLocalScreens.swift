#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import WeaverCore
import InspectorKit

/// The Map Local rules, in match order.
struct MapLocalScreen: View {
    @EnvironmentObject var store: MapLocalStore
    @State private var form: MapLocalForm?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if store.rules.isEmpty {
                    EmptyState("No rules yet",
                               message: "Open a request, then choose Map Local… from its menu to start from its response.")
                } else {
                    Panel("Checked top to bottom") {
                        ForEach(store.rules) { rule in
                            row(rule)
                        }
                    }
                }
                Text("Requests that match a rule are answered with its file and never reach the server. Edit the file here; the next request gets the change.")
                    .font(.footnote).foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            .padding(16)
        }
        .screen("Map Local") {
            RoundButton("Add Rule", systemImage: "plus") { form = .blank() }
        }
        .toggleStyle(SwitchStyle())
        .sheet(item: $form) { MapLocalRuleSheet(form: $0) }
    }

    private func row(_ rule: MapLocalRule) -> some View {
        HStack(spacing: 12) {
            Button {
                form = MapLocalForm(rule: rule, isNew: false)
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
                    Text("\(rule.statusCode) · \((rule.file as NSString).lastPathComponent)")
                        .font(.caption).foregroundStyle(.inkFaint)
                        .lineLimit(1).truncationMode(.middle)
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

/// Edit one rule and the body it answers with.
struct MapLocalRuleSheet: View {
    /// Larger files aren't edited here, only served.
    static let editableLimit = 1024 * 1024

    @EnvironmentObject var store: MapLocalStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: MapLocalForm
    @State private var bodyText = ""
    @State private var loadedText: String?
    @State private var isImporting = false
    @State private var error: String?

    private var isEditable: Bool { form.file.isEmpty || loadedText != nil }
    private var canSave: Bool { !form.url.trimmingCharacters(in: .whitespaces).isEmpty && form.statusCode != nil }

    var body: some View {
        SheetFrame(title: form.isNew ? "New Rule" : "Map Local Rule",
                   confirm: .init(title: "Save", isEnabled: canSave, perform: save),
                   close: cancel) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    field("URL") {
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
                            capsule(form.method.isEmpty ? "Any method" : form.method, icon: "chevron.up.chevron.down")
                        }
                        .accessibilityLabel("Method, \(form.method.isEmpty ? "any" : form.method)")
                        HStack(spacing: 6) {
                            Text("Status").font(.footnote).foregroundStyle(.inkMuted)
                            TextField("", text: $form.statusText)
                                .font(.footnote.monospacedDigit())
                                .keyboardType(.numberPad)
                                .frame(width: 44)
                                .accessibilityLabel("Status code")
                        }
                        .padding(.horizontal, 14).frame(minHeight: 38)
                        .background(.raised, in: .capsule)
                        Spacer(minLength: 0)
                        Toggle("Enabled", isOn: $form.isEnabled).labelsHidden()
                    }
                    field("Content-Type") {
                        TextField("", text: $form.contentType,
                                  prompt: Text("From the file's extension").foregroundStyle(.inkFaint))
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(.raised, in: .rect(cornerRadius: 14))
                            .accessibilityLabel("Content type")
                    }
                    field(form.file.isEmpty ? "Body" : "Body · \(form.fileName)") {
                        if isEditable {
                            TextEditor(text: $bodyText)
                                .font(.footnote.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .frame(minHeight: 220)
                                .background(.raised, in: .rect(cornerRadius: 14))
                                .accessibilityLabel("Body")
                        } else {
                            Text("This file isn't text, or is too large to edit here. It's served as it is.")
                                .font(.footnote).foregroundStyle(.inkMuted)
                                .card(.raised, cornerRadius: 14)
                        }
                        Button { isImporting = true } label: {
                            capsule("Use a File…", icon: "doc")
                        }
                        .buttonStyle(.press)
                    }
                    Text("`*` matches anything. Leave out the scheme to match both http and https; leave out the query to match any query.")
                        .font(.caption).foregroundStyle(.inkFaint)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.danger)
                    }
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
        .task(id: form.file) { load() }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item]) { result in
            importFile(result)
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(.inkMuted)
                .lineLimit(1).truncationMode(.middle)
            content()
        }
    }

    private func capsule(_ title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Text(title)
            Image(systemName: icon).font(.caption2).foregroundStyle(.inkFaint)
        }
        .font(.footnote.weight(.medium)).foregroundStyle(.ink)
        .padding(.horizontal, 14).frame(minHeight: 38)
        .background(.raised, in: .capsule)
    }

    private func load() {
        guard !form.file.isEmpty else { loadedText = nil; return }
        let data = store.contents(of: MapLocalRule(url: "", file: form.file))
        if let data, data.count <= Self.editableLimit, let text = String(data: data, encoding: .utf8) {
            loadedText = text
            bodyText = text
        } else {
            loadedText = nil
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let previous = form.file
            form.file = try store.importFile(at: url)
            // Only a file no rule uses yet goes; a rule's own goes when it's saved.
            store.discard(MapLocalForm(rule: MapLocalRule(url: "", file: previous), isNew: false))
        } catch {
            self.error = "Couldn't use that file: \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            if form.file.isEmpty {
                let ext = form.contentType.isEmpty ? "json" : MapLocal.fileExtension(forContentType: form.contentType)
                form.file = try store.newFile(named: "response.\(ext)", contents: Data(bodyText.utf8))
            } else if let loadedText, bodyText != loadedText {
                try store.write(Data(bodyText.utf8), to: MapLocalRule(url: "", file: form.file))
            }
            store.save(form)
            dismiss()
        } catch {
            self.error = "Couldn't save the body: \(error.localizedDescription)"
        }
    }

    private func cancel() {
        store.discard(form)
        dismiss()
    }
}
#endif
