#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Request-side GraphQL section: each operation's type and name, a preview
/// of its document and variables, and buttons into the full-screen viewer
/// (formatted, highlighted, searchable).
struct GraphQLRequestSection: View {
    let request: GraphQLRequest

    var body: some View {
        DetailSection("GraphQL", count: request.operations.count > 1 ? request.operations.count : nil) {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(request.operations.enumerated()), id: \.offset) { _, operation in
                    GraphQLOperationCard(operation: operation)
                }
            }
        }
    }
}

struct GraphQLOperationCard: View {
    let operation: GraphQLOperation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                GraphQLKindBadge(kind: operation.kind)
                Text(operation.name ?? "(anonymous)")
                    .font(.subheadline.weight(.semibold).monospaced())
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button("Copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = GraphQLPresentation.copyText(operation)
                }
                .labelStyle(.iconOnly)
                .font(.caption)
            }

            if let query = GraphQLPresentation.formattedQuery(operation) {
                CodePreview(title: "Query", text: query, contentType: GraphQLPresentation.documentContentType,
                            viewerTitle: operation.name ?? "Query")
            } else if let hash = operation.persistedQueryHash {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Persisted query").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("The app sent only this hash; the server looks the document up.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(hash).font(.caption2.monospaced()).textSelection(.enabled)
                }
            } else {
                Text("No document in the request (a stored or persisted query).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let variables = GraphQLPresentation.variablesText(operation) {
                CodePreview(title: "Variables", text: variables, contentType: "application/json",
                            viewerTitle: "Variables")
            }
            if let extensions = GraphQLPresentation.extensionsText(operation) {
                CodePreview(title: "Extensions", text: extensions, contentType: "application/json",
                            viewerTitle: "Extensions")
            }
        }
    }
}

/// QUERY / MUTATION / SUBSCRIPTION capsule.
struct GraphQLKindBadge: View {
    let kind: GraphQLOperation.Kind?

    var body: some View {
        let color = GraphQLPresentation.kindColor(kind)
        Text(kind?.rawValue.uppercased() ?? "PERSISTED")
            .font(.caption2.weight(.bold).monospaced())
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.14), in: .capsule)
    }
}

/// A titled, highlighted, line-numbered preview of some text, with a link
/// into the full-screen viewer when it's longer than the preview.
struct CodePreview: View {
    let title: String
    let text: String
    let contentType: String
    let viewerTitle: String

    static let previewRows = 10

    @State private var document: BodyDocument?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let document {
                let preview = document.preview(rows: Self.previewRows)
                BodyLinesView(rows: preview.rows, lineCount: document.lineCount)
                    .padding(.vertical, 8)
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
                NavigationLink {
                    BodyViewerScreen(title: viewerTitle, data: Data(text.utf8), contentType: contentType)
                } label: {
                    Label(preview.truncated ? "View all \(document.lineCount) lines" : "Open \(title)",
                          systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task(id: text) {
            let text = text, contentType = contentType
            document = await Task.detached(priority: .userInitiated) {
                BodyDocument(text: text, language: SyntaxLanguage.detect(contentType: contentType, text: text))
            }.value
        }
    }
}

/// Response-side list of a GraphQL response's `errors` (servers usually
/// answer 200 even when the operation failed). Hidden when there are none.
struct GraphQLErrorsSection: View {
    let data: Data?

    @State private var errors: [GraphQLResponseError] = []

    var body: some View {
        Group {
            if !errors.isEmpty {
                DetailSection("GraphQL Errors", count: errors.count) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(error.message)
                                    .font(.subheadline)
                                    .textSelection(.enabled)
                                if error.path != nil || error.code != nil {
                                    Text([error.path, error.code].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.red.opacity(0.1), in: .rect(cornerRadius: 10))
                        }
                    }
                }
            }
        }
        .task(id: data) {
            let data = data
            errors = await Task.detached(priority: .userInitiated) { GraphQL.responseErrors(data) }.value
        }
    }
}
#endif
