import SwiftUI
import WeaverCore
import InspectorKit

/// Split Request | Response detail pane with Header/Query/Body/Raw tabs and
/// content-aware pretty-printing (M1.3).
struct DetailPaneView: View {
    let flow: Flow?

    var body: some View {
        if let flow {
            VStack(spacing: 0) {
                summaryBar(flow)
                Divider()
                if flow.bypassed {
                    NoticeView(icon: "lock.open", tint: .secondary,
                               title: "Tunnelled \(flow.host) without decryption",
                               message: flow.error ?? "This host is on the bypass list, so its traffic passed through untouched — the app's own TLS is intact and no plaintext was captured.")
                } else if flow.tlsInterceptionFailed {
                    PinningExplanationView(flow: flow)
                } else if flow.isWebSocket {
                    HSplitView {
                        MessagePane(title: "Handshake",
                                    headers: flow.requestHeaders,
                                    bodyData: nil,
                                    url: flow.url,
                                    contentType: nil)
                            .frame(idealWidth: 280)
                        WebSocketInspectorView(flow: flow)
                    }
                } else {
                    HSplitView {
                        let graphQL = flow.graphQL
                        MessagePane(title: "Request",
                                    headers: flow.requestHeaders,
                                    bodyData: flow.displayRequestBody,
                                    url: flow.url,
                                    contentType: flow.requestContentType,
                                    decoding: flow.decodedRequestBody,
                                    encodedSize: flow.requestSize,
                                    graphQL: graphQL,
                                    grpc: flow.grpcRequest)
                        MessagePane(title: "Response",
                                    headers: flow.responseHeaders,
                                    bodyData: flow.displayResponseBody,
                                    url: flow.url,
                                    contentType: flow.contentType,
                                    decoding: flow.decodedResponseBody,
                                    encodedSize: flow.responseSize,
                                    showsGraphQLErrors: graphQL != nil,
                                    grpc: flow.grpcResponse,
                                    grpcStatus: flow.grpcStatus,
                                    trailers: flow.responseTrailers)
                    }
                }
            }
        } else {
            VStack {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 28)).foregroundStyle(.tertiary)
                Text("Select a request to inspect")
                    .foregroundStyle(.secondary).padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func summaryBar(_ flow: Flow) -> some View {
        HStack(spacing: 8) {
            Text(flow.method)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.2)))
            if let code = flow.statusCode {
                Text("\(code)").font(.system(size: 11, weight: .bold, design: .monospaced))
            }
            if let graphQL = flow.graphQL {
                GraphQLKindBadge(kind: graphQL.operations.first?.kind)
                Text(graphQL.operations.count > 1 ? graphQL.title : (graphQL.operations.first?.name ?? "(anonymous)"))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            Text(flow.url.absoluteString)
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
            CopyButton(text: { flow.url.absoluteString }, help: "Copy URL")
            Spacer()
            if let error = flow.error {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(1)
            }
            if !flow.bypassed {
                CopyAsMenu(flow: flow)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}

private struct MessagePane: View {
    let title: String
    let headers: [HTTPHeader]
    let bodyData: Data?
    let url: URL
    let contentType: String?
    /// Set when `bodyData` was decoded from a `Content-Encoding`.
    var decoding: DecodedBody? = nil
    /// Bytes on the wire, before decoding.
    var encodedSize = 0
    var graphQL: GraphQLRequest? = nil
    /// Show a GraphQL response's `errors` above the tabs.
    var showsGraphQLErrors = false
    /// The decoded messages of a gRPC body, shown in Body and Tree; Raw keeps
    /// the bytes.
    var grpc: GRPCBody? = nil
    var grpcStatus: GRPCStatus? = nil
    var trailers: [HTTPHeader] = []

    enum Tab: String, CaseIterable {
        case header = "Header", query = "Query", graphql = "GraphQL", body = "Body", tree = "Tree", raw = "Raw", preview = "Preview"
    }
    @State private var tab: Tab = .header

    private var queryItems: [(String, String)] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .map { ($0.name, $0.value ?? "") } ?? []
    }

    // GraphQL appears for GraphQL requests; Tree for JSON bodies; Preview
    // for an image or a Rive file.
    private var tabs: [Tab] {
        var t: [Tab] = [.header, .query]
        if graphQL != nil { t.append(.graphql) }
        t.append(.body)
        if BodyRenderer.looksLikeJSON(readableData, contentType: readableType) { t.append(.tree) }
        t.append(.raw)
        if isRive || (BodyRenderer.isImage(contentType) && !(bodyData?.isEmpty ?? true)) { t.append(.preview) }
        return t
    }

    private var readableData: Data? { grpc?.json ?? bodyData }
    private var readableType: String? { grpc == nil ? contentType : GRPCPresentation.readableContentType }

    private var activeTab: Tab { tabs.contains(tab) ? tab : .header }

    /// Cheap: checks the `RIVE` fingerprint, inflating a few bytes if gzipped.
    private var isRive: Bool { RiveDetector.isRive(bodyData) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if activeTab != .preview {
                    CopyButton(text: copyableText, help: "Copy \(activeTab.rawValue.lowercased())")
                }
                if let grpc {
                    Text(GRPCPresentation.note(grpc, size: encodedSize))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .help(GRPCPresentation.schemaNote(grpc) ?? "")
                } else if let decoding {
                    Text(FlowPresentation.decodingNote(decoding, encodedSize: encodedSize))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .help("Shown decoded. The proxy relays the body to the app exactly as the server sent it.")
                }
                Spacer()
                Picker("", selection: $tab) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 400)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            if let grpcStatus {
                GRPCStatusBanner(status: grpcStatus)
            }
            if showsGraphQLErrors {
                GraphQLErrorsBanner(data: bodyData)
            }
            content
        }
        .frame(minWidth: 260)
    }

    @ViewBuilder
    private var content: some View {
        switch activeTab {
        case .header:
            KeyValueList(pairs: headers.map { ($0.name, $0.value) },
                         trailers: trailers.map { ($0.name, $0.value) })
        case .query:
            KeyValueList(pairs: queryItems)
        case .graphql:
            GraphQLOperationsView(operations: graphQL?.operations ?? [])
        case .body:
            VStack(spacing: 0) {
                if let note = grpc.flatMap(GRPCPresentation.schemaNote) {
                    Text(note)
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                    Divider()
                }
                BodyView(data: readableData, contentType: readableType, raw: false)
            }
        case .tree:
            JSONTreeView(data: readableData)
        case .raw:
            BodyView(data: bodyData, contentType: contentType, raw: true)
        case .preview:
            if isRive {
                RivePreviewPane(data: bodyData)
            } else {
                ImagePreviewView(data: bodyData)
            }
        }
    }

    /// Beautified text of the current tab, for the copy button.
    private func copyableText() -> String {
        switch activeTab {
        case .header:
            return (headers + trailers).map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        case .query:
            return queryItems.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        case .graphql:
            return (graphQL?.operations ?? []).map(GraphQLPresentation.copyText).joined(separator: "\n\n")
        case .body, .tree:
            guard let d = readableData, !d.isEmpty else { return "" }
            return BodyRenderer.text(d, contentType: readableType, raw: false)
        case .raw:
            guard let d = bodyData, !d.isEmpty else { return "" }
            return BodyRenderer.text(d, contentType: contentType, raw: true)
        case .preview:
            return ""
        }
    }
}

