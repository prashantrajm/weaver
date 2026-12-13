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

    @State private var rendered: (key: Key, chunks: [AttributedString])?

    var body: some View {
        if let data, !data.isEmpty {
            let key = Key(data: data, contentType: contentType, raw: raw)
            Group {
                if let rendered, rendered.key == key {
                    ScrollView([.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rendered.chunks.indices, id: \.self) { index in
                                Text(rendered.chunks[index])
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: key) {
                let chunks = await Task.detached(priority: .userInitiated) {
                    let text = BodyRenderer.text(key.data, contentType: key.contentType, raw: key.raw)
                    let language = SyntaxLanguage.detect(contentType: key.contentType, text: text)
                    return SyntaxHighlighter.highlightedChunks(text, language: language)
                        .map(SyntaxTheme.attributed)
                }.value
                rendered = (key, chunks)
            }
        } else {
            EmptyPane(text: "No body")
        }
    }
}

/// Collapsible, colored JSON tree (Tree tab). Parsing runs off the main thread;
/// rows come from the shared `JSONTreeViewModel` and render lazily. Click a
/// container to fold it; right-click a row to copy its value, path or key.
struct JSONTreeView: View {
    let data: Data?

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
                EmptyPane(text: "Not valid JSON (\(reason)). The body may have been cut off at the capture size limit; Body and Raw still show it.")
            }
        }
        .task(id: data) {
            guard let data else { phase = .invalid("empty body"); return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try JSONValue.parse(data) }
            }.value
            switch result {
            case .success(let root): phase = .ready(JSONTreeViewModel(root: root))
            case .failure(let error): phase = .invalid(String(describing: error))
            }
        }
    }
}

private struct JSONTreeList: View {
    @ObservedObject var model: JSONTreeViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Expand All") { model.expandAll() }
                Button("Collapse All") { model.collapseAll() }
                Spacer()
            }
            .controlSize(.small)
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            ScrollView([.horizontal, .vertical]) {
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
            if let label = row.label {
                Text(row.isArrayElement ? label : JSONValue.quotedKey(label))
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
                Text("\(Int(image.size.width))×\(Int(image.size.height)) · \(byteString(data.count))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
            }
        } else {
            EmptyPane(text: "Not a previewable image")
        }
    }

    private func byteString(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}
