import Foundation

/// One message of a gRPC body.
public struct GRPCMessage: Equatable, Sendable {
    /// Bytes on the wire, without the 5-byte prefix.
    public let size: Int
    public let isCompressed: Bool
    /// The decoded message, or its bytes as a hex string when `isDecoded` is false.
    public let value: JSONValue
    public let isDecoded: Bool
}

/// A gRPC body split into its messages: one for a unary call, any number for
/// a streaming one.
public struct GRPCBody: Equatable, Sendable {
    public let messages: [GRPCMessage]
    /// False when the body ends inside a message (still streaming, or cut off
    /// at the capture size limit); that last message is left out.
    public let isComplete: Bool
    /// Trailers carried in the body, which is how gRPC-Web sends them.
    public let trailers: [HTTPHeader]
    /// Whether the messages are protobuf (keyed by field number) and not JSON.
    public let isProtobuf: Bool
    /// The messages as formatted JSON: the message itself when there is one,
    /// otherwise an array in stream order.
    public let json: Data
}

/// The outcome of a call. It travels in the trailers (or the headers, when
/// there was no reply), so HTTP is 200 even when the call failed.
public struct GRPCStatus: Equatable, Sendable {
    public let code: Int
    public let message: String?

    public var isOK: Bool { code == 0 }

    /// "NOT_FOUND", or "CODE 42" for one outside the spec.
    public var name: String {
        Self.names.indices.contains(code) ? Self.names[code] : "CODE \(code)"
    }

    private static let names = [
        "OK", "CANCELLED", "UNKNOWN", "INVALID_ARGUMENT", "DEADLINE_EXCEEDED", "NOT_FOUND",
        "ALREADY_EXISTS", "PERMISSION_DENIED", "RESOURCE_EXHAUSTED", "FAILED_PRECONDITION",
        "ABORTED", "OUT_OF_RANGE", "UNIMPLEMENTED", "INTERNAL", "UNAVAILABLE", "DATA_LOSS",
        "UNAUTHENTICATED",
    ]
}

/// Recognizes and decodes gRPC and gRPC-Web bodies.
public enum GRPC {

    /// Most decompressed bytes produced for one body.
    static let maxDecodedSize = ContentDecoding.maxDecodedSize

    /// `application/grpc`, `application/grpc+proto`, `application/grpc-web`, …
    public static func isGRPC(_ contentType: String?) -> Bool {
        guard let type = mediaType(contentType), type.hasPrefix("application/grpc") else { return false }
        let next = type.dropFirst("application/grpc".count).first
        return next == nil || next == "+" || next == "-"
    }

    /// Native gRPC, which runs on HTTP/2 only. gRPC-Web is ordinary HTTP.
    static func isNativeGRPC(_ contentType: String?) -> Bool {
        isGRPC(contentType) && !isWeb(contentType)
    }

    static func isWeb(_ contentType: String?) -> Bool {
        mediaType(contentType)?.hasPrefix("application/grpc-web") ?? false
    }

    private static func mediaType(_ contentType: String?) -> String? {
        contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Splits `body` into messages and decodes each one. Nil when it isn't a
    /// gRPC body or holds no bytes. `encoding` is the `grpc-encoding` header.
    public static func decode(_ body: Data?, contentType: String?, encoding: String?) -> GRPCBody? {
        guard let body, !body.isEmpty, isGRPC(contentType) else { return nil }
        let type = mediaType(contentType) ?? ""
        let isJSON = type.hasSuffix("+json")
        var rest = [UInt8](type.hasPrefix("application/grpc-web-text") ? base64(body) : body)[...]

        var messages: [GRPCMessage] = []
        var trailers: [HTTPHeader] = []
        var budget = maxDecodedSize
        var isComplete = true
        // Each message: 1 flag byte, 4-byte big-endian length, payload.
        while !rest.isEmpty {
            guard rest.count >= 5 else { isComplete = false; break }
            let prefix = Array(rest.prefix(5))
            let length = prefix[1...].reduce(0) { $0 << 8 | Int($1) }
            guard rest.count - 5 >= length else { isComplete = false; break }
            let payload = Data(rest.dropFirst(5).prefix(length))
            rest = rest.dropFirst(5 + length)

            let isCompressed = prefix[0] & 0x01 != 0
            var content: Data? = payload
            if isCompressed, !payload.isEmpty {
                content = budget > 0 ? ContentDecoding.decode(payload, contentEncoding: encoding)?.data : nil
                budget -= content?.count ?? 0
            }
            if prefix[0] & 0x80 != 0 {
                trailers += content.map(parseTrailers) ?? []
                continue
            }
            let value = content.flatMap { isJSON ? try? JSONValue.parse($0) : ProtobufWire.decode($0) }
            messages.append(GRPCMessage(size: length, isCompressed: isCompressed,
                                        value: value ?? .string(ProtobufWire.hex(payload)),
                                        isDecoded: value != nil))
        }

        let shown = messages.count == 1 ? messages[0].value : .array(messages.map(\.value))
        return GRPCBody(messages: messages, isComplete: isComplete, trailers: trailers,
                        isProtobuf: !isJSON, json: Data(shown.prettyPrinted().utf8))
    }

    /// The call's status from its trailers or headers; nil until it arrives.
    public static func status(in headers: [HTTPHeader]) -> GRPCStatus? {
        func value(_ name: String) -> String? { headers.first { $0.name.lowercased() == name }?.value }
        guard let code = value("grpc-status").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        let message = value("grpc-message").map { $0.removingPercentEncoding ?? $0 }
        return GRPCStatus(code: code, message: message?.isEmpty == true ? nil : message)
    }

    private static func parseTrailers(_ data: Data) -> [HTTPHeader] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return HTTPHeader(name: String(line[..<colon]),
                              value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
    }

    /// gRPC-Web-Text is base64, where each flushed chunk may be padded on its
    /// own, so it is decoded in groups of four characters.
    private static func base64(_ data: Data) -> Data {
        let characters = data.filter { ![0x0A, 0x0D, 0x20].contains($0) }
        var out = Data()
        var start = characters.startIndex
        while let padding = characters[start...].firstIndex(of: UInt8(ascii: "=")) {
            let end = start + (padding - start) / 4 * 4 + 4
            guard end <= characters.endIndex, let part = Data(base64Encoded: characters[start..<end]) else { return out }
            out.append(part)
            start = end
        }
        let whole = characters[start..<(start + (characters.endIndex - start) / 4 * 4)]
        out.append(Data(base64Encoded: whole) ?? Data())
        return out
    }
}
