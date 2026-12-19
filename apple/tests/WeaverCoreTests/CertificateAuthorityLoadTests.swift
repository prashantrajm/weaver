import XCTest
@testable import WeaverCore

final class CertificateAuthorityLoadTests: XCTestCase {
    func testLoadsMatchingPair() throws {
        let ca = try CertificateAuthority.generate()
        let loaded = try CertificateAuthority.load(certificatePEM: ca.certificatePEM(), privateKeyPEM: ca.privateKeyPEM())
        XCTAssertEqual(try loaded.certificateDER(), try ca.certificateDER())
    }

    func testRejectsKeyFromAnotherAuthority() throws {
        let ca = try CertificateAuthority.generate()
        let other = try CertificateAuthority.generate()
        XCTAssertThrowsError(try CertificateAuthority.load(certificatePEM: ca.certificatePEM(), privateKeyPEM: other.privateKeyPEM())) {
            XCTAssertEqual($0 as? CertificateAuthority.LoadError, .keyMismatch)
        }
    }
}
