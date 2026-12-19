import Foundation
#if canImport(Security)
import Security
#endif

/// Loads/persists the per-install CA and manages its trust state on macOS
/// (M1.2). The private key lives in the login keychain and is never exported;
/// the public certificate is written to Application Support so it can be
/// installed and served to devices for setup (M1.4).
public final class CAManager: @unchecked Sendable {

    public enum TrustState: Equatable, Sendable {
        case notInstalled
        case installedNotTrusted
        case trusted
    }

    private let keychainAccount = "com.weaver.ca.privatekey"
    private let keychainService = "Weaver CA"

    public private(set) var authority: CertificateAuthority

    private let storageDirectory: URL

    public var certificatePEMURL: URL { storageDirectory.appendingPathComponent("weaver-ca.pem") }

    public init() throws {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Weaver", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageDirectory = dir

        if let loaded = try Self.loadFromDisk(directory: dir, keychainService: keychainService, keychainAccount: keychainAccount) {
            self.authority = loaded
        } else {
            let ca = try CertificateAuthority.generate()
            self.authority = ca
            try Self.persist(ca, directory: dir, keychainService: keychainService, keychainAccount: keychainAccount)
        }
        try? authority.certificatePEM().write(to: certificatePEMURL, atomically: true, encoding: .utf8)
    }

    /// Discard the current CA and generate a fresh one (M1.2 regenerate).
    public func regenerate() throws {
        deleteKeyFromKeychain()
        let ca = try CertificateAuthority.generate()
        self.authority = ca
        try Self.persist(ca, directory: storageDirectory, keychainService: keychainService, keychainAccount: keychainAccount)
        try authority.certificatePEM().write(to: certificatePEMURL, atomically: true, encoding: .utf8)
    }

    // MARK: - Persistence

    private static func loadFromDisk(directory: URL, keychainService: String, keychainAccount: String) throws -> CertificateAuthority? {
        let certURL = directory.appendingPathComponent("weaver-ca.pem")
        guard FileManager.default.fileExists(atPath: certURL.path),
              let certPEM = try? String(contentsOf: certURL, encoding: .utf8),
              let keyPEM = readKeyFromKeychain(service: keychainService, account: keychainAccount) else {
            return nil
        }
        return try? CertificateAuthority.load(certificatePEM: certPEM, privateKeyPEM: keyPEM)
    }

    private static func persist(_ ca: CertificateAuthority, directory: URL, keychainService: String, keychainAccount: String) throws {
        let certPEM = try ca.certificatePEM()
        let keyPEM = try ca.privateKeyPEM()
        try writeKeyToKeychain(keyPEM, service: keychainService, account: keychainAccount)
        try certPEM.write(to: directory.appendingPathComponent("weaver-ca.pem"), atomically: true, encoding: .utf8)
    }

    public enum KeychainError: Error, CustomStringConvertible {
        case writeFailed(OSStatus)

        public var description: String {
            switch self {
            case .writeFailed(let status):
                return "Couldn't save the certificate key to the keychain (\(status))"
            }
        }
    }

    // MARK: - Keychain (login) — CA private key

    private static func writeKeyToKeychain(_ pem: String, service: String, account: String) throws {
        #if canImport(Security)
        let data = Data(pem.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw KeychainError.writeFailed(status) }
        #endif
    }

    private static func readKeyFromKeychain(service: String, account: String) -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    private func deleteKeyFromKeychain() {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }

    // MARK: - System trust (macOS)

    #if os(macOS)
    /// Adds the CA to the login keychain and marks it trusted for SSL in the
    /// user trust domain. macOS shows its own confirmation dialog for the trust
    /// change; it refuses the change from a root shell with no UI, which is why
    /// `security add-trusted-cert` via `osascript … with administrator
    /// privileges` imported the certificate but left it untrusted.
    /// Returns true when the CA verifies as trusted afterwards.
    @discardableResult
    public func installAndTrust() throws -> Bool {
        let certificate = try secCertificate()
        let add = SecItemAdd([
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
        ] as CFDictionary, nil)
        guard add == errSecSuccess || add == errSecDuplicateItem else { return false }

        let settings: [[String: Any]] = [[
            kSecTrustSettingsPolicy as String: SecPolicyCreateSSL(true, nil),
            kSecTrustSettingsResult as String: SecTrustSettingsResult.trustRoot.rawValue,
        ]]
        guard SecTrustSettingsSetTrustSettings(certificate, .user, settings as CFArray) == errSecSuccess else {
            return false
        }
        return trustState() == .trusted
    }

    /// Removes trust and the certificate for every Weaver root CA in the login
    /// keychain, including ones left by earlier installs, and the copy older
    /// versions put in the System keychain (admin prompt). macOS confirms each
    /// trust removal. Returns true when the current CA is no longer trusted.
    @discardableResult
    public func uninstall() -> Bool {
        var certificates = installedCertificates()
        if let current = try? secCertificate() { certificates.append(current) }
        for certificate in certificates {
            var existing: CFArray?
            if SecTrustSettingsCopyTrustSettings(certificate, .user, &existing) == errSecSuccess {
                _ = SecTrustSettingsRemoveTrustSettings(certificate, .user)
            }
            SecItemDelete([
                kSecClass as String: kSecClassCertificate,
                kSecValueRef as String: certificate,
            ] as CFDictionary)
        }
        if hasLegacySystemCopy() {
            let script = """
            do shell script "security delete-certificate -c \\"Weaver Root CA\\" /Library/Keychains/System.keychain" with administrator privileges
            """
            _ = runOSAScript(script)
        }
        return trustState() != .trusted
    }

    private func installedCertificates() -> [SecCertificate] {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: "Weaver Root CA",
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
        ] as CFDictionary, &result)
        guard status == errSecSuccess else { return [] }
        return (result as? [SecCertificate]) ?? []
    }

    /// Asks the same question a TLS handshake does: mint a throwaway leaf and
    /// evaluate leaf → CA against the system trust store with an SSL policy.
    public func trustState() -> TrustState {
        let probeHost = "trust-probe.weaver.local"
        guard let leafDER = try? authority.leafDER(forHost: probeHost),
              let leaf = SecCertificateCreateWithData(nil, leafDER as CFData),
              let ca = try? secCertificate() else {
            return .notInstalled
        }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates([leaf, ca] as CFArray, SecPolicyCreateSSL(true, probeHost as CFString), &trust) == errSecSuccess,
              let trust else {
            return .notInstalled
        }
        if SecTrustEvaluateWithError(trust, nil) { return .trusted }
        return isInKeychain(ca) ? .installedNotTrusted : .notInstalled
    }

    private func secCertificate() throws -> SecCertificate {
        guard let certificate = SecCertificateCreateWithData(nil, try authority.certificateDER() as CFData) else {
            throw CocoaError(.coderInvalidValue)
        }
        return certificate
    }

    private func isInKeychain(_ certificate: SecCertificate) -> Bool {
        SecItemCopyMatching([
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
        ] as CFDictionary, nil) == errSecSuccess || hasLegacySystemCopy()
    }

    private func hasLegacySystemCopy() -> Bool {
        let found = shell("/usr/bin/security", ["find-certificate", "-c", "Weaver Root CA", "-a", "/Library/Keychains/System.keychain"])
        return found.status == 0 && found.output.contains("Weaver Root CA")
    }

    private func runOSAScript(_ script: String) -> Bool {
        shell("/usr/bin/osascript", ["-e", script]).status == 0
    }

    private func shell(_ launchPath: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, String(describing: error))
        }
    }
    #endif
}
