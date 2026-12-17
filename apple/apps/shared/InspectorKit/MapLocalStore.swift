import Foundation
import WeaverCore

/// The Map Local rules both apps edit. Rule order is match order. Files a
/// rule names without a path live in `directory` and belong to the rule:
/// they're deleted with it. Files picked from elsewhere are only referenced.
@MainActor
public final class MapLocalStore: ObservableObject {
    @Published public private(set) var rules: [MapLocalRule]
    public let directory: URL
    private let mapLocal: MapLocal
    private let persist: ([MapLocalRule]) -> Void

    public init(mapLocal: MapLocal, directory: URL, rules: [MapLocalRule],
                persist: @escaping ([MapLocalRule]) -> Void) {
        self.mapLocal = mapLocal
        self.directory = directory
        self.rules = rules
        self.persist = persist
        mapLocal.directory = directory
        mapLocal.replace(with: rules)
    }

    public var enabledCount: Int { rules.filter(\.isEnabled).count }

    /// Add `rule`, or replace the one with its id.
    public func save(_ rule: MapLocalRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            let old = rules[index]
            rules[index] = rule
            if old.file != rule.file { deleteOwnedFile(of: old) }
        } else {
            rules.append(rule)
        }
        commit()
    }

    public func remove(_ rule: MapLocalRule) {
        rules.removeAll { $0.id == rule.id }
        deleteOwnedFile(of: rule)
        commit()
    }

    public func setEnabled(_ isEnabled: Bool, for rule: MapLocalRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[index].isEnabled = isEnabled
        commit()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        rules.move(fromOffsets: source, toOffset: destination)
        commit()
    }

    public func rule(withID id: MapLocalRule.ID) -> MapLocalRule? { rules.first { $0.id == id } }

    public func fileURL(for rule: MapLocalRule) -> URL { mapLocal.fileURL(for: rule) }

    public func fileURL(forFile file: String) -> URL { fileURL(for: MapLocalRule(url: "", file: file)) }

    public func isOwned(_ rule: MapLocalRule) -> Bool { Self.isOwned(rule.file) }

    public func contents(of rule: MapLocalRule) -> Data? { try? Data(contentsOf: fileURL(for: rule)) }

    public func write(_ data: Data, to rule: MapLocalRule) throws {
        try data.write(to: fileURL(for: rule), options: .atomic)
    }

    /// A new rule answering `flow`'s URL with its captured response, saved as
    /// a file to edit. The response is stored decoded, so it is served
    /// without a `Content-Encoding`.
    @discardableResult
    public func addRule(from flow: Flow) throws -> MapLocalRule {
        let name = try newFile(named: Self.fileName(for: flow), contents: flow.displayResponseBody ?? Data())
        let rule = MapLocalRule(method: flow.method, url: Self.pattern(for: flow.url), file: name,
                                statusCode: flow.statusCode ?? 200, contentType: flow.contentType)
        save(rule)
        return rule
    }

    /// Copy a picked file in, so it stays readable (on iOS, by the tunnel).
    /// Returns its name inside `directory`.
    public func importFile(at url: URL) throws -> String {
        try newFile(named: url.lastPathComponent, contents: Data(contentsOf: url))
    }

    /// Write `contents` under a name not yet taken and return that name.
    public func newFile(named name: String, contents: Data) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var counter = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            counter += 1
        }
        try contents.write(to: directory.appendingPathComponent(candidate), options: .atomic)
        return candidate
    }

    private func deleteOwnedFile(of rule: MapLocalRule) {
        guard isOwned(rule), !rules.contains(where: { $0.file == rule.file }) else { return }
        try? FileManager.default.removeItem(at: fileURL(for: rule))
    }

    private func commit() {
        mapLocal.replace(with: rules)
        persist(rules)
    }

    // MARK: - Pure helpers

    static func isOwned(_ file: String) -> Bool { !file.hasPrefix("/") && !file.hasPrefix("~") }

    /// The URL without its query or fragment.
    public static func pattern(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        components.query = nil
        components.fragment = nil
        return components.string ?? url.absoluteString
    }

    /// `api.example.com-v1-user.json` for `https://api.example.com/v1/user`.
    public static func fileName(for flow: Flow) -> String {
        let raw = flow.host + flow.url.path
        var name = ""
        for scalar in raw.unicodeScalars {
            let keep = CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_"
            if keep { name.unicodeScalars.append(scalar) } else if !name.hasSuffix("-") { name += "-" }
        }
        name = String(name.trimmingCharacters(in: CharacterSet(charactersIn: "-.")).prefix(80))
        if name.isEmpty { name = "response" }
        let ext = MapLocal.fileExtension(forContentType: flow.contentType)
        return name.lowercased().hasSuffix(".\(ext)") ? name : "\(name).\(ext)"
    }
}

extension Flow {
    /// A finished HTTP exchange whose response can be saved as a file.
    /// gRPC is left out: its status travels in trailers a file can't carry.
    public var canMapLocal: Bool {
        !bypassed && !blocked && !tlsInterceptionFailed && !isWebSocket && !isGRPC
            && completedAt != nil && statusCode != nil
    }
}
