import XCTest
@testable import InspectorKit
import WeaverCore

final class JSONValueTests: XCTestCase {
    func testKeepsKeyOrderAndExactNumbers() throws {
        let value = try JSONValue.parse(#"{"zeta":1,"alpha":12.50,"big":9007199254740993,"e":-1.5E+3}"#)
        guard case .object(let members) = value else { return XCTFail("not an object") }
        XCTAssertEqual(members.map(\.key), ["zeta", "alpha", "big", "e"])
        XCTAssertEqual(members.map(\.value), [.number("1"), .number("12.50"),
                                              .number("9007199254740993"), .number("-1.5E+3")])
    }

    func testStringEscapesAndUnicode() throws {
        let value = try JSONValue.parse(#"["a\"b\\c\/d\n", "é", "😀", "日本"]"#)
        XCTAssertEqual(value, .array([.string("a\"b\\c/d\n"), .string("é"), .string("😀"), .string("日本")]))
    }

    func testScalarsAndEmptyContainers() throws {
        XCTAssertEqual(try JSONValue.parse("true"), .bool(true))
        XCTAssertEqual(try JSONValue.parse(" null "), .null)
        XCTAssertEqual(try JSONValue.parse(#"{"a":{},"b":[]}"#),
                       .object([.init(key: "a", value: .object([])), .init(key: "b", value: .array([]))]))
    }

    func testRejectsInvalidAndTruncatedInput() {
        for bad in [#"{"a":1"#, #"{"a" 1}"#, "[1,]", "01", "tru", #""unterminated"#, "{} extra", ""] {
            XCTAssertThrowsError(try JSONValue.parse(bad), bad)
        }
    }

    func testRejectsExcessiveNesting() {
        let deep = String(repeating: "[", count: JSONValue.maxDepth + 1)
            + String(repeating: "]", count: JSONValue.maxDepth + 1)
        XCTAssertThrowsError(try JSONValue.parse(deep))
    }

    func testPrettyPrintRoundTripsAndKeepsOrder() throws {
        let source = #"{"b":[1,{"x":null}],"a":"q\"uote","c":{}}"#
        let value = try JSONValue.parse(source)
        let pretty = value.prettyPrinted()
        XCTAssertEqual(pretty, """
        {
          "b": [
            1,
            {
              "x": null
            }
          ],
          "a": "q\\"uote",
          "c": {}
        }
        """)
        XCTAssertEqual(try JSONValue.parse(pretty), value)
        XCTAssertEqual(value.compact(), source)
    }

    func testBodyRendererPrettyPrintKeepsServerOrder() {
        let data = Data(#"{"z":1,"a":2}"#.utf8)
        XCTAssertEqual(BodyRenderer.text(data, contentType: "application/json", raw: false),
                       "{\n  \"z\": 1,\n  \"a\": 2\n}")
    }

    func testLooksLikeJSON() {
        XCTAssertTrue(BodyRenderer.looksLikeJSON(Data("  [1]".utf8), contentType: "text/plain"))
        XCTAssertTrue(BodyRenderer.looksLikeJSON(Data("x".utf8), contentType: "application/problem+json"))
        XCTAssertFalse(BodyRenderer.looksLikeJSON(Data("<html>".utf8), contentType: "text/html"))
        XCTAssertFalse(BodyRenderer.looksLikeJSON(nil, contentType: "application/json"))
    }
}

final class SyntaxHighlighterTests: XCTestCase {
    private func kinds(_ text: String, _ language: SyntaxLanguage) -> [(String, TokenKind)] {
        SyntaxHighlighter.tokenize(text, language: language).map { (String(text[$0.range]), $0.kind) }
    }

    func testJSONTokensDistinguishKeysFromValues() {
        let tokens = kinds(#"{"id": 7, "name": "a:b", "ok": true, "n": null}"#, .json)
        let kinds = tokens.filter { $0.1 != .punctuation }.map { "\($0.0)=\($0.1)" }
        XCTAssertEqual(kinds, [#""id"=key"#, "7=number", #""name"=key"#, #""a:b"=string"#,
                               #""ok"=key"#, "true=keyword", #""n"=key"#, "null=keyword"])
    }

    func testMarkupTokens() {
        let tokens = kinds(#"<a href="x">hi<!-- c --></a>"#, .markup)
        XCTAssertEqual(tokens.map { "\($0.0)=\($0.1)" },
                       ["<a=tag", "href=attribute", #""x"=string"#, ">=tag", "<!-- c -->=comment", "</a=tag", ">=tag"])
    }

    func testFormTokens() {
        XCTAssertEqual(kinds("a=1&b=x%20y", .form).map { "\($0.0)=\($0.1)" },
                       ["a=key", "==punctuation", "1=string", "&=punctuation", "b=key", "==punctuation", "x%20y=string"])
    }

    func testCodeTokens() {
        let tokens = kinds("const x = 'hi'; // note\nreturn 42", .code)
        XCTAssertEqual(tokens.map { "\($0.0)=\($0.1)" },
                       ["const=keyword", "'hi'=string", "// note=comment", "return=keyword", "42=number"])
    }

    func testHighlightedChunksRebuildTheTextExactly() throws {
        let items = (0..<200).map { ["id": $0, "name": "Item \($0)", "ok": $0 % 2 == 0] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: ["data": items])
        let text = BodyRenderer.text(data, contentType: "application/json", raw: false)
        let chunks = SyntaxHighlighter.highlightedChunks(text, language: .json)
        XCTAssertEqual(chunks.count, BodyRenderer.chunks(text).count)
        XCTAssertEqual(chunks.map { $0.map(\.text).joined() }, BodyRenderer.chunks(text))
        XCTAssertTrue(chunks.joined().contains { $0.kind == .key && $0.text == "\"name\"" })
    }

    func testTruncatedJSONStillHighlights() {
        let text = #"{"a": "unterminated"#
        let runs = SyntaxHighlighter.highlightedChunks(text, language: .json).joined()
        XCTAssertEqual(runs.map(\.text).joined(), text)
    }

    func testLanguageDetection() {
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "application/json; charset=utf-8", text: ""), .json)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "text/html", text: ""), .markup)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "application/x-www-form-urlencoded", text: ""), .form)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "text/css", text: ""), .code)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: nil, text: "  [1]"), .json)
        XCTAssertEqual(SyntaxLanguage.detect(contentType: "text/plain", text: "hello"), .plain)
    }
}

