import SwiftUI
import WeaverCore
import InspectorKit

/// Content-aware body viewer: pretty-prints JSON/XML, falls back to UTF-8 text,
/// and shows a hex dump for binary payloads (M1.3). Rendering is shared with the
/// copy button via `BodyRenderer`.
///
/// Syntax-highlighted (`SyntaxHighlighter` + `SyntaxTheme`). Drawn as a lazy
/// stack of small `Text` chunks (`BodyRenderer.chunks`): one
/// `Text` taller than the GPU texture limit renders blank, which large
/// pretty-printed JSON bodies hit. Rendering runs off the main thread and only
/// when the body changes.
struct BodyView: View {
    let data: Data?
    let contentType: String?
    let raw: Bool

    private struct Key: Equatable {
        let data: Data
        let contentType: String?
        let raw: Bool
    }

    private struct SearchKey: Equatable {
        let query: String
        let key: Key?
    }

    @State private var rendered: (key: Key, document: BodyDocument)?
    @State private var query = ""
    @State private var matches: [BodyDocument.Match] = []
    @State private var currentMatch = 0

    var body: some View {
        if let data, !data.isEmpty {
            let key = Key(data: data, contentType: contentType, raw: raw)
            VStack(spacing: 0) {
                FindBar(query: $query, prompt: "Find in body",
                        status: matches.isEmpty ? "No matches" : "\(currentMatch + 1) of \(matches.count)",
                        canStep: !matches.isEmpty, step: step)
                Divider()
                if let rendered, rendered.key == key {
                    text(rendered.document)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: key) {
                let document = await Task.detached(priority: .userInitiated) {
                    let text = BodyRenderer.text(key.data, contentType: key.contentType, raw: key.raw)
                    return BodyDocument(text: text,
                                        language: SyntaxLanguage.detect(contentType: key.contentType, text: text),
                                        linesPerRow: BodyRenderer.defaultChunkLines,
                                        maxRowCharacters: BodyRenderer.defaultChunkCharacters)
                }.value
                guard !Task.isCancelled else { return }
                matches = []
                rendered = (key, document)
            }
            .task(id: SearchKey(query: query, key: rendered?.key)) { await search() }
        } else {
            EmptyPane(text: "No body")
        }
    }

    private func text(_ document: BodyDocument) -> some View {
        let byRow = Dictionary(grouping: matches, by: \.row)
        let current = matches.indices.contains(currentMatch) ? matches[currentMatch] : nil
        return GeometryReader { pane in ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(document.rows) { row in
                        Text(SyntaxTheme.attributed(row.runs, matches: byRow[row.id]?.map(\.range) ?? [],
                                                    current: current?.row == row.id ? current?.range : nil))
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(row.id)
                    }
                }
                .padding(10)
                .frame(minWidth: pane.size.width, alignment: .leading)
            }
            .onChange(of: current) { _, match in
                guard let match else { return }
                proxy.scrollTo(match.row, anchor: UnitPoint(x: 0, y: document.verticalPosition(of: match)))
            }
        } }
    }

    private func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        currentMatch = (currentMatch + delta + matches.count) % matches.count
    }

    private func search() async {
        guard let document = rendered?.document, !query.isEmpty else {
            matches = []
            return
        }
        // Debounce typing; .task(id:) cancels this when the query changes.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found = await Task.detached(priority: .userInitiated) { [query] in document.matches(of: query) }.value
        guard !Task.isCancelled else { return }
        currentMatch = 0
        matches = found
    }
}

/// Search field over a body, with the match count and previous / next.
private struct FindBar: View {
    @Binding var query: String
    let prompt: String
    let status: String
    var canStep = false
    /// Nil where matches are filtered rather than stepped through.
    var step: ((Int) -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .onSubmit { step?(1) }
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Text(status).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                if let step {
                    Group {
                        Button("Previous Match", systemImage: "chevron.up") { step(-1) }.help("Previous match")
                        Button("Next Match", systemImage: "chevron.down") { step(1) }.help("Next match")
                    }
                    .disabled(!canStep)
                }
                Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }.help("Clear")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.system(size: 11))
        .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

/// Collapsible, colored JSON or XML tree (Tree tab). Parsing runs off the main thread;
/// rows come from the shared `JSONTreeViewModel` and render lazily. Click a
/// container to fold it; right-click a row to copy its value, path or key.
struct JSONTreeView: View {
    let data: Data?
    var contentType: String? = nil

    private enum Phase {
        case loading
        case ready(JSONTreeViewModel)
        case invalid(String)
    }

    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let model):
                JSONTreeList(model: model)
            case .invalid(let reason):
                EmptyPane(text: "Couldn't read the structure (\(reason)). The body may have been cut off at the capture size limit; Body and Raw still show it.")
            }
        }
        .task(id: data) {
            guard let data else { phase = .invalid("empty body"); return }
            let result = await Task.detached(priority: .userInitiated) { [contentType] in
                Result { try BodyTree.parse(data, contentType: contentType) }
            }.value
            switch result {
            case .success(let tree): phase = .ready(JSONTreeViewModel(tree: tree))
            case .failure(let error): phase = .invalid(String(describing: error))
            }
        }
    }
}

private struct JSONTreeList: View {
    @ObservedObject var model: JSONTreeViewModel

    var body: some View {
        VStack(spacing: 0) {
            FindBar(query: $model.searchText, prompt: "Find keys and values",
                    status: model.matchCount == 1 ? "1 match" : "\(model.matchCount) matches")
            Divider()
            HStack(spacing: 8) {
                Button("Expand All") { model.expandAll() }
                Button("Collapse All") { model.collapseAll() }
                Spacer()
            }
            .controlSize(.small)
            .disabled(model.isSearching)
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            // Vertical only: in a two-way scroll view a lazy stack is as narrow
            // as its first row, and every other row wraps to that.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.rows) { row in
                        JSONTreeRowView(row: row)
                            .contentShape(Rectangle())
                            .onTapGesture { model.toggle(row) }
                            .contextMenu {
                                Button("Copy Value") { copy(model.copyText(for: row)) }
                                Button("Copy Path") { copy(row.path) }
                                if let label = row.label, !row.isArrayElement {
                                    Button("Copy Key") { copy(label) }
                                }
                            }
                    }
                }
                .padding(10)
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct JSONTreeRowView: View {
    let row: JSONTreeRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                .opacity(row.isContainer ? 1 : 0)
                .frame(width: 10)
            if let label = row.displayLabel {
                Text(label)
                    .foregroundStyle(row.isArrayElement ? Color.secondary : SyntaxTheme.key)
                Text(":").foregroundStyle(.secondary)
            }
            Text(row.summary)
                .foregroundStyle(SyntaxTheme.color(for: row.summaryKind))
                .lineLimit(4)
                .textSelection(.enabled)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.leading, CGFloat(row.depth) * 14)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(row.isMatch ? SyntaxTheme.matchBackground : .clear, in: .rect(cornerRadius: 3))
    }
}

/// Renders an image body scaled to fit, with its pixel size and byte count.
struct ImagePreviewView: View {
    let data: Data?

    var body: some View {
        if let data, let image = BodyRenderer.image(from: data) {
            VStack(spacing: 6) {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(10)
                }
                Text(BodyPreview.imageCaption(data))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }
        } else {
            EmptyPane(text: "Not a previewable image")
        }
    }
}
