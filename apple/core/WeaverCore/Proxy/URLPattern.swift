import Foundation

/// A URL pattern for rules: `*` stands for any run of characters. Without a
/// scheme it matches both http and https; without a `?` the query is ignored.
/// Matching ignores case.
public enum URLPattern {
    /// `method` nil or empty matches any method.
    public static func matches(_ pattern: String, method: String?, request: (method: String, url: URL)) -> Bool {
        if let method, !method.isEmpty, method.uppercased() != request.method.uppercased() { return false }
        var pattern = pattern.trimmingCharacters(in: .whitespaces).lowercased()
        guard !pattern.isEmpty else { return false }
        var target = request.url.absoluteString.lowercased()
        if let fragment = target.firstIndex(of: "#") { target = String(target[..<fragment]) }
        if !pattern.contains("://"), let scheme = target.range(of: "://") {
            target = String(target[scheme.upperBound...])
        }
        if !pattern.contains("?"), let query = target.firstIndex(of: "?") {
            target = String(target[..<query])
        }
        // `example.com` means its root, as a browser would read it.
        let afterScheme = pattern.range(of: "://").map { pattern[$0.upperBound...] } ?? pattern[...]
        if !afterScheme.contains("/"), !afterScheme.contains("*") { pattern += "/" }
        return glob(Array(pattern.utf8), Array(target.utf8))
    }

    /// `*` matches any run of bytes, everything else matches itself.
    static func glob(_ pattern: [UInt8], _ text: [UInt8]) -> Bool {
        let star = UInt8(ascii: "*")
        var p = 0, t = 0
        var lastStar = -1, resume = 0
        while t < text.count {
            if p < pattern.count, pattern[p] != star, pattern[p] == text[t] {
                p += 1; t += 1
            } else if p < pattern.count, pattern[p] == star {
                lastStar = p; resume = t; p += 1
            } else if lastStar >= 0 {
                p = lastStar + 1; resume += 1; t = resume
            } else {
                return false
            }
        }
        while p < pattern.count, pattern[p] == star { p += 1 }
        return p == pattern.count
    }
}
