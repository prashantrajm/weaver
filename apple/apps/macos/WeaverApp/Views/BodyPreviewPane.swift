import SwiftUI
import AVKit
import WebKit
import InspectorKit

/// Preview tab: draws or plays a body according to its kind.
struct BodyPreviewPane: View {
    let kind: BodyPreview
    let data: Data
    let contentType: String?

    var body: some View {
        switch kind {
        case .rive: RivePreviewPane(data: data)
        case .image: ImagePreviewView(data: data)
        case .svg, .html: WebPreviewPane(data: data, contentType: contentType, isSVG: kind == .svg)
        case .audio, .video: MediaPreviewPane(data: data, contentType: contentType).id(data)
        case .font: FontPreviewPane(data: data).id(data)
        }
    }
}

private struct PreviewCaption: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
    }
}

private struct WebPreviewPane: View {
    let data: Data
    let contentType: String?
    let isSVG: Bool
    @StateObject private var model = WebPreviewModel()

    var body: some View {
        VStack(spacing: 0) {
            WebViewHost(webView: model.webView)
                .overlay { if model.isLoading { ProgressView() } }
            PreviewCaption(text: isSVG ? "SVG · \(FlowPresentation.byteString(data.count))"
                           : "Scripts, remote images and styles are off")
        }
        .task(id: data) { await model.load(data, contentType: contentType, isSVG: isSVG) }
    }
}

private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

private struct MediaPreviewPane: View {
    @StateObject private var model: MediaPreviewModel

    init(data: Data, contentType: String?) {
        _model = StateObject(wrappedValue: MediaPreviewModel(data: data, contentType: contentType))
    }

    var body: some View {
        VStack(spacing: 0) {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let player):
                PlayerHost(player: player)
            case .failed(let message):
                EmptyPane(text: message).multilineTextAlignment(.center).padding(.horizontal, 20)
            }
            PreviewCaption(text: model.summary)
        }
        .task { await model.load() }
        .onDisappear { model.pause() }
    }
}

private struct PlayerHost: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

private struct FontPreviewPane: View {
    let data: Data
    @State private var loaded: FontPreview??

    var body: some View {
        content.onAppear { loaded = .some(FontPreview(data: data)) }
    }

    @ViewBuilder
    private var content: some View {
        if let loaded, let font = loaded {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(font.characters).font(font.font(size: 22)).lineSpacing(6)
                        if font.hasLetters {
                            Divider()
                            ForEach(FontPreview.sizes, id: \.self) { size in
                                Text(FontPreview.sentence).font(font.font(size: size))
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                PreviewCaption(text: font.summary)
            }
        } else {
            EmptyPane(text: loaded == nil ? "" : "Can't read this font")
        }
    }
}
