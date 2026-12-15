import Foundation
import WeaverCore

/// A decoded `Authorization` header. JWTs are decoded, **not verified**: the
/// signature can't be checked without the issuer's key, and the UI says so.
public enum AuthorizationInfo: Equatable, Sendable {
    case bearerJWT(JWT)
    /// A bearer token that isn't a JWT (opaque).
    case bearer(token: String)
    case basic(username: String, password: String)
    /// Any other scheme, e.g. `Digest`, `AWS4-HMAC-SHA256`.
    case other(scheme: String, credentials: String)

    public struct JWT: Equatable, Sendable {
        public let token: String
        public let header: JSONValue
        public let payload: JSONValue
        /// `exp`, `iat`, `nbf` claims as dates, when present and numeric.
        public let expiresAt: Date?
        public let issuedAt: Date?
        public let notBefore: Date?

        /// The `alg` header, e.g. "HS256".
        public var algorithm: String? {
            if case .object(let members) = header,
               case .string(let alg)? = members.first(where: { $0.key == "alg" })?.value {
                return alg
            }
            return nil
        }

        public func isExpired(at now: Date = Date()) -> Bool {
            expiresAt.map { $0 <= now } ?? false
        }
    }

    public var schemeName: String {
        switch self {
        case .bearerJWT: return "Bearer (JWT)"
        case .bearer: return "Bearer"
        case .basic: return "Basic"
        case .other(let scheme, _): return scheme
        }
    }
}

public enum AuthorizationDecoder {

    /// The decoded credentials of a request, if it sent any.
    public static func decode(headers: [HTTPHeader]) -> AuthorizationInfo? {
        headers.first { ["authorization", "proxy-authorization"].contains($0.name.lowercased()) }
            .flatMap { decode($0.value) }
    }

    /// Decode an `Authorization` (or `Proxy-Authorization`) header value.
    public static func decode(_ headerValue: String) -> AuthorizationInfo? {
        let trimmed = headerValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
        let scheme = parts[0]
        let credentials = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

        switch scheme.lowercased() {
        case "bearer":
            if let jwt = decodeJWT(credentials) { return .bearerJWT(jwt) }
            return .bearer(token: credentials)
        case "basic":
            guard let data = Data(base64Encoded: credentials),
                  let decoded = String(data: data, encoding: .utf8) else {
                return .other(scheme: scheme, credentials: credentials)
            }
            let pair = decoded.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            return .basic(username: String(pair[0]), password: pair.count > 1 ? String(pair[1]) : "")
        default:
            // A raw JWT sent without a scheme still deserves decoding.
            if parts.count == 1, let jwt = decodeJWT(trimmed) { return .bearerJWT(jwt) }
            return .other(scheme: scheme, credentials: credentials)
        }
    }

    /// Decode a compact JWS (`header.payload.signature`, base64url). Returns
    /// nil unless both header and payload are JSON objects.
    public static func decodeJWT(_ token: String) -> AuthorizationInfo.JWT? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3,
              let headerData = base64URLDecode(segments[0]),
              let payloadData = base64URLDecode(segments[1]),
              let header = try? JSONValue.parse(headerData), case .object = header,
              let payload = try? JSONValue.parse(payloadData), case .object(let claims) = payload
        else { return nil }

        func date(_ name: String) -> Date? {
            guard case .number(let raw)? = claims.first(where: { $0.key == name })?.value,
                  let seconds = Double(raw) else { return nil }
            return Date(timeIntervalSince1970: seconds)
        }
        return .init(token: token, header: header, payload: payload,
                     expiresAt: date("exp"), issuedAt: date("iat"), notBefore: date("nbf"))
    }

    static func base64URLDecode<S: StringProtocol>(_ segment: S) -> Data? {
        var base64 = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }

    /// "expired 3 h ago" / "expires in 12 min", relative to `now`.
    public static func relativeExpiry(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: date, relativeTo: now)
        return date <= now ? "Expired \(relative)" : "Expires \(relative)"
    }
}
