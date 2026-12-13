import XCTest
@testable import InspectorKit
import WeaverCore

final class BodyDocumentTests: XCTestCase {
    func testRowsCarrySourceLineNumbers() {
        let doc = BodyDocument(text: "a\nb\n\nc", language: .plain)
        XCTAssertEqual(doc.rows.map(\.lineNumber), [1, 2, 3, 4])
        XCTAssertEqual(doc.rows.map(\.text), ["a", "b", "", "c"])
        XCTAssertEqual(doc.lineCount, 4)
    }

    func testLongLinesContinueWithoutANumber() {
        let long = String(repeating: "x", count: BodyDocument.maxRowCharacters * 2 + 5)
        let doc = BodyDocument(text: "start\n" + long + "\nend", language: .plain)
        XCTAssertEqual(doc.rows.map(\.lineNumber), [1, 2, nil, nil, 3])
        XCTAssertEqual(doc.rows[1...3].map(\.text).joined(), long)
        XCTAssertEqual(doc.lineCount, 3)
    }

    func testRowsAreHighlighted() {
        let doc = BodyDocument(text: "{\n  \"a\": 1\n}", language: .json)
        XCTAssertTrue(doc.rows[1].runs.contains { $0.kind == .key && $0.text == "\"a\"" })
        XCTAssertTrue(doc.rows[1].runs.contains { $0.kind == .number && $0.text == "1" })
    }

    func testSearchFindsEveryCaseInsensitiveMatch() {
        let doc = BodyDocument(text: "Token token\nnone\nTOKEN", language: .plain)
        XCTAssertEqual(doc.matches(of: "token"), [
            .init(row: 0, range: 0..<5), .init(row: 0, range: 6..<11), .init(row: 2, range: 0..<5),
        ])
        XCTAssertEqual(doc.matches(of: ""), [])
        XCTAssertEqual(doc.matches(of: "zzz"), [])
    }

    func testPreview() {
        let doc = BodyDocument(text: (1...20).map(String.init).joined(separator: "\n"), language: .plain)
        let preview = doc.preview(rows: 12)
        XCTAssertEqual(preview.rows.count, 12)
        XCTAssertTrue(preview.truncated)
        XCTAssertFalse(doc.preview(rows: 50).truncated)
    }
}

final class AuthorizationDecoderTests: XCTestCase {
    private func b64url(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func testDecodesBearerJWTWithClaimDates() throws {
        let token = [b64url(#"{"alg":"HS256","typ":"JWT"}"#),
                     b64url(#"{"sub":"42","iat":1700000000,"exp":1700003600}"#),
                     "sig"].joined(separator: ".")
        guard case .bearerJWT(let jwt)? = AuthorizationDecoder.decode("Bearer \(token)") else {
            return XCTFail("expected a JWT")
        }
        XCTAssertEqual(jwt.algorithm, "HS256")
        XCTAssertEqual(jwt.issuedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(jwt.expiresAt, Date(timeIntervalSince1970: 1_700_003_600))
        XCTAssertNil(jwt.notBefore)
        XCTAssertTrue(jwt.isExpired(at: Date(timeIntervalSince1970: 1_700_003_600)))
        XCTAssertFalse(jwt.isExpired(at: Date(timeIntervalSince1970: 1_700_000_001)))
        guard case .object(let claims) = jwt.payload else { return XCTFail("payload not an object") }
        XCTAssertEqual(claims.map(\.key), ["sub", "iat", "exp"])
    }

    func testOpaqueBearerToken() {
        XCTAssertEqual(AuthorizationDecoder.decode("Bearer abc.def"), .bearer(token: "abc.def"))
        XCTAssertEqual(AuthorizationDecoder.decode("bearer not-a-jwt"), .bearer(token: "not-a-jwt"))
    }

    func testBasicAuth() {
        let creds = Data("alice:s3cr:et".utf8).base64EncodedString()
        XCTAssertEqual(AuthorizationDecoder.decode("Basic \(creds)"), .basic(username: "alice", password: "s3cr:et"))
    }

    func testOtherSchemesAndEmpty() {
        XCTAssertEqual(AuthorizationDecoder.decode("Digest username=\"a\""),
                       .other(scheme: "Digest", credentials: "username=\"a\""))
        XCTAssertNil(AuthorizationDecoder.decode("  "))
    }
}

@MainActor
final class JSONTreeSearchTests: XCTestCase {
    private let sample = #"{"user":{"name":"Ada","email":"ada@example.com"},"items":[{"name":"pen"},{"name":"cup"}],"total":2}"#

    func testSearchKeepsMatchesAndTheirParents() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        model.searchText = "cup"
        XCTAssertEqual(model.rows.map(\.path), ["$.items", "$.items[1]", "$.items[1].name"])
        XCTAssertEqual(model.rows.map(\.isMatch), [false, false, true])
        XCTAssertTrue(model.rows.filter(\.isContainer).allSatisfy(\.isExpanded))
        XCTAssertEqual(model.matchCount, 1)
    }

    func testKeyMatchOnContainerShowsItsWholeSubtree() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        model.searchText = "USER"
        XCTAssertEqual(model.rows.map(\.path), ["$.user", "$.user.name", "$.user.email"])
        XCTAssertEqual(model.matchCount, 1)
    }

    func testMatchesKeysAndScalarValues() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        model.searchText = "name"
        XCTAssertEqual(model.matchCount, 3)
        model.searchText = "2"
        XCTAssertEqual(model.rows.map(\.path), ["$.total"])
    }

    func testClearingSearchRestoresTheTree() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        let full = model.rows.count
        model.searchText = "zzz"
        XCTAssertEqual(model.rows, [])
        XCTAssertEqual(model.matchCount, 0)
        model.searchText = ""
        XCTAssertEqual(model.rows.count, full)
    }
}