@MainActor
final class JSONTreeViewModelTests: XCTestCase {
    private let sample = #"{"data":[{"id":1,"tags":["a"]},{"id":2}],"e-mail":"x","page":1}"#

    func testRowsStartFullyExpandedWithPaths() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        XCTAssertEqual(model.rows.map(\.path), [
            "$.data", "$.data[0]", "$.data[0].id", "$.data[0].tags", "$.data[0].tags[0]",
            "$.data[1]", "$.data[1].id", #"$["e-mail"]"#, "$.page",
        ])
        XCTAssertEqual(model.rows.map(\.depth), [0, 1, 2, 2, 3, 1, 2, 0, 0])
        XCTAssertEqual(model.rows.first?.summary, "[2 items]")
    }

    func testToggleCollapsesAndExpandsOneContainer() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        let first = try XCTUnwrap(model.rows.first { $0.path == "$.data[0]" })
        model.toggle(first)
        XCTAssertEqual(model.rows.map(\.path), ["$.data", "$.data[0]", "$.data[1]", "$.data[1].id", #"$["e-mail"]"#, "$.page"])
        XCTAssertEqual(model.rows[1].isExpanded, false)
        model.toggle(model.rows[1])
        XCTAssertEqual(model.rows.count, 9)
    }

    func testCollapseAllAndExpandAll() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        model.collapseAll()
        XCTAssertEqual(model.rows.map(\.path), ["$.data", #"$["e-mail"]"#, "$.page"])
        model.expandAll()
        XCTAssertEqual(model.rows.count, 9)
    }

    func testLargeDocumentsStartAsAnOverview() throws {
        let items = (0..<600).map { #"{"id":\#($0),"tags":["a","b"]}"# }.joined(separator: ",")
        let model = JSONTreeViewModel(root: try JSONValue.parse("{\"data\":[\(items)]}"))
        // data + its 600 elements, each collapsed.
        XCTAssertEqual(model.rows.count, 601)
        XCTAssertTrue(model.rows.dropFirst().allSatisfy { !$0.isExpanded })
    }

    func testCopyText() throws {
        let model = JSONTreeViewModel(root: try JSONValue.parse(sample))
        let email = try XCTUnwrap(model.rows.first { $0.label == "e-mail" })
        XCTAssertEqual(model.copyText(for: email), "x")
        let tags = try XCTUnwrap(model.rows.first { $0.path == "$.data[0].tags" })
        XCTAssertEqual(model.copyText(for: tags), "[\n  \"a\"\n]")
    }
}
