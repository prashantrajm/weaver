#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Full-screen body viewer, pushed from a request's Body section.
///
/// - **Body**: pretty-printed, syntax-highlighted, line-numbered.
/// - **Tree** (JSON and XML): the collapsible `JSONTreeViewModel` tree.
/// - **Raw**: the body exactly as captured, highlighted and line-numbered.
///
/// Search works in every mode: Body/Raw highlight each match and step through
/// them ("3 of 12", previous/next); Tree filters to matching rows plus their
/// parents. Rows are small and lazy (`BodyDocument`), so multi-megabyte bodies
/// stay responsive and never hit the blank-`Text` size limit.
struct BodyViewerScreen: View {
    let title: String
    let data: Data
    let contentType: String?
    /// What Raw shows when `data` isn't the captured body itself but a
    /// readable form of it (gRPC messages decoded to JSON).
    var rawBody: RawBody?

    struct RawBody {
        let data: Data
        let contentType: String?
    }

    enum Mode: String, CaseIterable, Identifiable {
        case body = "Body", tree = "Tree", raw = "Raw"
        var id: Self { self }
    }

    @State private var mode: Mode = .body
    @State private var query = ""
    @State private var searchPresented = false

    @State private var documents: [Mode: BodyDocument] = [:]
    @State private var tree: TreePhase = .loading

    @State private var matches: [BodyDocument.Match] = []
    @State private var currentMatch = 0

    enum TreePhase {
        case loading
        case ready(JSONTreeViewModel)
        case invalid(String)
    }

    private var modes: [Mode] {
        BodyTree.format(data, contentType: contentType) != nil ? Mode.allCases : [.body, .raw]
    }

    private var document: BodyDocument? { documents[mode] }

    var body: some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searchPresented,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: mode == .tree ? "Search keys and values" : "Search body")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Mode", selection: $mode) {
                    ForEach(modes) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !query.isEmpty { searchBar }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let text = document?.text ?? documents[.body]?.text {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                            ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
            .task(id: mode) { await load(mode) }
            .task(id: SearchKey(mode: mode, query: query, ready: document != nil)) { await search() }
            .onChange(of: query) { _, newValue in
                if case .ready(let model) = tree { model.searchText = newValue }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .tree:
            switch tree {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let model):
                JSONTreeScreenList(model: model)
            case .invalid(let reason):
                ContentUnavailableView("Couldn't Read the Structure", systemImage: "curlybraces",
                                       description: Text("\(reason). The body may have been cut off at the capture size limit; Body and Raw still show it."))
            }
        case .body, .raw:
            if let document {
                ScrollViewReader { proxy in
                    ScrollView {
                        BodyLinesView(rows: document.rows, lineCount: document.lineCount,
                                      matchesByRow: matchesByRow, current: current)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    .onChange(of: currentMatch) { _, _ in scrollToCurrent(proxy) }
                    .onChange(of: matches) { _, _ in scrollToCurrent(proxy) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Search

    private struct SearchKey: Equatable {
        let mode: Mode
        let query: String
        let ready: Bool
    }

    private var current: BodyDocument.Match? {
        matches.indices.contains(currentMatch) ? matches[currentMatch] : nil
    }

    private var matchesByRow: [Int: [Range<Int>]] {
        Dictionary(grouping: matches, by: \.row).mapValues { $0.map(\.range) }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            if mode == .tree {
                if case .ready(let model) = tree {
                    TreeMatchCount(model: model)
                }
                Spacer()
            } else {
                Text(matches.isEmpty ? "No matches" : "\(currentMatch + 1) of \(matches.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(matches.isEmpty ? .secondary : .primary)
                    .contentTransition(.numericText())
                Spacer()
                Button("Previous Match", systemImage: "chevron.up") { stepMatch(-1) }
                    .labelStyle(.iconOnly)
                    .disabled(matches.isEmpty)
                Button("Next Match", systemImage: "chevron.down") { stepMatch(1) }
                    .labelStyle(.iconOnly)
                    .disabled(matches.isEmpty)
            }
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func stepMatch(_ delta: Int) {
        guard !matches.isEmpty else { return }
        currentMatch = (currentMatch + delta + matches.count) % matches.count
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let current else { return }
        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(current.row, anchor: .center) }
    }

    private func search() async {
        guard mode != .tree, let document, !query.isEmpty else {
            matches = []
            currentMatch = 0
            return
        }
        // Debounce typing; .task(id:) cancels this when the query changes.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let query = query
        let found = await Task.detached(priority: .userInitiated) { document.matches(of: query) }.value
        guard !Task.isCancelled else { return }
        matches = found
        currentMatch = 0
    }

    // MARK: - Loading

    private func load(_ mode: Mode) async {
        switch mode {
        case .tree:
            guard case .loading = tree else { return }
            let (data, contentType) = (data, contentType)
            let result = await Task.detached(priority: .userInitiated) {
                Result { try BodyTree.parse(data, contentType: contentType) }
            }.value
            switch result {
            case .success(let parsed):
                let model = JSONTreeViewModel(tree: parsed)
                model.searchText = query
                tree = .ready(model)
            case .failure(let error):
                tree = .invalid(String(describing: error))
            }
        case .body, .raw:
            guard documents[mode] == nil else { return }
            let raw = mode == .raw
            let source = raw ? rawBody ?? RawBody(data: data, contentType: contentType)
                : RawBody(data: data, contentType: contentType)
            let data = source.data
            let contentType = source.contentType
            let document = await Task.detached(priority: .userInitiated) {
                let text = BodyRenderer.text(data, contentType: contentType, raw: raw)
                return BodyDocument(text: text, language: SyntaxLanguage.detect(contentType: contentType, text: text))
            }.value
            documents[mode] = document
        }
    }
}

/// Line-numbered, highlighted body rows. Continuation rows of a long line have
/// no number. Search matches get a background; the current one is stronger.
struct BodyLinesView: View {
    let rows: [BodyDocument.Row]
    let lineCount: Int
    var matchesByRow: [Int: [Range<Int>]] = [:]
    var current: BodyDocument.Match?

    var body: some View {
        let digits = max(2, String(lineCount).count)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.lineNumber.map(String.init) ?? "")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: CGFloat(digits) * 8, alignment: .trailing)
                    Text(SyntaxTheme.attributed(
                        row.runs,
                        matches: matchesByRow[row.id] ?? [],
                        current: current?.row == row.id ? current?.range : nil))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 1)
                .id(row.id)
            }
        }
    }
}

