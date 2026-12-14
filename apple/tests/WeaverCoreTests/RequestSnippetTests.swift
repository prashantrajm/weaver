import XCTest
@testable import WeaverCore
@testable import InspectorKit

final class RequestSnippetTests: XCTestCase {
    private func flow(_ method: String = "GET", _ url: String = "https://api.example.com/v1/items?q=1",
                      headers: [(String, String)] = [], body: Data? = nil) -> Flow {
        let url = URL(string: url)!
        return Flow(method: method, url: url, scheme: url.scheme ?? "https", host: url.host ?? "",
                    path: url.path, requestHeaders: headers.map { HTTPHeader(name: $0.0, value: $0.1) },
                    requestBody: body, isTLS: true)
    }

    func testCurlGetDropsComputedHeaders() {
        let f = flow(headers: [("Host", "api.example.com"), ("Accept", "application/json"),
                               ("Connection", "keep-alive"), ("Accept-Encoding", "gzip, br"),
                               ("Content-Length", "0")])
        XCTAssertEqual(RequestSnippet.curl.render(f), """
        curl 'https://api.example.com/v1/items?q=1' \\
          -H 'Accept: application/json' \\
          --compressed
        """)
    }

    func testCurlPostWithJSONBody() {
        let f = flow("POST", headers: [("Content-Type", "application/json")],
                     body: Data(#"{"name":"O'Brien"}"#.utf8))
        XCTAssertEqual(RequestSnippet.curl.render(f), """
        curl 'https://api.example.com/v1/items?q=1' \\
          -H 'Content-Type: application/json' \\
          --data-binary '{"name":"O'\\''Brien"}'
        """)
    }

    func testCurlMethods() {
        XCTAssertTrue(RequestSnippet.curl.render(flow("DELETE")).contains("-X DELETE"))
        XCTAssertTrue(RequestSnippet.curl.render(flow("HEAD")).contains("--head"))
        XCTAssertTrue(RequestSnippet.curl.render(flow("PUT", body: Data("x".utf8))).contains("-X PUT"))
        XCTAssertFalse(RequestSnippet.curl.render(flow("POST", body: Data("x".utf8))).contains("-X"))
    }

    func testCurlBinaryBodyAndGlobbing() {
        let parts = RequestSnippet.RequestParts(method: "POST", url: "https://example.com/a?ids[]=1",
                                                headers: [], body: Data([0x00, 0x41, 0x27, 0xFF]))
        let curl = RequestSnippet.curl.render(parts)
        XCTAssertTrue(curl.contains("--globoff"), curl)
        XCTAssertTrue(curl.hasPrefix(#"printf '\000A\047\377' | \"#), curl)
        XCTAssertTrue(curl.contains("--data-binary @-"), curl)
    }

    /// The command, run by a real shell, sends exactly the captured bytes.
    func testCurlBodyRoundTripsThroughShell() throws {
        let bodies = [Data([0x00, 0x01, 0x25, 0x27, 0x5C, 0xFF, 0x0A]),
                      Data("it's 50% \\ $HOME \u{01}ü\n".utf8)]
        for body in bodies {
            let curl = RequestSnippet.curl.render(flow("POST", body: body))
            // Swap curl for a stand-in that writes the body it was given.
            let script = #"curl() { while [ $# -gt 0 ]; do if [ "$1" = --data-binary ]; then if [ "$2" = @- ]; then cat; else printf '%s' "$2"; fi; fi; shift; done; }"# + "\n" + curl
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", script]
            let out = Pipe()
            process.standardOutput = out
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(data, body, curl)
        }
    }

    func testDecodedBodyDropsContentEncoding() throws {
        let json = #"{"a":1}"#
        let gz = try gzip(Data(json.utf8))
        let f = flow("POST", headers: [("Content-Encoding", "gzip"), ("Content-Type", "application/json")], body: gz)
        let curl = RequestSnippet.curl.render(f)
        XCTAssertFalse(curl.lowercased().contains("content-encoding"), curl)
        XCTAssertTrue(curl.contains(#"--data-binary '{"a":1}'"#), curl)
    }

    func testFetch() {
        let f = flow("POST", headers: [("Content-Type", "application/json")], body: Data(#"{"a":"b\n"}"#.utf8))
        XCTAssertEqual(RequestSnippet.fetch.render(f), #"""
        const response = await fetch("https://api.example.com/v1/items?q=1", {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
          },
          body: "{\"a\":\"b\\n\"}",
        });
        """#)
        XCTAssertEqual(RequestSnippet.fetch.render(flow()), #"const response = await fetch("https://api.example.com/v1/items?q=1");"#)
    }

    func testPythonMergesRepeatedHeaders() {
        let f = flow(headers: [("Cookie", "a=1"), ("cookie", "b=2"), ("X-Tag", "x")])
        XCTAssertEqual(RequestSnippet.python.render(f), """
        import requests

        headers = {
            "Cookie": "a=1; b=2",
            "X-Tag": "x",
        }

        response = requests.get("https://api.example.com/v1/items?q=1", headers=headers)
        """)
        XCTAssertTrue(RequestSnippet.python.render(flow("PROPFIND")).contains(#"requests.request("PROPFIND", "#))
    }

    func testSwiftEscapesInterpolation() {
        let f = flow("POST", body: Data(#"a\(b)"#.utf8))
        let swift = RequestSnippet.swift.render(f)
        XCTAssertTrue(swift.contains(#"request.httpBody = Data("a\\(b)".utf8)"#), swift)
        XCTAssertTrue(swift.contains(#"request.httpMethod = "POST""#))
    }

    func testGo() {
        let f = flow("PATCH", headers: [("Authorization", "Bearer t")], body: Data("x".utf8))
        let go = RequestSnippet.go.render(f)
        XCTAssertTrue(go.contains(#"req, err := http.NewRequest("PATCH", "https://api.example.com/v1/items?q=1", body)"#), go)
        XCTAssertTrue(go.contains(#"req.Header.Add("Authorization", "Bearer t")"#))
        XCTAssertTrue(go.contains("\"bytes\""))
        XCTAssertFalse(RequestSnippet.go.render(flow()).contains("\"bytes\""))
    }

    func testPseudoHeadersDropped() {
        let f = flow(headers: [(":authority", "x"), ("Accept", "*/*")])
        for format in RequestSnippet.allCases {
            XCTAssertFalse(format.render(f).contains(":authority"), format.rawValue)
        }
    }

    /// A gzip member around Foundation's raw-deflate output.
    private func gzip(_ data: Data) throws -> Data {
        var out = Data([0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0xFF])
        out.append(try (data as NSData).compressed(using: .zlib) as Data)
        out.append(contentsOf: [0, 0, 0, 0])
        let size = UInt32(truncatingIfNeeded: data.count)
        out.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: size >> (8 * $0)) })
        return out
    }
}
