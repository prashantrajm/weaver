import Foundation
import SwiftUI
import WeaverCore

/// View model for the request editor: holds the `RequestDraft` being edited
/// and every derivation the editor shows (validation, body kind, JSON
/// checks, what changed). Sending belongs to the session store, which turns
/// `validatedRequest()` into a new replay flow. Shared by both Apple apps.
@MainActor
public final class RequestEditorViewModel: ObservableObject, Identifiable {
    @Published public var draft: RequestDraft
    /// The draft as first opened, for "Reset" and change tracking.
    public let original: RequestDraft

    public init(draft: RequestDraft) {
        self.draft = draft
        self.original = draft
    }

    public convenience init(flow: Flow) {
        self.init(draft: RequestDraft(flow: flow))
    }

    /// An empty request, to write from scratch.
    public static func compose() -> RequestEditorViewModel {
        RequestEditorViewModel(draft: RequestDraft())
    }

    // MARK: - State

    public var isNew: Bool { original.sourceFlowID == nil }
    public var title: String { isNew ? "New Request" : "Edit Request" }

    public var isModified: Bool { draft != original }
    public var validationError: RequestDraft.ValidationError? { draft.withScheme().validationError }
    /// The error to show: an empty new request isn't a mistake yet.
    public var visibleError: RequestDraft.ValidationError? {
        isNew && draft.url.trimmingCharacters(in: .whitespaces).isEmpty ? nil : validationError
    }
    public var canSend: Bool { validationError == nil }

    public func reset() { draft = original }

    /// The request to send, or nil (with `validationError` set) when it can't.
    public func validatedRequest() -> ValidatedRequest? {
        try? draft.withScheme().validated()
    }

    // MARK: - Method

    public var methodOptions: [String] {
        let method = draft.method.uppercased()
        return RequestDraft.commonMethods.contains(method) || method.isEmpty
            ? RequestDraft.commonMethods : RequestDraft.commonMethods + [method]
    }

    // MARK: - Headers

    public var enabledHeaderCount: Int { draft.headers.filter(\.isEnabled).count }

    /// Appends an empty, enabled header row and returns its id (to focus it).
    @discardableResult
    public func addHeader(name: String = "", value: String = "") -> RequestDraft.Header.ID {
        let header = RequestDraft.Header(name: name, value: value)
        draft.headers.append(header)
        return header.id
    }

    public func removeHeaders(at offsets: IndexSet) {
        draft.headers.remove(atOffsets: offsets)
    }

    public func removeHeader(_ id: RequestDraft.Header.ID) {
        draft.headers.removeAll { $0.id == id }
    }

    public func moveHeaders(from source: IndexSet, to destination: Int) {
        draft.headers.move(fromOffsets: source, toOffset: destination)
    }

    /// Common header names, for suggestions while typing a name.
    public static let commonHeaderNames = [
        "Accept", "Accept-Language", "Authorization", "Cache-Control", "Content-Type",
        "Cookie", "If-Match", "If-None-Match", "Origin", "Referer", "User-Agent",
    ]

    // MARK: - Query

    /// One editable query parameter. Rows are positional: the URL is the
    /// source of truth and each edit rewrites its query.
    public struct QueryRow: Identifiable, Equatable {
        public let id: Int
        public var name: String
        public var value: String
    }

    public var queryRows: [QueryRow] {
        draft.queryItems.enumerated().map { QueryRow(id: $0.offset, name: $0.element.name, value: $0.element.value ?? "") }
    }

    /// The URL parses, so its query can be edited as rows.
    public var canEditQuery: Bool { URLComponents(string: draft.url) != nil }

    public func setQueryName(_ name: String, at index: Int) {
        var items = draft.queryItems
        guard items.indices.contains(index) else { return }
        items[index].name = name
        draft.queryItems = items
    }

    public func setQueryValue(_ value: String, at index: Int) {
        var items = draft.queryItems
        guard items.indices.contains(index) else { return }
        items[index].value = value
        draft.queryItems = items
    }

    public func addQueryItem() {
        draft.queryItems.append(URLQueryItem(name: "", value: ""))
    }

