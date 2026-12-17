import Foundation
import WeaverCore

/// Conditions a request must meet to be listed. Different conditions combine
/// with AND; choices within one (say GET and POST) with OR. Empty ones are off.
public struct FlowFilter: Equatable, Sendable {
    public enum Status: String, CaseIterable, Identifiable, Sendable {
        case informational = "1xx", success = "2xx", redirect = "3xx"
        case clientError = "4xx", serverError = "5xx"
        /// No usable response: a network error, a rejected certificate, or a
        /// gRPC call that failed (those are HTTP 200).
        case failed = "Failed"

        public var id: Self { self }

        func matches(_ flow: Flow) -> Bool {
            switch self {
            case .informational: return flow.statusCode.map { $0 / 100 == 1 } ?? false
            case .success: return flow.statusCode.map { $0 / 100 == 2 } ?? false
            case .redirect: return flow.statusCode.map { $0 / 100 == 3 } ?? false
            case .clientError: return flow.statusCode.map { $0 / 100 == 4 } ?? false
            case .serverError: return flow.statusCode.map { $0 / 100 == 5 } ?? false
            case .failed:
                // Bypassed and blocked flows carry their explanation in `error`.
                return (flow.error != nil && !flow.bypassed && !flow.blocked) || flow.tlsInterceptionFailed
                    || GRPCPresentation.failure(flow) != nil
            }
        }
    }

    /// Uppercase method names.
    public var methods: Set<String> = []
    public var statuses: Set<Status> = []
    /// Specific codes, in addition to `statuses`.
    public var statusCodes = StatusCodeList()
    /// Part of the response's `Content-Type`, such as "image/png".
    public var contentType = ""
    /// Response size in KB, as in the Size column (WebSocket: all payloads).
    public var minSizeKB = NumericBound()
    public var maxSizeKB = NumericBound()
    public var minDurationMS = NumericBound()
    public var maxDurationMS = NumericBound()

    public init() {}

    private var trimmedContentType: String { contentType.trimmingCharacters(in: .whitespaces) }
    private var filtersStatus: Bool { !statuses.isEmpty || !statusCodes.ranges.isEmpty }
    private var filtersSize: Bool { minSizeKB.value != nil || maxSizeKB.value != nil }
    private var filtersDuration: Bool { minDurationMS.value != nil || maxDurationMS.value != nil }

    /// How many conditions are on, for the button's badge.
    public var activeCount: Int {
        [!methods.isEmpty, filtersStatus, !trimmedContentType.isEmpty, filtersSize, filtersDuration].count { $0 }
    }

    public var isActive: Bool { activeCount > 0 }

    public func matches(_ flow: Flow) -> Bool {
        if !methods.isEmpty, !methods.contains(flow.method.uppercased()) { return false }
        if filtersStatus {
            let matchesCode = flow.statusCode.map(statusCodes.contains) ?? false
            if !matchesCode, !statuses.contains(where: { $0.matches(flow) }) { return false }
        }
        if !trimmedContentType.isEmpty,
           flow.contentType?.range(of: trimmedContentType, options: .caseInsensitive) == nil { return false }
        if filtersSize {
            // Without a response there's no size to compare.
            guard flow.statusCode != nil || flow.isWebSocket else { return false }
            let bytes = flow.isWebSocket ? flow.webSocketBytes.sent + flow.webSocketBytes.received : flow.responseSize
            if !Self.isWithin(Double(bytes) / 1024, minSizeKB, maxSizeKB) { return false }
        }
        if filtersDuration {
            guard let duration = flow.durationMS,
                  Self.isWithin(duration, minDurationMS, maxDurationMS) else { return false }
        }
        return true
    }

    private static func isWithin(_ value: Double, _ min: NumericBound, _ max: NumericBound) -> Bool {
        value >= (min.value ?? -.infinity) && value <= (max.value ?? .infinity)
    }

    private static let commonMethods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    /// Methods to offer: the usual ones, then any others captured or selected.
    public func methodChoices(in flows: [Flow]) -> [String] {
        let others = Set(flows.map { $0.method.uppercased() }).union(methods).subtracting(Self.commonMethods)
        return Self.commonMethods + others.sorted()
    }
}

/// A number as typed. Text that isn't a number leaves the bound off.
public struct NumericBound: Equatable, Sendable {
    public var text = "" { didSet { value = Self.parse(text) } }
    public private(set) var value: Double?

    public init(_ text: String = "") {
        self.text = text
        value = Self.parse(text)
    }

    public var isInvalid: Bool { value == nil && !text.trimmingCharacters(in: .whitespaces).isEmpty }

    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: locale.groupingSeparator ?? ",", with: "")
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard let value = Double(plain), value.isFinite, value >= 0 else { return nil }
        return value
    }
}

/// Status codes as typed: "401, 404, 500-599".
public struct StatusCodeList: Equatable, Sendable {
    public var text = "" { didSet { parse() } }
    public private(set) var ranges: [ClosedRange<Int>] = []
    /// Part of the text isn't a three-digit code or a range of them.
    public private(set) var isInvalid = false

    public init(_ text: String = "") {
        self.text = text
        parse()
    }

    public func contains(_ code: Int) -> Bool { ranges.contains { $0.contains(code) } }

    private mutating func parse() {
        let parts = text.split { $0 == "," || $0.isWhitespace }
        ranges = parts.compactMap { part in
            let codes = part.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            guard (1...2).contains(codes.count), codes.allSatisfy((100...999).contains),
                  let first = codes.first, let last = codes.last, first <= last else { return nil }
            return first...last
        }
        isInvalid = ranges.count != parts.count
    }
}
