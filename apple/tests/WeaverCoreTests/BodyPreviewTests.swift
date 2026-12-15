import XCTest
import WebKit
import AVFoundation
import WeaverCore
@testable import InspectorKit

@MainActor
final class BodyPreviewTests: XCTestCase {

    // MARK: - Cookies and forms

    func testCookies() {
        let sent = MessageCookie.cookies(in: [.init(name: "cookie", value: "a=1; b=x=y"), .init(name: "Cookie", value: "c")])
        XCTAssertEqual(sent.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(sent.map(\.value), ["1", "x=y", ""])
        let set = MessageCookie.cookies(in: [
            .init(name: "Set-Cookie", value: "sid=abc; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly"),
        ])
        XCTAssertEqual(set.first?.value, "abc")
        XCTAssertEqual(set.first?.attributes, ["Path=/", "Expires=Wed, 21 Oct 2026 07:28:00 GMT", "HttpOnly"])
    }

    func testURLEncodedForm() {
        let fields = FormField.fields(Data("q=a+b%26c&empty=&flag".utf8), contentType: "application/x-www-form-urlencoded")
        XCTAssertEqual(fields?.map(\.name), ["q", "empty", "flag"])
        XCTAssertEqual(fields?.map(\.value), ["a b&c", "", ""])
        XCTAssertNil(FormField.fields(Data("{}".utf8), contentType: "application/json"))
    }

    func testMultipartForm() {
        var body = Data("--X;Y\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\nHi\r\nthere\r\n".utf8)
        body += Data("--X;Y\r\nContent-Disposition: form-data; name=\"pic\"; filename=\"a;b.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        body += Data([0xFF, 0xD8, 0x0D, 0x0A, 0x00])
        let type = "multipart/form-data; boundary=\"X;Y\""
        let closed = FormField.fields(body + Data("\r\n--X;Y--\r\n".utf8), contentType: type)
        XCTAssertEqual(closed, [FormField(name: "title", value: "Hi\r\nthere", isFile: false),
                                FormField(name: "pic", value: "a;b.jpg · image/jpeg · 5 B", isFile: true)])
        XCTAssertEqual(FormField.fields(body, contentType: type), closed, "a body cut off mid-file still parses")
    }

    // MARK: - XML tree

    private let xml = """
        <?xml version="1.0"?>
        <rss version="2"><channel><title>A &amp; B</title><item id="1">x</item><item><![CDATA[<y>]]></item><empty/></channel></rss>
        """

    func testXMLTree() throws {
        XCTAssertEqual(BodyTree.format(Data(xml.utf8), contentType: nil), .xml)
        XCTAssertNil(BodyTree.format(Data("<html></html>".utf8), contentType: "text/html"))
        let model = JSONTreeViewModel(tree: try BodyTree.parse(Data(xml.utf8), contentType: "text/xml"))
        XCTAssertEqual(model.rows.map(\.path), [
            "/rss", "/rss/@version", "/rss/channel", "/rss/channel/title", "/rss/channel/item[1]",
            "/rss/channel/item[1]/@id", "/rss/channel/item[1]/text()", "/rss/channel/item[2]", "/rss/channel/empty",
        ])
        XCTAssertEqual(model.rows[3].summary, "A & B")
        XCTAssertEqual(model.copyText(for: model.rows[2]), """
            <channel>
              <title>A &amp; B</title>
              <item id="1">
                x
              </item>
              <item>&lt;y&gt;</item>
              <empty/>
            </channel>
            """)
        model.searchText = "<y"
        XCTAssertEqual(model.matchCount, 1)
        XCTAssertThrowsError(try BodyTree.parse(Data(xml.utf8.prefix(80)), contentType: "text/xml"))
    }

    func testXMLNeverLoadsExternalEntities() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "weaver-xxe-\(UUID().uuidString)")
        try Data("SECRET".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let attack = #"<?xml version="1.0"?><!DOCTYPE a [<!ENTITY e SYSTEM "\#(file.absoluteString)">]><a>&e;</a>"#
        let tree = try? BodyTree.parse(Data(attack.utf8), contentType: "text/xml")
        XCTAssertFalse(String(describing: tree).contains("SECRET"))
    }

    // MARK: - Text

    func testMarkupIndentation() {
        let html = "<html><head><meta charset=\"a\"><link href=\"b\"></head><body><p>Hi <b>x</b></p><br><i>y</i></body></html>"
        XCTAssertEqual(BodyRenderer.text(Data(html.utf8), contentType: "text/html", raw: false), """
            <html>
              <head>
                <meta charset="a">
                <link href="b">
              </head>
              <body>
                <p>Hi <b>x</b>
                </p>
                <br>
                <i>y</i>
              </body>
            </html>
            """)
    }

    func testLargeMarkupIsFast() {
        let html = "<ul>" + String(repeating: "<li class=\"a\"><a href=\"/x?y=1\">item</a></li>", count: 20_000) + "</ul>"
        let start = Date()
        _ = BodyRenderer.text(Data(html.utf8), contentType: "text/html", raw: false)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testTextCharsets() {
        XCTAssertEqual(BodyRenderer.decodeText(Data([0x63, 0x61, 0x66, 0xE9]), contentType: "text/html; charset=iso-8859-1"), "café")
        XCTAssertEqual(BodyRenderer.decodeText(Data("café".utf8.dropLast()), contentType: "text/plain"), "caf", "cut mid-character")
        XCTAssertNil(BodyRenderer.decodeText(Data([0x61, 0xFF, 0x00, 0x62, 0x63]), contentType: "text/plain"))
    }

    func testFindPositionInAManyLineRow() {
        let document = BodyDocument(text: (0..<10).map { "line \($0)" }.joined(separator: "\n"), language: .plain, linesPerRow: 60)
        XCTAssertEqual(document.rows.count, 1)
        XCTAssertEqual(document.verticalPosition(of: document.matches(of: "line 7")[0]), 0.75, accuracy: 0.001)
    }

    // MARK: - Preview kinds

    func testPreviewKinds() {
        func kind(_ bytes: [UInt8], _ type: String?) -> BodyPreview? { BodyPreview.kind(Data(bytes), contentType: type) }
        XCTAssertEqual(kind([0x89, 0x50, 0x4E, 0x47], "application/octet-stream"), .image)
        XCTAssertEqual(kind([0, 0, 0, 0x18] + Array("ftypisom".utf8), nil), .video)
        XCTAssertEqual(kind([0, 0, 0, 0x18] + Array("ftypavif".utf8), nil), .image)
        XCTAssertEqual(kind(Array("wOF2".utf8), nil), .font)
        XCTAssertEqual(kind(Array("<svg/>".utf8), "image/svg+xml"), .svg)
        XCTAssertEqual(kind(Array("<p>".utf8), "text/html"), .html)
        XCTAssertNil(kind(Array("{\"a\":1}".utf8), "text/html"))
        XCTAssertNil(kind(Array("#EXTM3U".utf8), "audio/mpegurl"))
        XCTAssertNil(kind(Array("{}".utf8), "application/json"))
        XCTAssertNil(kind([], "image/png"))
    }

    func testFontPreview() throws {
        let data = try Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Arial.ttf"))
        XCTAssertEqual(BodyPreview.kind(data, contentType: nil), .font)
        let font = try XCTUnwrap(FontPreview(data: data))
        XCTAssertEqual(font.name, "Arial")
        XCTAssertTrue(font.hasLetters)
        XCTAssertNil(FontPreview(data: Data("wOFFjunk".utf8)))
    }

    func testMediaPlaysAndCleansUp() async throws {
        // One second of silent 8 kHz mono PCM.
        func le(_ v: UInt32, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        let wav = Data(Array("RIFF".utf8) + le(16_036, 4) + Array("WAVEfmt ".utf8) + le(16, 4) + le(1, 2) + le(1, 2)
                       + le(8_000, 4) + le(16_000, 4) + le(2, 2) + le(16, 2) + Array("data".utf8) + le(16_000, 4)) + Data(count: 16_000)
        var model: MediaPreviewModel? = MediaPreviewModel(data: wav, contentType: nil)
        await model?.load()
        guard case .ready(let player)? = model?.phase else { return XCTFail("not playable") }
        XCTAssertTrue(model!.summary.hasPrefix("0:01 · "), model!.summary)
        let url = try XCTUnwrap((player.currentItem?.asset as? AVURLAsset)?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        model = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        let broken = MediaPreviewModel(data: Data("nope".utf8), contentType: "video/mp4")
        await broken.load()
        guard case .failed = broken.phase else { return XCTFail("should fail") }
    }

    /// The page renders, but its scripts don't run and nothing is requested.
    func testWebPreviewIsInert() async throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = Darwin.bind(listener, $0, length)
                _ = getsockname(listener, $0, &length)
            }
        }
        listen(listener, 8)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        let base = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))"

        let model = WebPreviewModel()
        let html = """
            <html><head><link rel="stylesheet" href="\(base)/a.css"><meta http-equiv="refresh" content="0;url=\(base)/r">
            <style>@import url("\(base)/i.css")</style></head>
            <body><p id="p">shown</p><img src="\(base)/b.png"><iframe src="\(base)/c"></iframe>
            <script>document.getElementById("p").textContent = "ran"</script></body></html>
            """
        await model.load(Data(html.utf8), contentType: "text/html", isSVG: false)
        var text: String?
        for _ in 0..<50 where text != "shown" {
            try await Task.sleep(for: .milliseconds(100))
            text = try? await model.webView.evaluateJavaScript("document.getElementById('p')?.textContent") as? String
        }
        XCTAssertEqual(text, "shown")
        XCTAssertFalse(model.isLoading)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(accept(listener, nil, nil), -1, "the preview must not connect anywhere")
    }
}
