import SwiftUI
import WeaverCore

/// Display text for gRPC calls, shared by both apps.
public enum GRPCPresentation {

    /// Content type of `GRPCBody.json`, the readable form of a gRPC body.
    public static let readableContentType = "application/json"

    /// "3 messages · gzip · 1.2 KB", plus what's missing.
    public static func note(_ body: GRPCBody, size: Int) -> String {
        var parts = [body.messages.count == 1 ? "1 message" : "\(body.messages.count) messages"]
        if body.messages.contains(where: \.isCompressed) { parts.append("compressed") }
        parts.append(FlowPresentation.byteString(size))
        if !body.isComplete { parts.append("last message incomplete") }
        return parts.joined(separator: " · ")
    }

    /// Why the decoded body has numbers for keys; nil for a JSON codec.
    public static func schemaNote(_ body: GRPCBody) -> String? {
        guard body.isProtobuf, !body.messages.isEmpty else { return nil }
        var note = "Keys are protobuf field numbers. Names live in the app's .proto file and aren't sent, so some value types are a best guess."
        if body.messages.contains(where: { !$0.isDecoded }) {
            note += " Messages that couldn't be decoded are shown as hex."
        }
        return note
    }

    public static func statusColor(_ status: GRPCStatus) -> Color {
        status.isOK ? .success : .danger
    }

    /// The status to show in place of HTTP's: a failed call is still HTTP 200.
    public static func failure(_ flow: Flow) -> GRPCStatus? {
        flow.grpcStatus.flatMap { $0.isOK ? nil : $0 }
    }
}
