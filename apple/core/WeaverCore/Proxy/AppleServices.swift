import Foundation

/// Domains used by Apple's system services (Spotlight, iTunes, iCloud, …).
/// Most only accept Apple's own certificates, so intercepting them breaks the
/// service and shows nothing.
public enum AppleServices {
    public static let domains = [
        "apple.com", "icloud.com", "icloud-content.com", "mzstatic.com",
        "itunes.com", "cdn-apple.com", "apple-dns.net",
    ]

    /// Entries for a system proxy's exception list, where `*.apple.com` does
    /// not cover `apple.com` itself.
    public static let proxyExceptions = domains.flatMap { [$0, "*.\($0)"] }

    public static func contains(_ host: String) -> Bool {
        let host = host.lowercased()
        return domains.contains { HostFilter.matches(pattern: "*.\($0)", host: host) }
    }
}
