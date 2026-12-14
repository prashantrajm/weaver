import XCTest
@testable import WeaverCore

final class GraphQLDetectionTests: XCTestCase {
    private let endpoint = URL(string: "https://api.example.com/graphql")!

    private func detect(_ body: String, url: URL? = nil, method: String = "POST",
                        contentType: String = "application/json") -> GraphQLRequest? {
        GraphQL.request(method: method, url: url ?? endpoint, contentType: contentType, body: Data(body.utf8))
    }

    func testNamedQueryWithVariablesKeepsOrder() throws {
        let request = try XCTUnwrap(detect(#"""
        {"operationName":"GetUser","query":"query GetUser($id: ID!) { user(id: $id) { name } }","variables":{"z":1,"a":"x"}}
        """#))
        XCTAssertFalse(request.isBatch)
        let op = try XCTUnwrap(request.operations.first)
        XCTAssertEqual(op.kind, .query)
        XCTAssertEqual(op.name, "GetUser")
        XCTAssertEqual(op.title, "query GetUser")
        guard case .object(let members)? = op.variables else { return XCTFail("variables") }
        XCTAssertEqual(members.map(\.key), ["z", "a"])
    }

    func testNameAndKindComeFromTheDocument() throws {
        let op = try XCTUnwrap(detect(##"{"query":"# leading comment\nmutation AddTodo { add { id } }"}"##)?.operations.first)
        XCTAssertEqual(op.kind, .mutation)
        XCTAssertEqual(op.name, "AddTodo")
    }

    func testOperationNamePicksAmongSeveralDefinitions() throws {
        let doc = "fragment F on User { id } query A { a } subscription B { b { ...F } }"
        let op = try XCTUnwrap(detect(#"{"query":"\#(doc)","operationName":"B"}"#)?.operations.first)
        XCTAssertEqual(op.kind, .subscription)
        XCTAssertEqual(op.name, "B")
    }

    func testAnonymousShorthandQuery() throws {
        let op = try XCTUnwrap(detect(#"{"query":"{ viewer { login } }"}"#)?.operations.first)
        XCTAssertEqual(op.kind, .query)
        XCTAssertNil(op.name)
        XCTAssertEqual(op.title, "query (anonymous)")
    }

    func testBatch() throws {
        let request = try XCTUnwrap(detect(#"[{"query":"query A { a }"},{"query":"mutation B { b }"}]"#))
        XCTAssertTrue(request.isBatch)
        XCTAssertEqual(request.operations.map(\.title), ["query A", "mutation B"])
        XCTAssertEqual(request.title, "query A +1")
    }

    func testAutomaticPersistedQueryWithoutDocument() throws {
        let op = try XCTUnwrap(detect(#"""
        {"operationName":"Feed","variables":{},"extensions":{"persistedQuery":{"version":1,"sha256Hash":"abc123"}}}
        """#)?.operations.first)
        XCTAssertNil(op.kind)
        XCTAssertNil(op.query)
        XCTAssertEqual(op.persistedQueryHash, "abc123")
        XCTAssertEqual(op.title, "persisted Feed")
    }

    func testGETQueryString() throws {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "query", value: "query Me { me { id } }"),
            .init(name: "variables", value: #"{"x":1}"#),
        ]
        let op = try XCTUnwrap(GraphQL.request(method: "GET", url: components.url!, contentType: nil, body: nil)?
            .operations.first)
        XCTAssertEqual(op.title, "query Me")
        XCTAssertEqual(op.variables, .object([.init(key: "x", value: .number("1"))]))
    }

    func testApplicationGraphQLBody() throws {
        let op = try XCTUnwrap(detect("mutation Logout { logout }", contentType: "application/graphql")?
            .operations.first)
        XCTAssertEqual(op.title, "mutation Logout")
    }

    func testNotGraphQL() {
        // A search API's "query" isn't a GraphQL document.
        XCTAssertNil(detect(#"{"query":"red shoes","page":2}"#, url: URL(string: "https://shop.example.com/search")!))
        XCTAssertNil(detect(#"{"name":"x"}"#))
        XCTAssertNil(detect("query=abc", contentType: "application/x-www-form-urlencoded"))
        XCTAssertNil(detect(#"{"query":"type User { id: ID }"}"#))   // SDL, not an operation
        XCTAssertNil(GraphQL.request(method: "GET", url: URL(string: "https://x.com/search?query=shoes")!,
                                     contentType: nil, body: nil))
    }

    func testFlowKindAndCachedRequest() {
        let flow = Flow(method: "POST", url: endpoint, scheme: "https", host: "api.example.com", path: "/graphql",
                        requestHeaders: [HTTPHeader(name: "Content-Type", value: "application/json")],
                        requestBody: Data(#"{"query":"query Q { a }"}"#.utf8), isTLS: true)
        flow.responseHeaders = [HTTPHeader(name: "Content-Type", value: "application/json")]
        XCTAssertEqual(flow.kind, .graphql)
        XCTAssertEqual(flow.graphQL?.title, "query Q")
        flow.requestBody = Data(#"{"a":1}"#.utf8)
        XCTAssertNil(flow.graphQL, "cache must follow a changed body")
        XCTAssertEqual(flow.kind, .json)
    }
}

final class GraphQLResponseTests: XCTestCase {
    func testErrorsWithPathAndCode() {
        let body = Data(#"""
        {"data":null,"errors":[{"message":"Not allowed","path":["user",0,"email"],"extensions":{"code":"FORBIDDEN"}},{"message":"Second"}]}
        """#.utf8)
        let errors = GraphQL.responseErrors(body)
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(errors[0], GraphQLResponseError(message: "Not allowed", path: "user.0.email", code: "FORBIDDEN"))
        XCTAssertEqual(errors[1].message, "Second")
    }

    func testNoErrors() {
        XCTAssertTrue(GraphQL.responseErrors(Data(#"{"data":{"a":1}}"#.utf8)).isEmpty)
        XCTAssertTrue(GraphQL.responseErrors(Data(#"{"data":{"a":1},"errors":[]}"#.utf8)).isEmpty)
        XCTAssertTrue(GraphQL.responseErrors(nil).isEmpty)
    }
}

final class GraphQLWebSocketTests: XCTestCase {
    func testSubscribeCarriesTheOperation() throws {
        let message = try XCTUnwrap(GraphQL.webSocketMessage(Data(#"""
        {"id":"1","type":"subscribe","payload":{"query":"subscription OnMessage { message { text } }"}}
        """#.utf8)))
        XCTAssertEqual(message.type, "subscribe")
        XCTAssertEqual(message.id, "1")
        XCTAssertEqual(message.operation?.title, "subscription OnMessage")
    }

    func testNextCarriesThePayload() throws {
        let message = try XCTUnwrap(GraphQL.webSocketMessage(Data(#"{"id":"1","type":"next","payload":{"data":{"a":1}}}"#.utf8)))
        XCTAssertEqual(message.type, "next")
        XCTAssertNil(message.operation)
        XCTAssertNotNil(message.payload?["data"])
    }

    func testOtherJSONIsNotGraphQL() {
        XCTAssertNil(GraphQL.webSocketMessage(Data(#"{"type":"chat","text":"hi"}"#.utf8)))
        XCTAssertNil(GraphQL.webSocketMessage(Data("hello".utf8)))
    }
}

final class GraphQLFormatterTests: XCTestCase {
    func testFormatsMinifiedQuery() {
        let doc = #"query GetUser($id: ID!, $n: Int = 10) @cached { user(id: $id) { id name: fullName friends(first: $n, filter: {active: true}) { ...UserBits ... on Admin { level } } avatar @include(if: true) } }"#
        XCTAssertEqual(GraphQL.format(doc), """
        query GetUser($id: ID!, $n: Int = 10) @cached {
          user(id: $id) {
            id
            name: fullName
            friends(first: $n, filter: { active: true }) {
              ...UserBits
              ... on Admin {
                level
              }
            }
            avatar @include(if: true)
          }
        }
        """)
    }

    func testSeparatesDefinitionsAndKeepsComments() {
        let doc = "# top\nquery A { a, b }\nfragment F on T { c }"
        XCTAssertEqual(GraphQL.format(doc), """
        # top
        query A {
          a
          b
        }

        fragment F on T {
          c
        }
        """)
    }

    func testTruncatedInputDoesNotCrash() {
        XCTAssertEqual(GraphQL.format("query A { user { na"), "query A {\n  user {\n    na")
        XCTAssertEqual(GraphQL.format("}}} {"), "}\n}\n} {")
    }
}
