import Foundation
import WeaverCore

/// Name and folder for a request about to be saved, or one saved before.
@MainActor
public final class SavedRequestForm: ObservableObject, Identifiable {
    public enum Folder: Hashable {
        case none
        case existing(SavedFolder.ID)
        case new
    }

    private enum Target {
        case flow(Flow)
        case saved(SavedRequest)
    }

    @Published public var name: String
    @Published public var folder: Folder
    @Published public var newFolderName = ""
    @Published public private(set) var isSaving = false
    private let target: Target

    public init(saving flow: Flow) {
        target = .flow(flow)
        name = SavedRequests.suggestedName(for: flow)
        folder = .none
    }

    public init(editing request: SavedRequest) {
        target = .saved(request)
        name = request.name
        folder = request.folderID.map(Folder.existing) ?? .none
    }

    public var isNew: Bool { if case .flow = target { return true } else { return false } }
    public var title: String { isNew ? "Save Request" : "Rename or Move" }

    private func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public var canSave: Bool { !isSaving && !isBlank(name) && !(folder == .new && isBlank(newFolderName)) }

    /// False when it couldn't be saved; `store.errorMessage` says why.
    public func save(to store: SavedRequests) async -> Bool {
        guard canSave else { return false }
        isSaving = true
        defer { isSaving = false }
        let folderID: SavedFolder.ID?
        switch folder {
        case .none: folderID = nil
        case .existing(let id): folderID = id
        case .new: folderID = store.addFolder(newFolderName)?.id
        }
        switch target {
        case .flow(let flow):
            return await store.save(flow, name: name, in: folderID) != nil
        case .saved(let request):
            store.update(request.id, name: name, folder: folderID)
            return true
        }
    }
}