private struct TreeMatchCount: View {
    @ObservedObject var model: JSONTreeViewModel
    var body: some View {
        Text(model.matchCount == 1 ? "1 match" : "\(model.matchCount) matches")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(model.matchCount == 0 ? .secondary : .primary)
    }
}

/// The JSON tree filling the screen. Tap a container to fold it; long-press a
/// row to copy its value, path or key. While searching, matching rows are
/// tinted and their parents are opened.
private struct JSONTreeScreenList: View {
    @ObservedObject var model: JSONTreeViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !model.isSearching {
                    HStack(spacing: 8) {
                        Button("Expand All", systemImage: "chevron.down.2") { model.expandAll() }
                        Button("Collapse All", systemImage: "chevron.up.2") { model.collapseAll() }
                        Spacer()
                    }
                    .font(.caption)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.rows) { row in
                        JSONTreeRowView(row: row)
                            .contentShape(Rectangle())
                            .onTapGesture { model.toggle(row) }
                            .contextMenu {
                                Button("Copy Value", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = model.copyText(for: row)
                                }
                                Button("Copy Path", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                    UIPasteboard.general.string = row.path
                                }
                                if let label = row.label, !row.isArrayElement {
                                    Button("Copy Key", systemImage: "key") { UIPasteboard.general.string = label }
                                }
                            }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .overlay {
            if model.isSearching, model.rows.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
    }
}

private struct JSONTreeRowView: View {
    let row: JSONTreeRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                .opacity(row.isContainer ? 1 : 0)
                .frame(width: 12)
            if let label = row.displayLabel {
                Text(label)
                    .foregroundStyle(row.isArrayElement ? Color.secondary : SyntaxTheme.key)
                Text(":").foregroundStyle(.secondary)
            }
            Text(row.summary)
                .foregroundStyle(SyntaxTheme.color(for: row.summaryKind))
                .lineLimit(4)
        }
        .font(.caption.monospaced())
        .padding(.leading, CGFloat(row.depth) * 14)
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(row.isMatch ? SyntaxTheme.matchBackground : .clear, in: .rect(cornerRadius: 4))
        .animation(.snappy(duration: 0.15), value: row.isExpanded)
    }
}
#endif
