import Foundation
import SwiftUI
import WeaverCore

/// What the user attached to one request to find it again.
public struct FlowMark: Codable, Equatable, Sendable {
    public enum Highlight: String, Codable, CaseIterable, Identifiable, Sendable {
        case red, orange, yellow, green, blue, purple
        public var id: Self { self }
        public var title: String { rawValue.capitalized }
        public var color: Color {
            switch self {
            case .red: return .danger
            case .orange: return .warning
            case .yellow: return .caution
            case .green: return .success
            case .blue: return .info
            case .purple: return .violet
            }
        }
    }

    public var isPinned: Bool
    public var highlight: Highlight?
    public var note: String
    /// Last change; the oldest marks are dropped when there are too many.
    public var updatedAt: Date

    public init(isPinned: Bool = false, highlight: Highlight? = nil, note: String = "", updatedAt: Date = Date()) {
        self.isPinned = isPinned
        self.highlight = highlight
        self.note = note
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool { !isPinned && highlight == nil && note.isEmpty }
}

/// The marks on the requests in the list, by flow ID. Kept apart from `Flow`
/// because the iOS app rebuilds its flows from the tunnel's file each time
/// that changes.
@MainActor
public final class FlowMarks: ObservableObject {
    @Published public private(set) var marks: [Flow.ID: FlowMark] = [:]

    /// Marks kept on disk; requests leave the list without telling us.
    static let maxSaved = 2_000
    private let fileURL: URL?

    /// - Parameter fileURL: where marks are saved, for an app whose requests
    ///   outlive its process. Nil keeps them in memory.
    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Flow.ID: FlowMark].self, from: data) {
            marks = saved
        }
    }

    public subscript(_ id: Flow.ID) -> FlowMark { marks[id] ?? FlowMark() }

    public func isMarked(_ id: Flow.ID) -> Bool { marks[id] != nil }

    public func togglePin(_ id: Flow.ID) { update(id) { $0.isPinned.toggle() } }

    public func setHighlight(_ highlight: FlowMark.Highlight?, for id: Flow.ID) {
        update(id) { $0.highlight = highlight }
    }

    public func setNote(_ note: String, for id: Flow.ID) {
        update(id) { $0.note = note.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    public func highlightBinding(_ id: Flow.ID) -> Binding<FlowMark.Highlight?> {
        Binding(get: { self[id].highlight }, set: { self.setHighlight($0, for: id) })
    }

    public func add(_ new: [Flow.ID: FlowMark]) {
        guard !new.isEmpty else { return }
        marks.merge(new) { $1 }
        save()
    }

    public func remove(_ ids: some Sequence<Flow.ID>) {
        let kept = marks.filter { [ids = Set(ids)] in !ids.contains($0.key) }
        guard kept.count != marks.count else { return }
        marks = kept
        save()
    }

    /// `flows` with the pinned ones first, otherwise in the same order.
    public func pinnedFirst(_ flows: [Flow]) -> [Flow] {
        let pinned = flows.filter { self[$0.id].isPinned }
        return pinned.isEmpty ? flows : pinned + flows.filter { !self[$0.id].isPinned }
    }

    public func noteMatches(_ id: Flow.ID, query: String) -> Bool {
        marks[id]?.note.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func update(_ id: Flow.ID, _ change: (inout FlowMark) -> Void) {
        var mark = self[id]
        change(&mark)
        mark.updatedAt = Date()
        marks[id] = mark.isEmpty ? nil : mark
        save()
    }

    private func save() {
        guard let fileURL else { return }
        var saved = marks
        if saved.count > Self.maxSaved {
            let newest = saved.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(Self.maxSaved)
            saved = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: fileURL, options: .atomic)
    }
}
