import Foundation
import Compression

/// Header of a Rive (`.riv`) runtime file, read without the Rive runtime so
/// detection is cheap and testable.
///
/// A `.riv` file starts with the ASCII fingerprint `RIVE`, then three
/// LEB128 variable-length unsigned integers: major version, minor version and
/// file ID. Rive files are often served as `application/octet-stream`, so the
/// fingerprint, not the content type, decides what is a Rive file.
public struct RiveFileInfo: Equatable, Sendable {
    public let majorVersion: UInt64
    public let minorVersion: UInt64
    public let fileID: UInt64

    public var versionString: String { "\(majorVersion).\(minorVersion)" }

    static let fingerprint: [UInt8] = Array("RIVE".utf8)

    /// True when `data` begins with the `RIVE` fingerprint.
    public static func hasFingerprint(_ data: Data) -> Bool {
        data.count >= fingerprint.count && data.prefix(fingerprint.count).elementsEqual(fingerprint)
    }

    /// Parses the header, or returns nil when `data` isn't a Rive file.
    public init?(data: Data) {
        guard Self.hasFingerprint(data) else { return nil }
        var reader = VarUIntReader(bytes: data, offset: data.startIndex + Self.fingerprint.count)
        guard let major = reader.next(), let minor = reader.next(), let fileID = reader.next() else { return nil }
        majorVersion = major
        minorVersion = minor
        self.fileID = fileID
    }

    private struct VarUIntReader {
        let bytes: Data
        var offset: Data.Index

        mutating func next() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while offset < bytes.endIndex {
                let byte = bytes[offset]
                offset += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }
    }
}

/// Finds Rive files in captured bodies. Bodies are stored as the server sent
/// them, so a gzip-encoded `.riv` is unwrapped before checking.
public enum RiveDetector {
    /// Bodies larger than this are not inflated for preview.
    public static let maxInflatedSize = 64 * 1024 * 1024

    /// Cheap check: inflates at most a few bytes of a gzip body.
    public static func isRive(_ data: Data?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        if RiveFileInfo.hasFingerprint(data) { return true }
        guard Gzip.isGzip(data), let prefix = Gzip.inflate(data, limit: RiveFileInfo.fingerprint.count) else {
            return false
        }
        return RiveFileInfo.hasFingerprint(prefix)
    }

    /// The `.riv` bytes of a body (inflated if gzip-encoded), or nil when the
    /// body isn't a Rive file.
    public static func riveData(from data: Data?) -> Data? {
        guard let data, !data.isEmpty else { return nil }
        if RiveFileInfo.hasFingerprint(data) { return data }
        guard isRive(data), let inflated = Gzip.inflate(data, limit: maxInflatedSize),
              RiveFileInfo.hasFingerprint(inflated) else { return nil }
        return inflated
    }
}

/// Minimal gzip (RFC 1952) reader on top of the system Compression framework,
/// whose `COMPRESSION_ZLIB` decodes raw deflate (RFC 1951).
enum Gzip {
    static func isGzip(_ data: Data) -> Bool {
        data.count >= 18 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
            && data[data.startIndex + 2] == 0x08
    }

    /// Inflates the first member of a gzip stream, producing at most `limit`
    /// bytes. Stopping at `limit` returns that prefix; otherwise the whole
    /// member must decode and match the trailer's size, or the result is nil
    /// (corrupt, or truncated by the capture size limit).
    static func inflate(_ data: Data, limit: Int) -> Data? {
        guard isGzip(data), let start = deflateStart(data) else { return nil }
        let bytes = [UInt8](data[start...])
        guard !bytes.isEmpty, limit > 0 else { return nil }

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            return nil
        }
        defer { compression_stream_destroy(stream) }

        let chunkSize = min(64 * 1024, limit)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        return bytes.withUnsafeBufferPointer { input -> Data? in
            stream.pointee.src_ptr = input.baseAddress!
            stream.pointee.src_size = input.count
            while true {
                let wanted = min(chunkSize, limit - output.count)
                let status = buffer.withUnsafeMutableBufferPointer { out -> compression_status in
                    stream.pointee.dst_ptr = out.baseAddress!
                    stream.pointee.dst_size = wanted
                    return compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = wanted - stream.pointee.dst_size
                output.append(contentsOf: buffer[0..<produced])
                switch status {
                case COMPRESSION_STATUS_END:
                    if output.count >= limit { return output }
                    // ISIZE: uncompressed length mod 2^32, little-endian, the
                    // last 4 bytes of a (single-member) gzip body.
                    guard input.count >= 8 else { return nil }
                    let at = input.count - 4
                    let size = (0..<4).reduce(UInt32(0)) { $0 | UInt32(input[at + $1]) << (8 * UInt32($1)) }
                    return size == UInt32(truncatingIfNeeded: output.count) ? output : nil
                case COMPRESSION_STATUS_OK:
                    if output.count >= limit { return output }
                    // Out of input without reaching the end: truncated.
                    if produced == 0 && stream.pointee.src_size == 0 { return nil }
                default:
                    return output.count >= limit ? output : nil
                }
            }
        }
    }

    /// Offset of the deflate payload, skipping the header's optional fields.
    private static func deflateStart(_ data: Data) -> Data.Index? {
        let base = data.startIndex
        let flags = data[base + 3]
        var i = base + 10
        if flags & 0x04 != 0 {                               // FEXTRA
            guard i + 2 <= data.endIndex else { return nil }
            let length = Int(data[i]) | Int(data[i + 1]) << 8
            i += 2 + length
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {   // FNAME, FCOMMENT
            guard let zero = data[i...].firstIndex(of: 0) else { return nil }
            i = zero + 1
        }
        if flags & 0x02 != 0 { i += 2 }                      // FHCRC
        return i < data.endIndex ? i : nil
    }
}