final class FlowSearchTests: XCTestCase {
    private func flow(_ path: String, status: Int, auth: String = "", body: String = "") -> Flow {
        let url = URL(string: "https://api.example.com\(path)")!
        let flow = Flow(method: "GET", url: url, scheme: "https", host: "api.example.com", path: url.path,
                        requestHeaders: auth.isEmpty ? [] : [HTTPHeader(name: "Authorization", value: auth)],
                        isTLS: true)
        flow.statusCode = status
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: "application/json")]
        flow.responseBody = body.isEmpty ? nil : Data(body.utf8)
        return flow
    }

    func testURLScopeMatchesPathMethodAndStatus() {
        let f = flow("/api/v3/users/self/status?q=caf%C3%A9", status: 404)
        XCTAssertTrue(FlowSearch.matches(f, query: "USERS/self", scope: .url))
        XCTAssertTrue(FlowSearch.matches(f, query: "get", scope: .url))
        XCTAssertTrue(FlowSearch.matches(f, query: "404", scope: .url))
        XCTAssertTrue(FlowSearch.matches(f, query: "café", scope: .url))
        XCTAssertFalse(FlowSearch.matches(f, query: "orders", scope: .url))
        XCTAssertTrue(FlowSearch.matches(f, query: "  ", scope: .url))
    }

    func testHeaderAndBodyScopes() {
        let f = flow("/a", status: 200, auth: "Bearer xyz", body: #"{"plan":"Pro"}"#)
        XCTAssertTrue(FlowSearch.matches(f, query: "bearer", scope: .headers))
        XCTAssertTrue(FlowSearch.matches(f, query: "content-type", scope: .headers))
        XCTAssertFalse(FlowSearch.matches(f, query: "plan", scope: .headers))
        XCTAssertTrue(FlowSearch.matches(f, query: "\"pro\"", scope: .body))
        XCTAssertFalse(FlowSearch.matches(f, query: "bearer", scope: .body))
        XCTAssertTrue(FlowSearch.matches(f, query: "bearer", scope: .all))
        XCTAssertTrue(FlowSearch.matches(f, query: "plan", scope: .all))
    }

    func testMatchingIDs() {
        let a = flow("/users", status: 200), b = flow("/orders", status: 200)
        XCTAssertEqual(FlowSearch.matchingIDs([a, b], query: "orders", scope: .url), [b.id])
    }
}
