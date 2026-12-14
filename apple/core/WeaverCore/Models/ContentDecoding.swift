import Foundation
import Compression

/// A message body with its `Content-Encoding` removed, for display.
public struct DecodedBody: Equatable, Sendable {
    /// The decoded bytes.
    public let data: Data
    /// The encodings that were removed, as named in the header (or sniffed),
    /// in the order they were applied: `["gzip"]`.
    public let encodings: [String]
    /// False when the input ended early (cut off at the capture size limit)
    /// or `ContentDecoding.maxDecodedSize` was reached: `data` is then only
    /// the start of the body.
    public let isComplete: Bool
}

/// Removes HTTP content encodings so the inspector shows what a body means
/// rather than the compressed bytes on the wire.
///
/// The proxy deliberately relays bodies exactly as the server sent them
/// (`decompression = .disabled`), so captured bodies keep their encoding;
/// decoding happens only for display, search and export.
public enum ContentDecoding {

    /// Most decoded bytes produced for one body (guards against decompression
    /// bombs and keeps the viewer responsive).
    public static let maxDecodedSize = 32 * 1024 * 1024

    /// Encodings this platform can decode.
    public static let supported: Set<String> = ["gzip", "x-gzip", "deflate", "br"]

    /// `body` decoded per `contentEncoding` (`gzip`, `deflate`, `br`, or a
    /// comma-separated chain of them). Without a header, a body that starts
    /// with the gzip signature is decoded anyway — some APIs gzip a body
    /// themselves and label it `application/json`.
    ///
    /// Returns nil when there is nothing to decode, the encoding isn't
    /// supported (`zstd`), or the bytes don't decode (a body already decoded
    /// upstream, or not actually compressed).
    public static func decode(_ body: Data?, contentEncoding: String?) -> DecodedBody? {
        guard let body, !body.isEmpty else { return nil }
        let encodings = (contentEncoding ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && $0 != "identity" }

        if encodings.isEmpty {
            guard isGzip(body), let result = decode(body, encoding: "gzip") else { return nil }
            return DecodedBody(data: result.data, encodings: ["gzip"], isComplete: result.isComplete)
        }
        guard encodings.allSatisfy(supported.contains) else { return nil }

        // Encodings are listed in the order applied; undo them last first.
        var data = body
        var isComplete = true
        for encoding in encodings.reversed() {
            guard let result = decode(data, encoding: encoding) else { return nil }
            data = result.data
            isComplete = isComplete && result.isComplete
        }
        return DecodedBody(data: data, encodings: encodings, isComplete: isComplete)
    }

    /// The `Content-Encoding` header value, if any.
    public static func header(_ headers: [HTTPHeader]) -> String? {
        headers.first { $0.name.lowercased() == "content-encoding" }?.value
    }

    public static func isGzip(_ data: Data) -> Bool {
        data.count >= 18 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
            && data[data.startIndex + 2] == 0x08
    }

    // MARK: - Formats

    private static func decode(_ data: Data, encoding: String) -> (data: Data, isComplete: Bool)? {
        switch encoding {
        case "gzip", "x-gzip":
            guard isGzip(data), let start = gzipPayloadStart(data) else { return nil }
            return inflate(data[start...], algorithm: COMPRESSION_ZLIB)
        case "deflate":
            // Should be zlib-wrapped (RFC 1950), but some servers send raw
            // deflate; accept both.
            if hasZlibHeader(data) {
                return inflate(data.dropFirst(2), algorithm: COMPRESSION_ZLIB)
            }
            return inflate(data[...], algorithm: COMPRESSION_ZLIB)
        case "br":
            return inflate(data[...], algorithm: COMPRESSION_BROTLI)
        default:
            return nil
        }
    }

    private static func hasZlibHeader(_ data: Data) -> Bool {
        guard data.count >= 2 else { return false }
        let cmf = data[data.startIndex], flg = data[data.startIndex + 1]
        return cmf & 0x0F == 8 && (UInt16(cmf) << 8 | UInt16(flg)) % 31 == 0
    }

    /// Offset of the deflate data in a gzip member, past the optional fields.
    private static func gzipPayloadStart(_ data: Data) -> Data.Index? {
        let base = data.startIndex
        let flags = data[base + 3]
        var i = base + 10
        if flags & 0x04 != 0 {                                       // FEXTRA
            guard i + 2 <= data.endIndex else { return nil }
            i += 2 + (Int(data[i]) | Int(data[i + 1]) << 8)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {   // FNAME, FCOMMENT
            guard i < data.endIndex, let zero = data[i...].firstIndex(of: 0) else { return nil }
            i = zero + 1
        }
        if flags & 0x02 != 0 { i += 2 }                              // FHCRC
        return i < data.endIndex ? i : nil
    }

    /// Streams `input` through a decoder. A stream that runs out of input
    /// before its end still returns what it produced (a capture-truncated
    /// body), marked incomplete; input that produces nothing is rejected.
    private static func inflate(_ input: Data, algorithm: compression_algorithm) -> (data: Data, isComplete: Bool)? {
        let bytes = [UInt8](input)
        guard !bytes.isEmpty else { return nil }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(stream) }

        let chunk = 64 * 1024
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: chunk)
        return bytes.withUnsafeBufferPointer { source -> (Data, Bool)? in
            stream.pointee.src_ptr = source.baseAddress!
            stream.pointee.src_size = source.count
            while true {
                let wanted = min(chunk, maxDecodedSize - output.count)
                let status = buffer.withUnsafeMutableBufferPointer { out -> compression_status in
                    stream.pointee.dst_ptr = out.baseAddress!
                    stream.pointee.dst_size = wanted
                    return compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = wanted - stream.pointee.dst_size
                output.append(contentsOf: buffer[0..<produced])
                switch status {
                case COMPRESSION_STATUS_END:
                    return (output, true)
                case COMPRESSION_STATUS_OK:
                    if output.count >= maxDecodedSize { return (output, false) }
                    if produced == 0, stream.pointee.src_size == 0 {
                        return output.isEmpty ? nil : (output, false)   // input ended early
                    }
                default:
                    return output.isEmpty ? nil : (output, false)
                }
            }
        }
    }
}
