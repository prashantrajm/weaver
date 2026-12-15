import Foundation
import WeaverCore
import Combine

/// One visible row of the JSON tree: a key (or array index) and its value.
/// Containers show a summary and can be collapsed.
public struct JSONTreeRow: Identifiable, Sendable, Equatable {
    /// Index path from the root: child positions, e.g. [0, 3, 1].
    public let id: [Int]
    public let depth: Int
    /// The object key, or "[3]" for an array element; nil for a scalar root.
    public let label: String?
    public let isArrayElement: Bool
    public let value: JSONValue
    public let isExpanded: Bool
    /// JavaScript-style path, e.g. `$.data[3].owner["e-mail"]`, or an XPath.
    public let path: String
    public var format: BodyTree.Format = .json
    /// True when the row's key or value matches the active search.
    public var isMatch: Bool = false

    public var isContainer: Bool { value.isContainer }

    /// `label` as drawn: JSON keys are quoted.
    public var displayLabel: String? {
        isArrayElement || format == .xml ? label : label.map(JSONValue.quotedKey)
    }

    /// What to show after the key: a scalar's value, or a container summary.
    public var summary: String {
        switch value {
        case .object(let m) where format == .xml: return m.count == 1 ? "(1 item)" : "(\(m.count) items)"
        case .object(let m): return m.isEmpty ? "{}" : "{\(m.count) \(m.count == 1 ? "key" : "keys")}"
        case .array(let e): return e.isEmpty ? "[]" : "[\(e.count) \(e.count == 1 ? "item" : "items")]"
        case .string(let s):
            // Long strings are cut for the row; Copy Value gives the full text.
            let limit = 300
            let shown = s.count > limit ? String(s.prefix(limit)) + "…" : s
            if format == .xml { return shown }
            return JSONValue.quoted(shown)
        case .number(let n): return n
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        }
    }

    /// Highlight class of `summary`, so views color the tree like the text.
    public var summaryKind: TokenKind {
        switch value {
        case .object, .array: return .punctuation
        case .string: return .string
        case .number: return .number
        case .bool, .null: return .keyword
        }
    }
}

/// State and derivation for the collapsible JSON or XML tree (MVVM: views only render
/// `rows` and forward taps). The root container's children are the top-level
/// rows; every container below can be collapsed and expanded.
@MainActor
public final class JSONTreeViewModel: ObservableObject {
    @Published public private(set) var rows: [JSONTreeRow] = []

    /// Filters the tree to rows whose key or value contains this text
    /// (case-insensitive), plus their parents, expanded. A container whose
    /// own key matches keeps its whole subtree browsable.
    @Published public var searchText: String = "" {
        didSet { if searchText != oldValue { rebuild() } }
    }
    /// Rows matching `searchText`.
    @Published public private(set) var matchCount = 0

    public let root: JSONValue
    public let format: BodyTree.Format
    private var collapsed: Set<[Int]> = []

    /// Above this many nodes the tree opens with only the top-level containers
    /// expanded (e.g. `data` open, each of its items collapsed), so a huge
    /// response starts as an overview.
    public static let fullyExpandedLimit = 1_500

    public convenience init(tree: BodyTree) { self.init(root: tree.root, format: tree.format) }

    public init(root: JSONValue, format: BodyTree.Format = .json) {
        self.root = root
        self.format = format
        if Self.nodeCount(root) > Self.fullyExpandedLimit {
            collapseContainers(deeperThan: 0)
        }
        rebuild()
    }

    public var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    public func toggle(_ row: JSONTreeRow) {
        guard row.isContainer else { return }
        if collapsed.contains(row.id) { collapsed.remove(row.id) } else { collapsed.insert(row.id) }
        rebuild()
    }

    public func expandAll() {
        collapsed.removeAll()
        rebuild()
    }

    /// Collapse every container, leaving just the top-level rows.
    public func collapseAll() {
        collapseContainers(deeperThan: -1)
        rebuild()
    }

    /// The row's value as pretty JSON (strings unquoted, so a copied token or
    /// URL pastes as-is).
    public func copyText(for row: JSONTreeRow) -> String {
        if case .string(let s) = row.value { return s }
        if format == .xml { return BodyTree.xml(row.value, name: row.label ?? "") }
        return row.value.prettyPrinted()
    }

    // MARK: - Derivation

    private func collapseContainers(deeperThan depth: Int) {
        collapsed.removeAll()
        var path: [Int] = []
        func walk(_ value: JSONValue, depth d: Int) {
            Self.forEachChild(of: value) { i, _, child in
                guard child.isContainer else { return }
                path.append(i)
                if d > depth { collapsed.insert(path) }
                walk(child, depth: d + 1)
                path.removeLast()
            }
        }
        walk(root, depth: 0)
    }

    private func rebuild() {
        var out: [JSONTreeRow] = []
        var matches = 0
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if root.isContainer {
            if query.isEmpty {
                append(children: root, path: [], jsPath: format == .xml ? "" : "$", depth: 0, into: &out)
            } else {
                matches = appendMatching(children: root, path: [], jsPath: format == .xml ? "" : "$", depth: 0,
                                         query: query, into: &out)
            }
        } else {
            var row = JSONTreeRow(id: [], depth: 0, label: nil, isArrayElement: false,
                                  value: root, isExpanded: false, path: "$")
            if !query.isEmpty {
                row.isMatch = Self.valueMatches(root, query)
                matches = row.isMatch ? 1 : 0
            }
            out.append(row)
        }
        rows = out
        matchCount = matches
    }

