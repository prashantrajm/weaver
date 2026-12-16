#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Requests kept in the app, by folder.
struct SavedRequestsScreen: View {
    @EnvironmentObject var saved: SavedRequests
    @State private var query = ""
    @State private var editing: SavedRequestForm?
    @State private var deleting: SavedRequest?
    @State private var folderEdit: FolderEdit?
    @State private var folderName = ""

    private enum FolderEdit: Equatable { case new, rename(SavedFolder.ID) }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Saved")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, prompt: "Search saved requests")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .navigationDestination(for: SavedRequest.ID.self) { SavedRequestDetail(id: $0) }
                .toolbar {
                    Button("New Folder", systemImage: "folder.badge.plus") { editFolder(.new, name: "") }
                }
                .sheet(item: $editing) { SavedRequestSheet(form: $0) }
                .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                    titleVisibility: .visible, presenting: deleting) { request in
                    Button("Delete", role: .destructive) { saved.delete(request.id) }
                } message: { _ in
                    Text("The saved request and its response are removed from this device.")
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
    }

    @ViewBuilder
    private var list: some View {
        let groups = saved.groups(matching: query)
        if saved.requests.isEmpty, saved.folders.isEmpty {
            ContentUnavailableView {
                Label("No saved requests", systemImage: "bookmark")
            } description: {
                Text("Choose Save Request on any request to keep it here after traffic is cleared. \(SavedRequests.notice)")
            }
        } else if groups.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.requests) { row($0) }
                        if group.requests.isEmpty {
                            Text("Empty").font(.subheadline).foregroundStyle(.tertiary)
                        }
                    } header: {
                        if let folder = group.folder { header(folder) }
                    }
                }
                Section {} footer: { Text(SavedRequests.notice) }
            }
        }
    }

    private func row(_ request: SavedRequest) -> some View {
        NavigationLink(value: request.id) {
            VStack(alignment: .leading, spacing: 3) {
                Text(request.name).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(request.method)
                        .fontWeight(.bold)
                        .foregroundStyle(FlowPresentation.methodColor(request.method))
                    if let code = request.statusCode {
                        Text("\(code)").foregroundStyle(FlowPresentation.statusCodeColor(code))
                    }
                    Text(request.url).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .font(.caption.monospaced())
            }
        }
        .swipeActions {
            Button("Delete", systemImage: "trash") { deleting = request }.tint(.red)
        }
        .contextMenu {
            Button("Rename or Move…", systemImage: "folder") { editing = SavedRequestForm(editing: request) }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = request }
        }
    }

    private func header(_ folder: SavedFolder) -> some View {
        HStack {
            Label(folder.name, systemImage: "folder")
            Spacer()
            Menu("Folder Options", systemImage: "ellipsis") {
                Button("Rename…", systemImage: "pencil") { editFolder(.rename(folder.id), name: folder.name) }
                Button("Delete Folder, Keep Requests", systemImage: "folder.badge.minus") {
                    withAnimation { saved.deleteFolder(folder.id) }
                }
            }
            .labelStyle(.iconOnly)
        }
    }

    private func editFolder(_ edit: FolderEdit, name: String) {
        folderName = name
        folderEdit = edit
    }
}

/// Loads a saved request, then shows it like a captured one.
private struct SavedRequestDetail: View {
    @EnvironmentObject var saved: SavedRequests
    let id: SavedRequest.ID
    @State private var flow: Flow?
    @State private var failed = false

    var body: some View {
        if let flow {
            FlowDetailScreen(saved: flow)
        } else if failed {
            ContentUnavailableView("Couldn't open this request", systemImage: "exclamationmark.triangle")
        } else {
            ProgressView()
                .task {
                    flow = await saved.open(id)
                    failed = flow == nil
                }
        }
    }
}

/// A saved request's name and folder.
struct SavedRequestSheet: View {
    @EnvironmentObject var saved: SavedRequests
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var form: SavedRequestForm

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $form.name)
                    Picker("Folder", selection: $form.folder) {
                        Text("None").tag(SavedRequestForm.Folder.none)
                        ForEach(saved.folders) { Text($0.name).tag(SavedRequestForm.Folder.existing($0.id)) }
                        Text("New Folder…").tag(SavedRequestForm.Folder.new)
                    }
                    if form.folder == .new {
                        TextField("Folder name", text: $form.newFolderName)
                    }
                } footer: {
                    if form.isNew { Text(SavedRequests.notice) }
                }
            }
            .navigationTitle(form.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            _ = await form.save(to: saved)
                            dismiss()
                        }
                    }
                    .disabled(!form.canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
