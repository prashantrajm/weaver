import Foundation

/// Reads protobuf bytes without their `.proto` schema.
///
/// The wire format carries field numbers and a coarse wire type, but no names
/// or exact types, so the result is keyed by field number and some values are
/// a best guess: a length-delimited field may be a string, a nested message or
/// raw bytes, and a fixed-width one an integer or a float.
public enum ProtobufWire {

    /// Deepest nesting followed; anything deeper is shown as bytes.
    static let maxDepth = 48

    /// The message as a JSON object keyed by field number, in wire order. A
    /// field that occurs more than once becomes an array. Nil when the bytes
    /// aren't a well-formed message.
    public static func decode(_ data: Data) -> JSONValue? {
        message([UInt8](data)[...], depth: 0)
    }

    /// `0x`-prefixed hex, for values that can't be interpreted.
    public static func hex(_ bytes: some Sequence<UInt8>) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = Array("0x".utf8)
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - Wire format

    private enum Payload {
        case varint(UInt64)
        case fixed64(UInt64)
        case fixed32(UInt32)
        case bytes(ArraySlice<UInt8>)
    }

    private static func message(_ bytes: ArraySlice<UInt8>, depth: Int) -> JSONValue? {
        guard depth < maxDepth, let fields = fields(bytes) else { return nil }
        return object(fields, depth: depth)
    }

    private static func object(_ fields: [(number: UInt64, payload: Payload)], depth: Int) -> JSONValue {
        var order: [UInt64] = []
        var values: [UInt64: [JSONValue]] = [:]
        for field in fields {
            if values[field.number] == nil { order.append(field.number) }
            values[field.number, default: []].append(value(field.payload, depth: depth))
        }
        return .object(order.map { number in
            let all = values[number] ?? []
            return .init(key: String(number), value: all.count == 1 ? all[0] : .array(all))
        })
    }

    private static func fields(_ bytes: ArraySlice<UInt8>) -> [(number: UInt64, payload: Payload)]? {
        var rest = bytes
        var result: [(number: UInt64, payload: Payload)] = []
        while !rest.isEmpty {
            guard let tag = varint(&rest) else { return nil }
            let number = tag >> 3
            guard (1...536_870_911).contains(number) else { return nil }
            let payload: Payload
            switch tag & 7 {
            case 0:
                guard let value = varint(&rest) else { return nil }
                payload = .varint(value)
            case 1:
                guard let value = littleEndian(&rest, count: 8) else { return nil }
                payload = .fixed64(value)
            case 2:
                guard let length = varint(&rest), length <= UInt64(rest.count) else { return nil }
                payload = .bytes(rest.prefix(Int(length)))
                rest = rest.dropFirst(Int(length))
            case 5:
                guard let value = littleEndian(&rest, count: 4) else { return nil }
                payload = .fixed32(UInt32(value))
            default:
                return nil   // groups (3, 4) are long deprecated; 6 and 7 don't exist
            }
            result.append((number, payload))
        }
        return result
    }

    private static func varint(_ bytes: inout ArraySlice<UInt8>) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while let byte = bytes.popFirst() {
            if shift == 63, byte > 1 { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }

    private static func littleEndian(_ bytes: inout ArraySlice<UInt8>, count: Int) -> UInt64? {
        guard bytes.count >= count else { return nil }
        let value = bytes.prefix(count).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        bytes = bytes.dropFirst(count)
        return value
    }

    // MARK: - Guessing types

    private static func value(_ payload: Payload, depth: Int) -> JSONValue {
        switch payload {
        case .varint(let raw):
            // Negative int32/int64 values are sent as their 64-bit two's
            // complement; a real unsigned value that large is far rarer.
            return .number(String(Int64(bitPattern: raw)))
        case .fixed64(let raw):
            let double = Double(bitPattern: raw)
            return .number(isPlausible(double) ? "\(double)" : String(Int64(bitPattern: raw)))
        case .fixed32(let raw):
            let float = Float(bitPattern: raw)
            return .number(isPlausible(Double(float)) ? "\(float)" : String(Int32(bitPattern: raw)))
        case .bytes(let bytes):
            return lengthDelimited(bytes, depth: depth)
        }
    }

    /// Integers read as floating point come out denormal or astronomically
    /// large, so a value of ordinary magnitude was almost certainly a float.
    private static func isPlausible(_ value: Double) -> Bool {
        value.isFinite && (1e-9...1e15).contains(abs(value))
    }

    private static func lengthDelimited(_ bytes: ArraySlice<UInt8>, depth: Int) -> JSONValue {
        if bytes.isEmpty { return .string("") }
        let text = printableText(bytes)
        if depth + 1 < maxDepth, let fields = fields(bytes) {
            // Short words can parse as a message by accident ("he", "Maria"),
            // so text wins, unless every field is length-delimited: then the
            // embedded lengths all had to match, which text doesn't do.
            let isMessage = text == nil || fields.allSatisfy {
                if case .bytes = $0.payload { return true } else { return false }
            }
            if isMessage { return object(fields, depth: depth + 1) }
        }
        return .string(text ?? hex(bytes))
    }

    private static func printableText(_ bytes: ArraySlice<UInt8>) -> String? {
        let hasControl = bytes.contains { ($0 < 0x20 && ![0x09, 0x0A, 0x0D].contains($0)) || $0 == 0x7F }
        return hasControl ? nil : String(bytes: bytes, encoding: .utf8)
    }
}
