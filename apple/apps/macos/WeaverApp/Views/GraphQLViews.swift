import SwiftUI
import WeaverCore
import InspectorKit

/// GraphQL tab: each operation's type and name, its document (formatted and
/// highlighted), variables and extensions. A batch lists every operation.
struct GraphQLOperationsView: View {
    let operations: [GraphQLOperation]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(operations.enumerated()), id: \.offset) { index, operation in
                    if operations.count > 1 {
                        Text("Operation \(index + 1) of \(operations.count)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.inkFaint)
                    }
                    GraphQLOperationView(operation: operation)
                    if index < operations.count - 1 { Hairline() }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct GraphQLOperationView: View {
    let operation: GraphQLOperation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                GraphQLKindBadge(kind: operation.kind)
                Text(operation.name ?? "(anonymous)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                CopyButton(text: { GraphQLPresentation.copyText(operation) }, help: "Copy operation")
                Spacer()
            }
            if let query = GraphQLPresentation.formattedQuery(operation) {
                block("Query", text: query, language: .graphql)
            } else if let hash = operation.persistedQueryHash {
                VStack(alignment: .leading, spacing: 4) {
                    sectionTitle("Persisted query")
                    Text("The client sent only this hash; the server looks the document up.")
                        .font(.system(size: 11)).foregroundStyle(.inkMuted)
                    Text(hash).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            } else {
                Text("No document in the request (a stored or persisted query).")
                    .font(.system(size: 11)).foregroundStyle(.inkMuted)
            }
            if let variables = GraphQLPresentation.variablesText(operation) {
                block("Variables", text: variables, language: .json)
            }
            if let extensions = GraphQLPresentation.extensionsText(operation) {
                block("Extensions", text: extensions, language: .json)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.inkMuted)
    }

    private func block(_ title: String, text: String, language: SyntaxLanguage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                sectionTitle(title)
                CopyButton(text: { text }, help: "Copy \(title.lowercased())")
            }
            HighlightedTextView(text: text, language: language)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.inkMuted.opacity(0.08)))
        }
    }
}

/// QUERY / MUTATION / SUBSCRIPTION pill.
struct GraphQLKindBadge: View {
    let kind: GraphQLOperation.Kind?

    var body: some View {
        let color = GraphQLPresentation.kindColor(kind)
        Text(kind?.rawValue.uppercased() ?? "PERSISTED")
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.15)))
    }
}

/// Highlighted text drawn as small chunks (see `BodyRenderer.chunks`), for
/// code blocks inside an existing scroll view. Highlighting runs off the main
/// thread.
struct HighlightedTextView: View {
    let text: String
    let language: SyntaxLanguage

    @State private var rendered: (text: String, chunks: [AttributedString])?

    var body: some View {
        Group {
            if let rendered, rendered.text == text {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rendered.chunks.indices, id: \.self) { index in
                        Text(rendered.chunks[index])
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                Text(text).foregroundStyle(.inkMuted).lineLimit(8)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .task(id: text) {
            let text = text, language = language
            let chunks = await Task.detached(priority: .userInitiated) {
                SyntaxHighlighter.highlightedChunks(text, language: language).map(SyntaxTheme.attributed)
            }.value
            rendered = (text, chunks)
        }
    }
}

/// Red strip listing a GraphQL response's `errors` (servers usually answer
/// 200 even when the operation failed). Parsed off the main thread.
struct GraphQLErrorsBanner: View {
    let data: Data?

    @State private var errors: [GraphQLResponseError] = []
    @State private var expanded = false

    var body: some View {
        Group {
            if !errors.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(errors.count == 1 ? "1 GraphQL error" : "\(errors.count) GraphQL errors")
                                .fontWeight(.semibold)
                            if !expanded {
                                Text(GraphQLPresentation.errorLine(errors[0]))
                                    .lineLimit(1).truncationMode(.tail)
                                    .foregroundStyle(.inkMuted)
                            }
                            Spacer()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if expanded {
                        ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                            Text(GraphQLPresentation.errorLine(error))
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.danger)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.danger.opacity(0.08))
            }
        }
        .task(id: data) {
            let data = data
            errors = await Task.detached(priority: .userInitiated) { GraphQL.responseErrors(data) }.value
        }
    }
}
