import Foundation
import WebKit

/// Draws a captured HTML page or SVG image. The page is inert: scripts are off
/// and nothing is fetched, so looking at a response never sends new requests.
@MainActor
public final class WebPreviewModel: NSObject, ObservableObject, WKNavigationDelegate {
    public let webView: WKWebView
    /// Until the page is drawn; the web engine can take a moment to start.
    @Published public private(set) var isLoading = true
    private var loaded: Data?

    public override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    public func load(_ data: Data, contentType: String?, isSVG: Bool) async {
        guard loaded != data else { return }
        loaded = data
        // Without the block list, show nothing rather than let requests out.
        guard let rules = await Self.blockNetwork() else { isLoading = false; return }
        webView.configuration.userContentController.add(rules)
        if isSVG {
            // As an image, an SVG can't run scripts or load anything either.
            webView.loadHTMLString("""
                <meta name="viewport" content="width=device-width">
                <style>body{margin:0;height:100vh;display:flex;background:#fff}img{margin:auto;max-width:100%;max-height:100%;min-width:40%}</style>
                <img src="data:image/svg+xml;base64,\(data.base64EncodedString())">
                """, baseURL: nil)
        } else {
            webView.loadHTMLString(BodyRenderer.decodeText(data, contentType: contentType)
                                   ?? String(decoding: data, as: UTF8.self), baseURL: nil)
        }
    }

    /// Only the page itself loads: no links, redirects or remote frames.
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == "about" && action.navigationType == .other ? .allow : .cancel
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { isLoading = false }

    private static func blockNetwork() async -> WKContentRuleList? {
        let rules = ["^https?://", "^wss?://", "^file:", "^ftp:"]
            .map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
        return try? await WKContentRuleListStore.default()?
            .compileContentRuleList(forIdentifier: "weaver-preview", encodedContentRuleList: "[\(rules.joined(separator: ","))]")
    }
}