    /// Search-mode walk: keeps only matching rows and their ancestors.
    /// Returns the number of matching rows added.
    private func appendMatching(children parent: JSONValue, path: [Int], jsPath: String, depth: Int,
                                query: String, into out: inout [JSONTreeRow]) -> Int {
        var total = 0
        let paths = childPaths(of: parent, jsPath: jsPath)
        Self.forEachChild(of: parent) { i, key, child in
            let id = path + [i]
            let childJSPath = paths[i]
            let keyMatches = key.map { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil } ?? false
            let isMatch = keyMatches || (!child.isContainer && Self.valueMatches(child, query))

            var subtree: [JSONTreeRow] = []
            var subtreeMatches = 0
            if child.isContainer {
                if keyMatches {
                    // The container itself matched: show it normally.
                    if !collapsed.contains(id) {
                        append(children: child, path: id, jsPath: childJSPath, depth: depth + 1, into: &subtree)
                    }
                } else {
                    subtreeMatches = appendMatching(children: child, path: id, jsPath: childJSPath,
                                                    depth: depth + 1, query: query, into: &subtree)
                }
            }
            guard isMatch || subtreeMatches > 0 else { return }
            var row = JSONTreeRow(id: id, depth: depth, label: key ?? "[\(i)]",
                                  isArrayElement: key == nil, value: child,
                                  isExpanded: child.isContainer && (keyMatches ? !collapsed.contains(id) : true),
                                  path: childJSPath, format: format)
            row.isMatch = isMatch
            out.append(row)
            out.append(contentsOf: subtree)
            total += (isMatch ? 1 : 0) + subtreeMatches
        }
        return total
    }

    private static func valueMatches(_ value: JSONValue, _ query: String) -> Bool {
        let text: String
        switch value {
        case .string(let s): text = s
        case .number(let n): text = n
        case .bool(let b): text = b ? "true" : "false"
        case .null: text = "null"
        case .object, .array: return false
        }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func append(children parent: JSONValue, path: [Int], jsPath: String, depth: Int,
                        into out: inout [JSONTreeRow]) {
        let collapsed = self.collapsed
        let paths = childPaths(of: parent, jsPath: jsPath)
        Self.forEachChild(of: parent) { i, key, child in
            let id = path + [i]
            let childJSPath = paths[i]
            let expanded = child.isContainer && !collapsed.contains(id)
            out.append(JSONTreeRow(id: id, depth: depth,
                                   label: key ?? "[\(i)]",
                                   isArrayElement: key == nil, value: child,
                                   isExpanded: expanded, path: childJSPath, format: format))
            if expanded {
                append(children: child, path: id, jsPath: childJSPath, depth: depth + 1, into: &out)
            }
        }
    }

    /// The path of every child. XPath numbers an element only when siblings
    /// share its name.
    private func childPaths(of parent: JSONValue, jsPath: String) -> [String] {
        var paths: [String] = []
        paths.reserveCapacity(parent.childCount)
        guard format == .xml, case .object(let members) = parent else {
            Self.forEachChild(of: parent) { i, key, _ in
                paths.append(key.map { jsPath + Self.pathComponent($0) } ?? "\(jsPath)[\(i)]")
            }
            return paths
        }
        let totals = members.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += 1 }
        var seen: [String: Int] = [:]
        for member in members {
            seen[member.key, default: 0] += 1
            let step = member.key == BodyTree.textKey ? "text()" : member.key
            paths.append("\(jsPath)/\(step)" + (totals[member.key]! > 1 ? "[\(seen[member.key]!)]" : ""))
        }
        return paths
    }

    /// Calls `body(index, key, value)` for each child; `key` is nil for array
    /// elements. Avoids building intermediate arrays on every walk.
    private static func forEachChild(of value: JSONValue,
                                     _ body: (Int, String?, JSONValue) -> Void) {
        switch value {
        case .object(let members):
            for i in members.indices { body(i, members[i].key, members[i].value) }
        case .array(let elements):
            for i in elements.indices { body(i, nil, elements[i]) }
        default:
            break
        }
    }

    private static func nodeCount(_ value: JSONValue) -> Int {
        var count = 1
        forEachChild(of: value) { _, _, child in count += nodeCount(child) }
        return count
    }

    /// `.name` for identifier-like keys, `["odd key"]` otherwise.
    static func pathComponent(_ key: String) -> String {
        let isIdentifier = !key.isEmpty
            && key.utf8.allSatisfy { ($0 | 0x20) >= 0x61 && ($0 | 0x20) <= 0x7A
                || ($0 >= 0x30 && $0 <= 0x39) || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "$") }
            && !(key.utf8.first.map { $0 >= 0x30 && $0 <= 0x39 } ?? true)
        return isIdentifier ? ".\(key)" : "[\(JSONValue.quoted(key))]"
    }
}
