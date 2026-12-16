import SwiftUI
import WeaverCore

/// Display text for GraphQL operations, shared by both apps: the formatted
/// document, variables and extensions as pretty JSON, and a color per
/// operation type.
public enum GraphQLPresentation {

    /// Content type that makes `BodyRenderer` and the highlighter treat text
    /// as a GraphQL document.
    public static let documentContentType = "application/graphql"

    /// The operation's document, re-indented; nil for a persisted query sent
    /// without its document.
    public static func formattedQuery(_ operation: GraphQLOperation) -> String? {
        operation.query.map(GraphQL.format)
    }

    public static func variablesText(_ operation: GraphQLOperation) -> String? {
        guard let variables = operation.variables, variables.childCount > 0 else { return nil }
        return variables.prettyPrinted()
    }

    public static func extensionsText(_ operation: GraphQLOperation) -> String? {
        guard let extensions = operation.extensions, extensions.childCount > 0 else { return nil }
        return extensions.prettyPrinted()
    }

    /// "QUERY", "MUTATION", "SUBSCRIPTION", or "PERSISTED" when unknown.
    public static func kindLabel(_ operation: GraphQLOperation) -> String {
        operation.kind?.rawValue.uppercased() ?? "PERSISTED"
    }

    public static func kindColor(_ kind: GraphQLOperation.Kind?) -> Color {
        switch kind {
        case .query: return .info
        case .mutation: return .warning
        case .subscription: return .violet
        case nil: return .inkMuted
        }
    }

    /// Everything an operation carries as one copyable text: the document,
    /// then variables and extensions as JSON.
    public static func copyText(_ operation: GraphQLOperation) -> String {
        var parts: [String] = []
        if let query = formattedQuery(operation) { parts.append(query) }
        if let variables = variablesText(operation) { parts.append("# Variables\n" + variables) }
        if let extensions = extensionsText(operation) { parts.append("# Extensions\n" + extensions) }
        return parts.joined(separator: "\n\n")
    }

    /// One error as a line: "user.email: Not allowed (FORBIDDEN)".
    public static func errorLine(_ error: GraphQLResponseError) -> String {
        var line = error.path.map { "\($0): " } ?? ""
        line += error.message
        if let code = error.code { line += " (\(code))" }
        return line
    }
}