    public func removeQueryItems(at offsets: IndexSet) {
        var items = draft.queryItems
        items.remove(atOffsets: offsets)
        draft.queryItems = items
    }

    // MARK: - Body

    public var hasBody: Bool { !draft.body.isEmpty }
    public var isBinaryBody: Bool { if case .binary = draft.body { return true } else { return false } }

    /// The body as editable text. Setting it makes the body text (empty
    /// clears it); ignored while the body is binary.
    public var bodyText: String {
        get { if case .text(let text) = draft.body { return text } else { return "" } }
        set {
            guard !isBinaryBody else { return }
            draft.body = newValue.isEmpty ? .none : .text(newValue)
        }
    }

    public func clearBody() { draft.body = .none }

    /// "Binary · 1.2 KB — sent unchanged" or "12 lines · 340 B".
    public var bodySummary: String {
        switch draft.body {
        case .none: return "No body"
        case .binary(let data): return "Binary · \(FlowPresentation.byteString(data.count)) — sent unchanged"
        case .text(let text):
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            return "\(lines) line\(lines == 1 ? "" : "s") · \(FlowPresentation.byteString(text.utf8.count))"
        }
    }

    /// The Content-Type says JSON, or the body parses as JSON.
    public var isJSONBody: Bool {
        if draft.headerValue("Content-Type")?.lowercased().contains("json") == true { return true }
        let text = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.first == "{" || text.first == "[" else { return false }
        return (try? JSONValue.parse(text)) != nil
    }

    /// Why a body labelled JSON doesn't parse; nil when it does or isn't JSON.
    public var jsonProblem: String? {
        guard isJSONBody, !bodyText.isEmpty else { return nil }
        do { _ = try JSONValue.parse(bodyText); return nil } catch {
            return "Not valid JSON: \(error)"
        }
    }

    public func formatJSON() {
        guard let value = try? JSONValue.parse(bodyText) else { return }
        bodyText = value.prettyPrinted()
    }

    public func minifyJSON() {
        guard let value = try? JSONValue.parse(bodyText) else { return }
        bodyText = value.compact()
    }

    /// Content types offered when setting the body's type.
    public static let contentTypePresets: [(label: String, value: String)] = [
        ("JSON", "application/json"),
        ("Form", "application/x-www-form-urlencoded"),
        ("Text", "text/plain; charset=utf-8"),
        ("XML", "application/xml"),
    ]

    public func setContentType(_ value: String) {
        draft.setHeader("Content-Type", value)
    }

    /// A GET or HEAD carrying a body: allowed, but most servers ignore it.
    public var bodyIgnoredWarning: String? {
        let method = draft.method.trimmingCharacters(in: .whitespaces).uppercased()
        guard hasBody, method == "GET" || method == "HEAD" else { return nil }
        return "Most servers ignore a body on \(method)."
    }

    // MARK: - Changes

    /// Short notes on what differs from the captured request, for the
    /// editor's summary ("Method", "URL", "2 headers", "Body").
    public var changeSummary: [String] {
        var changes: [String] = []
        if draft.method.trimmingCharacters(in: .whitespaces).uppercased() != original.method.uppercased() {
            changes.append("Method")
        }
        if draft.url != original.url { changes.append("URL") }
        let headerChanges = Self.headerChangeCount(original.headers, draft.headers)
        if headerChanges > 0 { changes.append(headerChanges == 1 ? "1 header" : "\(headerChanges) headers") }
        if draft.body != original.body { changes.append("Body") }
        return changes
    }

    /// Rows added, removed or changed (matched by row id).
    static func headerChangeCount(_ old: [RequestDraft.Header], _ new: [RequestDraft.Header]) -> Int {
        let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let newIDs = Set(new.map(\.id))
        let changed = new.filter { oldByID[$0.id] != $0 && !($0.name.isEmpty && $0.value.isEmpty && oldByID[$0.id] == nil) }.count
        let removed = old.filter { !newIDs.contains($0.id) }.count
        return changed + removed
    }
}
