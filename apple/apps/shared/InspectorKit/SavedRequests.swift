import Foundation
import WeaverCore

/// A request kept in the app, as listed. Its content is in a file of its own.
public struct SavedRequest: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var folderID: SavedFolder.ID?
    public let savedAt: Date
    public let method: String
    public let url: String
    public let statusCode: Int?
}

public struct SavedFolder: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
}

/// Requests the user chose to keep, with their responses. They stay on this
/// device until deleted.
///
/// Each request has a file; `index.json` holds the names and folders. A file
/// the index doesn't know is listed again, so losing the index loses no
/// request.
@MainActor
public final class SavedRequests: ObservableObject {
    @Published public private(set) var requests: [SavedRequest] = []
    @Published public private(set) var folders: [SavedFolder] = []
    @Published public var errorMessage: String?

    public static let notice = "Saved requests stay on this device. They can contain passwords and tokens."

    private struct Index: Codable {
        var requests: [SavedRequest] = []
        var folders: [SavedFolder] = []
    }

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    public init(directory: URL) {
        self.directory = directory
        load()
    }

    /// Whether `flow` has all it will get, or is open-ended and can be saved
    /// as it stands.
    public static func canSave(_ flow: Flow) -> Bool {
        flow.completedAt != nil || flow.isWebSocket || flow.isEventStream
    }

    /// "GET /items", or a GraphQL operation's name.
    public static func suggestedName(for flow: Flow) -> String {
        flow.graphQL?.title ?? "\(flow.method) \(flow.url.path.isEmpty ? "/" : flow.url.path)"
    }

    // MARK: - Requests

    @discardableResult
    public func save(_ flow: Flow, name: String, in folder: SavedFolder.ID? = nil) async -> SavedRequest? {
        let request = SavedRequest(id: UUID(), name: Self.cleaned(name) ?? Self.suggestedName(for: flow),
                                   folderID: folder, savedAt: Date(), method: flow.method,
                                   url: flow.url.absoluteString, statusCode: flow.statusCode)
        var entry = SessionFile.Entry(flow)
        entry.flow.completedAt = entry.flow.completedAt ?? Date()
        let url = fileURL(request.id)
        do {
            try createDirectory()
            try await Task.detached(priority: .userInitiated) { [entry] in
                try Self.write(JSONEncoder().encode(entry), to: url)
            }.value
        } catch {
            errorMessage = "The request couldn't be saved. \(error.localizedDescription)"
            return nil
        }
        requests.append(request)
        saveIndex()
        return request
    }

    public func open(_ id: SavedRequest.ID) async -> Flow? {
        let url = fileURL(id)
        do {
            return try await Task.detached(priority: .userInitiated) {
                try Self.read(url).makeFlow(id: id)
            }.value
        } catch {
            errorMessage = "The request couldn't be opened. \(error.localizedDescription)"
            return nil
        }
    }

    /// An empty name keeps the old one.
    public func update(_ id: SavedRequest.ID, name: String, folder: SavedFolder.ID?) {
        guard let index = requests.firstIndex(where: { $0.id == id }) else { return }
        requests[index].name = Self.cleaned(name) ?? requests[index].name
        requests[index].folderID = folder
        saveIndex()
    }

    public func delete(_ id: SavedRequest.ID) {
        do {
            try FileManager.default.removeItem(at: fileURL(id))
        } catch CocoaError.fileNoSuchFile {
        } catch {
            errorMessage = "The request couldn't be deleted. \(error.localizedDescription)"
            return
        }
        requests.removeAll { $0.id == id }
        saveIndex()
    }

    // MARK: - Folders

    @discardableResult
    public func addFolder(_ name: String) -> SavedFolder? {
        guard let name = Self.cleaned(name) else { return nil }
        if let existing = folders.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let folder = SavedFolder(id: UUID(), name: name)
        folders.append(folder)
        saveIndex()
        return folder
    }

    public func renameFolder(_ id: SavedFolder.ID, to name: String) {
        guard let name = Self.cleaned(name), let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = name
        saveIndex()
    }

    /// Its requests are kept, outside any folder.
    public func deleteFolder(_ id: SavedFolder.ID) {
        folders.removeAll { $0.id == id }
        for index in requests.indices where requests[index].folderID == id { requests[index].folderID = nil }
        saveIndex()
    }

    // MARK: - Listing

    public struct Group: Identifiable, Equatable {
        /// Nil for requests outside any folder.
        public let folder: SavedFolder?
        public let requests: [SavedRequest]
        public var id: SavedFolder.ID? { folder?.id }
    }

    /// Loose requests, then folders by name, each newest first. A search
    /// leaves out folders without a match.
    public func groups(matching query: String = "") -> [Group] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let found = requests.filter { request in
            query.isEmpty || [request.name, request.url, request.method, request.statusCode.map(String.init) ?? ""].contains {
                $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }.sorted { $0.savedAt > $1.savedAt }
        let sorted: [SavedFolder?] = [nil] + folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return sorted
            .map { folder in Group(folder: folder, requests: found.filter { $0.folderID == folder?.id }) }
            .filter { !$0.requests.isEmpty || ($0.folder != nil && query.isEmpty) }
    }

    // MARK: - Files

    private func fileURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).request") }

    private static func cleaned(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private func load() {
        let index = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) } ?? Index()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let stored = Set(names.filter { $0.hasSuffix(".request") }.compactMap { UUID(uuidString: String($0.dropLast(8))) })
        folders = index.folders
        requests = index.requests.filter { stored.contains($0.id) }
        for id in stored.subtracting(requests.map(\.id)) {
            guard let flow = try? Self.read(fileURL(id)).makeFlow(id: id) else { continue }
            requests.append(SavedRequest(id: id, name: Self.suggestedName(for: flow), savedAt: flow.startedAt,
                                         method: flow.method, url: flow.url.absoluteString, statusCode: flow.statusCode))
        }
    }

    private func saveIndex() {
        do {
            try createDirectory()
            try Self.write(JSONEncoder().encode(Index(requests: requests, folders: folders)), to: indexURL)
        } catch {
            errorMessage = "The change couldn't be saved. \(error.localizedDescription)"
        }
    }

    /// Private to this user and kept out of backups.
    private func createDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try url.setResourceValues(values)
    }

    private nonisolated static func read(_ url: URL) throws -> SessionFile.Entry {
        try JSONDecoder().decode(SessionFile.Entry.self, from: Data(contentsOf: url))
    }

    private nonisolated static func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
