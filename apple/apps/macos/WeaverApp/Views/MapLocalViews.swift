import SwiftUI
import AppKit
import WeaverCore
import InspectorKit

/// The Map Local rules, in match order.
struct MapLocalListView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var store: MapLocalStore
    var close: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if close != nil {
                    Text("Map Local").font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                Button("Add Rule", systemImage: "plus") { open(.blank()) }
                    .buttonStyle(.pill)
            }
            Text("Requests that match a rule are answered with its file and never reach the server. The file is read on every request, so edits show on the next reload. The first matching rule wins.")
                .font(.caption).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            if store.rules.isEmpty {
                Text("No rules yet. Right-click a request and choose Map Local… to start from its response.")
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

    private func row(_ rule: MapLocalRule) -> some View {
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
                Text("\(rule.statusCode) · \((rule.file as NSString).lastPathComponent)")
                    .font(.caption).foregroundStyle(.inkFaint)
                    .lineLimit(1).truncationMode(.middle)
            }
            .opacity(rule.isEnabled ? 1 : 0.5)
            Spacer()
            Button("Edit \(rule.url)", systemImage: "pencil") { open(MapLocalForm(rule: rule, isNew: false)) }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.inkMuted)
            Button("Remove \(rule.url)", systemImage: "xmark") { store.remove(rule) }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.inkFaint)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) { open(MapLocalForm(rule: rule, isNew: false)) }
    }

    /// The sheet can't open while the popover is still on screen.
    private func open(_ form: MapLocalForm) {
        close?()
        Task { @MainActor in controller.mapLocalForm = form }
    }
}

struct MapLocalRuleSheet: View {
    @EnvironmentObject var store: MapLocalStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: MapLocalForm

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(form.isNew ? "New Map Local Rule" : "Map Local Rule").font(.headline)
            Form {
                Picker("Method", selection: $form.method) {
                    Text("Any").tag("")
                    Divider()
                    ForEach(MapLocalForm.methods, id: \.self) { Text($0).tag($0) }
                }
                TextField("URL", text: $form.url, prompt: Text("https://api.example.com/v1/*"))
                    .font(.system(size: 12, design: .monospaced))
                    .fieldSurface()
                LabeledContent("File") {
                    HStack(spacing: 6) {
                        Text(form.file.isEmpty ? "None" : form.fileName)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(form.file.isEmpty ? .inkFaint : .ink)
                            .lineLimit(1).truncationMode(.middle)
                            .help(form.file.isEmpty ? "" : fileURL.path)
                        Spacer()
                        Button("Choose…", action: choose).buttonStyle(.pill)
                        if !form.file.isEmpty {
                            Button("Open") { NSWorkspace.shared.open(fileURL) }
                                .buttonStyle(.pill)
                                .help("Edit the file in its default app")
                            Button("Show in Finder", systemImage: "folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                            }
                            .labelStyle(.iconOnly).buttonStyle(.icon)
                        }
                    }
                }
                TextField("Status", text: $form.statusText)
                    .font(.system(size: 12).monospacedDigit())
                    .fieldSurface()
                    .frame(width: 140)
                TextField("Content-Type", text: $form.contentType, prompt: Text("From the file's extension"))
                    .fieldSurface()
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

    private var fileURL: URL { store.fileURL(forFile: form.file) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the file to answer with. Weaver reads it on every request."
        if !form.file.isEmpty { panel.directoryURL = fileURL.deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        form.file = url.path
    }
}
