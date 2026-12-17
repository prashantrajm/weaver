import Foundation
import WeaverCore

/// One Map Local rule being edited. A new rule, including one just made from
/// a captured response, is dropped again on cancel.
@MainActor
public final class MapLocalForm: ObservableObject, Identifiable {
    public static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    public let id: UUID
    public let isNew: Bool
    @Published public var isEnabled: Bool
    /// Empty matches any method.
    @Published public var method: String
    @Published public var url: String
    @Published public var file: String
    @Published public var statusText: String
    @Published public var contentType: String

    public init(rule: MapLocalRule, isNew: Bool) {
        id = rule.id
        self.isNew = isNew
        isEnabled = rule.isEnabled
        method = rule.method ?? ""
        url = rule.url
        file = rule.file
        statusText = "\(rule.statusCode)"
        contentType = rule.contentType ?? ""
    }

    public static func blank() -> MapLocalForm {
        MapLocalForm(rule: MapLocalRule(url: "", file: ""), isNew: true)
    }

    public var statusCode: Int? {
        Int(statusText.trimmingCharacters(in: .whitespaces)).flatMap { (100...599).contains($0) ? $0 : nil }
    }

    public var canSave: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty && !file.isEmpty && statusCode != nil
    }

    public var fileName: String { (file as NSString).lastPathComponent }

    public var rule: MapLocalRule? {
        guard canSave, let statusCode else { return nil }
        let type = contentType.trimmingCharacters(in: .whitespaces)
        return MapLocalRule(id: id, isEnabled: isEnabled, method: method.isEmpty ? nil : method,
                            url: url.trimmingCharacters(in: .whitespaces), file: file,
                            statusCode: statusCode, contentType: type.isEmpty ? nil : type)
    }
}

extension MapLocalStore {
    public func save(_ form: MapLocalForm) {
        if let rule = form.rule { save(rule) }
    }

    /// Undo what a cancelled form left behind: a new rule, or a file imported
    /// for it that no rule uses.
    public func discard(_ form: MapLocalForm) {
        if form.isNew, let rule = rule(withID: form.id) { remove(rule) }
        let unused = MapLocalRule(url: "", file: form.file)
        if !form.file.isEmpty, isOwned(unused), !rules.contains(where: { $0.file == form.file }) {
            try? FileManager.default.removeItem(at: fileURL(for: unused))
        }
    }
}
