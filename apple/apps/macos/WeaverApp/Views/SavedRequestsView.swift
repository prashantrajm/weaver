import SwiftUI
import WeaverCore
import InspectorKit

/// Saved requests by folder, over the selected one's detail.
struct SavedRequestsView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var saved: SavedRequests
    let groups: [SavedRequests.Group]

    @State private var selection: SavedRequest.ID?
    @State private var opened: Flow?
    @State private var deleting: SavedRequest?
    @State private var folderEdit: FolderEdit?
    @State private var folderName = ""

    private enum FolderEdit: Equatable { case new, rename(SavedFolder.ID) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label(SavedRequests.notice, systemImage: "key")
                    .font(.system(size: 11)).foregroundStyle(.inkMuted)
                    .lineLimit(2)
                Spacer()
                Button("New Folder", systemImage: "folder.badge.plus") { editFolder(.new, name: "") }
                    .buttonStyle(.pill)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            Hairline()
            VSplitView {
                list.frame(minHeight: 180)
                DetailPaneView(flow: opened, isSaved: true).frame(minHeight: 180)
            }
        }
        .task(id: selection) {
            guard let selection else { return opened = nil }
            let flow = await saved.open(selection)
            if !Task.isCancelled { opened = flow }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { request in
            Button("Delete", role: .destructive) {
                if selection == request.id { selection = nil }
                saved.delete(request.id)
            }
        } message: { _ in
            Text("The saved request and its response are removed from this Mac.")
        }
        .alert(folderEdit == .new ? "New Folder" : "Rename Folder", isPresented: Binding(
            get: { folderEdit != nil }, set: { if !$0 { folderEdit = nil } }), presenting: folderEdit) { edit in
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) {}
            Button(edit == .new ? "Create" : "Rename") {
                switch edit {
                case .new: saved.addFolder(folderName)
                case .rename(let id): saved.renameFolder(id, to: folderName)
                }
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if groups.isEmpty {
            EmptyPane(text: saved.requests.isEmpty
                      ? "Save a request from the traffic list to keep it here" : "No saved requests match")
        } else {
            List(selection: $selection) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.requests) { request in
                            row(request)
                                .tag(request.id)
                                .contextMenu {
                                    Button("Rename or Move…") { controller.savedForm = SavedRequestForm(editing: request) }
                                    Button("Delete…", role: .destructive) { deleting = request }
                                }
                        }
                        if group.requests.isEmpty {
                            Text("Empty").font(.system(size: 11)).foregroundStyle(.inkFaint)
                        }
                    } header: {
                        if let folder = group.folder {
                            Label(folder.name, systemImage: "folder")
                                .contextMenu {
                                    Button("Rename…") { editFolder(.rename(folder.id), name: folder.name) }
                                    Button("Delete Folder, Keep Requests") { saved.deleteFolder(folder.id) }
                                }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    private func editFolder(_ edit: FolderEdit, name: String) {
        folderName = name
        folderEdit = edit
    }

    private func row(_ request: SavedRequest) -> some View {
        HStack(spacing: 8) {
            Text(request.method)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(FlowPresentation.methodColor(request.method))
                .frame(width: 60, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(request.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(request.url).font(.system(size: 11)).foregroundStyle(.inkMuted)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let code = request.statusCode {
                Text("\(code)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(FlowPresentation.statusCodeColor(code))
            }
            Text(FlowPresentation.timestamp(request.savedAt))
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.inkMuted)
        }
    }
}

/// Sheet for a saved request's name and folder.
struct SavedRequestFormView: View {
    @EnvironmentObject var saved: SavedRequests
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: SavedRequestForm

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(form.title).font(.headline)
            Form {
                TextField("Name", text: $form.name).fieldSurface()
                Picker("Folder", selection: $form.folder) {
                    Text("None").tag(SavedRequestForm.Folder.none)
                    ForEach(saved.folders) { Text($0.name).tag(SavedRequestForm.Folder.existing($0.id)) }
                    Divider()
                    Text("New Folder…").tag(SavedRequestForm.Folder.new)
                }
                if form.folder == .new {
                    TextField("Folder name", text: $form.newFolderName).fieldSurface()
                }
            }
            if form.isNew {
                Label(SavedRequests.notice, systemImage: "key")
                    .font(.caption).foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.pill)
                Button("Save") {
                    Task {
                        _ = await form.save(to: saved)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.pill(.primary))
                .disabled(!form.canSave)
            }
        }
        .padding(16)
        .frame(width: 400)
        .sheetSurface()
    }
}
