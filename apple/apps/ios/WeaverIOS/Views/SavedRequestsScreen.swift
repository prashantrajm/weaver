#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Requests kept in the app, by folder.
struct SavedRequestsScreen: View {
    @EnvironmentObject var saved: SavedRequests
    @EnvironmentObject var navigator: Navigator
    @State private var query = ""
    @State private var editing: SavedRequestForm?
    @State private var deleting: SavedRequest?
    @State private var folderEdit: FolderEdit?
    @State private var folderName = ""

    private enum FolderEdit: Equatable { case new, rename(SavedFolder.ID) }

    var body: some View {
        NavigationStack(path: $navigator.saved) {
            list
                .screen("Saved", subtitle: saved.requests.isEmpty ? nil : subtitle, isRoot: true,
                        search: ScreenSearch(text: $query, prompt: "Search saved requests",
                                             activation: navigator.searchActivation(.saved))) {
                    RoundButton("New Folder", systemImage: "folder.badge.plus") { editFolder(.new, name: "") }
                }
                .navigationDestination(for: SavedRequest.ID.self) { SavedRequestDetail(id: $0) }
                .routeDestinations()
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
            EmptyState("No saved requests",
                       message: "Choose Save Request on any request to keep it here after traffic is cleared. \(SavedRequests.notice)")
                .padding(.bottom, Dock.height)
        } else if groups.isEmpty {
            EmptyState("No results", message: "No saved request matches “\(query)”.", showsWeb: false)
        } else {
            List {
                ForEach(groups) { group in
                    if let folder = group.folder { header(folder, count: group.requests.count).flatRow() }
                    ForEach(group.requests) { row($0).flatRow() }
                    if group.requests.isEmpty {
                        Text("Empty").font(.footnote).foregroundStyle(.inkFaint)
                            .padding(.horizontal, 18).padding(.vertical, 8)
                            .flatRow()
                    }
                }
                Text(SavedRequests.notice)
                    .font(.caption).foregroundStyle(.inkFaint)
                    .padding(.horizontal, 18).padding(.vertical, 16)
                    .flatRow()
            }
            .listStyle(.plain)
            .dockInset()
        }
    }

    private var subtitle: String { saved.requests.count == 1 ? "1 request" : "\(saved.requests.count) requests" }

    private func row(_ request: SavedRequest) -> some View {
        NavigationLink(value: request.id) {
            HStack(spacing: 14) {
                HostAvatar(URL(string: request.url)?.host() ?? request.url)
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.name).font(.body.weight(.medium)).foregroundStyle(.ink).lineLimit(1)
                    HStack(spacing: 7) {
                        Text(request.method)
                            .fontWeight(.semibold)
                            .foregroundStyle(FlowPresentation.methodColor(request.method))
                        if let code = request.statusCode {
                            Text("\(code)").fontWeight(.semibold)
                                .foregroundStyle(FlowPresentation.statusCodeColor(code))
                        }
                        Text(request.url).foregroundStyle(.inkMuted).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.caption.monospaced())
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .swipeActions {
            Button("Delete", systemImage: "trash") { deleting = request }.tint(.danger)
        }
        .contextMenu {
            Button("Rename or Move…", systemImage: "folder") { editing = SavedRequestForm(editing: request) }
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = request }
        }
    }

    private func header(_ folder: SavedFolder, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").font(.footnote.weight(.medium)).foregroundStyle(.inkFaint)
            ListHeading(title: folder.name, count: count)
            Menu {
                Button("Rename…", systemImage: "pencil") { editFolder(.rename(folder.id), name: folder.name) }
                Button("Delete Folder, Keep Requests", systemImage: "folder.badge.minus") {
                    withAnimation { saved.deleteFolder(folder.id) }
                }
            } label: {
                Image(systemName: "ellipsis").font(.footnote).foregroundStyle(.inkMuted)
                    .frame(width: 44, height: 36).contentShape(.rect)
            }
            .accessibilityLabel("Folder Options")
        }
        .padding(.leading, 18).padding(.trailing, 6).padding(.top, 14)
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
            EmptyState("Couldn't open this request", message: "Its file may have been removed.")
                .screen("Saved Request")
        } else {
            ProgressView()
                .screen("Saved Request")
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
        SheetFrame(title: form.title, confirm: .init(title: "Save", isEnabled: form.canSave) {
            Task {
                _ = await form.save(to: saved)
                dismiss()
            }
        }, close: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("", text: $form.name, prompt: Text("Name").foregroundStyle(.inkFaint))
                        .font(.title3.weight(.semibold))
                        .padding(.vertical, 8)
                        .accessibilityLabel("Name")
                    Menu {
                        Picker("Folder", selection: $form.folder) {
                            Text("None").tag(SavedRequestForm.Folder.none)
                            ForEach(saved.folders) { Text($0.name).tag(SavedRequestForm.Folder.existing($0.id)) }
                            Text("New Folder…").tag(SavedRequestForm.Folder.new)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "folder")
                            Text(folderTitle)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.inkFaint)
                        }
                        .font(.footnote.weight(.medium)).foregroundStyle(.ink)
                        .padding(.horizontal, 14).frame(minHeight: 38)
                        .background(.raised, in: .capsule)
                    }
                    .accessibilityLabel("Folder, \(folderTitle)")
                    if form.folder == .new {
                        TextField("", text: $form.newFolderName, prompt: Text("Folder name").foregroundStyle(.inkFaint))
                            .font(.subheadline)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(.raised, in: .rect(cornerRadius: 14))
                            .accessibilityLabel("Folder name")
                    }
                    if form.isNew {
                        Text(SavedRequests.notice).font(.caption).foregroundStyle(.inkFaint).padding(.top, 6)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var folderTitle: String {
        switch form.folder {
        case .none: return "No folder"
        case .new: return "New folder"
        case .existing(let id): return saved.folders.first { $0.id == id }?.name ?? "No folder"
        }
    }
}
#endif