private struct KeyValueList: View {
    let pairs: [(String, String)]
    var trailers: [(String, String)] = []

    var body: some View {
        if pairs.isEmpty, trailers.isEmpty {
            EmptyPane(text: "None")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    rows(pairs)
                    if !trailers.isEmpty {
                        Text("Trailers")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                        rows(trailers)
                    }
                }
            }
        }
    }

    private func rows(_ pairs: [(String, String)]) -> some View {
        ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
            HStack(alignment: .top, spacing: 8) {
                Text(pair.0)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 160, alignment: .leading)
                Text(pair.1)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 3)
            Divider().opacity(0.4)
        }
    }
}

/// Shown when the client rejected our certificate — explains why there's no
/// decrypted content and what the user can do.
private struct PinningExplanationView: View {
    let flow: Flow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 20)).foregroundStyle(.orange)
                Text("Couldn't decrypt \(flow.host)")
                    .font(.system(size: 14, weight: .semibold))
            }

            Text(flow.error ?? "The TLS handshake with the client failed.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Most likely one of:").font(.system(size: 12, weight: .medium))
                bullet("The app pins its certificate and rejects any CA it doesn't ship with. This is expected for banking and hardened apps and can't be bypassed here.")
                bullet("Our CA isn't installed and trusted on the device yet. Install the CA certificate and enable full trust, then retry.")
            }

            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Simple centered notice for flows with no decrypted content to show.
private struct NoticeView: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(tint)
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct EmptyPane: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.tertiary).font(.caption)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
