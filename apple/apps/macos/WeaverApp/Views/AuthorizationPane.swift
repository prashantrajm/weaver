import SwiftUI
import WeaverCore
import InspectorKit

/// Auth tab: decoded JWT header and claims, Basic credentials, or the token.
struct AuthorizationPane: View {
    let info: AuthorizationInfo
    @State private var revealPassword = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label(info.schemeName, systemImage: "key.fill").font(.system(size: 12, weight: .semibold))
                    if case .bearerJWT(let jwt) = info {
                        if let algorithm = jwt.algorithm {
                            Text(algorithm).font(.system(size: 10, design: .monospaced)).foregroundStyle(.inkMuted)
                        }
                        if let expiry = jwt.expiresAt {
                            Text(AuthorizationDecoder.relativeExpiry(expiry))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .foregroundStyle(jwt.isExpired() ? .danger : .success)
                                .background((jwt.isExpired() ? Color.danger : .success).opacity(0.15), in: .capsule)
                        }
                    }
                }
                switch info {
                case .bearerJWT(let jwt):
                    date("Issued", jwt.issuedAt)
                    date("Not before", jwt.notBefore)
                    date("Expires", jwt.expiresAt)
                    json("Header", jwt.header)
                    json("Payload", jwt.payload)
                    field("Token", jwt.token)
                    Text("Decoded, not verified: the signature can't be checked without the issuer's key.")
                        .font(.system(size: 10)).foregroundStyle(.inkFaint)
                case .bearer(let token):
                    field("Token", token)
                case .basic(let username, let password):
                    field("Username", username)
                    HStack(alignment: .bottom) {
                        field("Password", revealPassword ? password : String(repeating: "•", count: min(password.count, 12)))
                        Button(revealPassword ? "Hide" : "Show") { revealPassword.toggle() }.buttonStyle(.pill)
                    }
                case .other(_, let credentials):
                    field("Credentials", credentials)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func date(_ label: String, _ date: Date?) -> some View {
        if let date {
            HStack {
                Text(label).foregroundStyle(.inkMuted).frame(width: 80, alignment: .leading)
                Text(date.formatted(date: .abbreviated, time: .standard)).monospacedDigit().textSelection(.enabled)
            }
            .font(.system(size: 11))
        }
    }

    private func json(_ label: String, _ value: JSONValue) -> some View {
        titled(label, Text(SyntaxTheme.attributed(
            SyntaxHighlighter.highlightedChunks(value.prettyPrinted(), language: .json,
                                                maxLines: .max, maxCharacters: .max).flatMap { $0 })))
    }

    private func field(_ label: String, _ value: String) -> some View { titled(label, Text(value)) }

    private func titled(_ label: String, _ text: Text) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.inkMuted)
            text.font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        }
    }
}
