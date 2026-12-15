#if os(iOS)
import SwiftUI
import AVKit
import WebKit
import InspectorKit

/// Inline preview of a body in the detail: images, media and fonts in place,
/// web pages with a button to the full screen. Rive has its own view.
struct BodyPreviewCard: View {
    let kind: BodyPreview
    let data: Data
    let contentType: String?
    let title: String

    var body: some View {
        switch kind {
        case .image, .rive:
            ImagePreviewCard(data: data)
        case .svg, .html:
            WebPreview(data: data, contentType: contentType, isSVG: kind == .svg)
                .frame(height: 260)
                .clipShape(.rect(cornerRadius: 12))
                .allowsHitTesting(false)   // the detail scrolls, not the page
            if kind == .html {
                Text("Scripts, remote images and styles are off")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            NavigationLink {
                WebPreview(data: data, contentType: contentType, isSVG: kind == .svg)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("Open Preview", systemImage: "eye").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        case .audio, .video:
            MediaPreview(data: data, contentType: contentType, isAudio: kind == .audio).id(data)
        case .font:
            FontPreviewCard(data: data).id(data)
        }
    }
}

private struct WebPreview: View {
    let data: Data
    let contentType: String?
    let isSVG: Bool
    @StateObject private var model = WebPreviewModel()

    var body: some View {
        WebViewHost(webView: model.webView)
            .overlay { if model.isLoading { ProgressView() } }
            .task(id: data) { await model.load(data, contentType: contentType, isSVG: isSVG) }
    }
}

private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private struct MediaPreview: View {
    let isAudio: Bool
    @StateObject private var model: MediaPreviewModel

    init(data: Data, contentType: String?, isAudio: Bool) {
        self.isAudio = isAudio
        _model = StateObject(wrappedValue: MediaPreviewModel(data: data, contentType: contentType))
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                switch model.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.35))
                case .ready(let player):
                    VideoPlayer(player: player)
                case .failed(let message):
                    Text(message)
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.35))
                }
            }
            .frame(height: isAudio ? 120 : 240)
            .clipShape(.rect(cornerRadius: 12))
            Text(model.summary)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .task { await model.load() }
        .onDisappear { model.pause() }
    }
}

private struct FontPreviewCard: View {
    let data: Data
    @State private var loaded: FontPreview??

    var body: some View {
        content.onAppear { loaded = .some(FontPreview(data: data)) }
    }

    @ViewBuilder
    private var content: some View {
        if let loaded, let font = loaded {
            VStack(alignment: .leading, spacing: 12) {
                Text(font.characters).font(font.font(size: 20)).lineSpacing(5)
                if font.hasLetters {
                    Divider()
                    ForEach(FontPreview.sizes.dropLast(), id: \.self) { size in
                        Text(FontPreview.sentence).font(font.font(size: size))
                    }
                }
                Text(font.summary).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
        } else {
            EmptyCard(text: loaded == nil ? "" : "Can't read this font")
        }
    }
}

private struct ImagePreviewCard: View {
    let data: Data?
    var body: some View {
        if let data, let image = BodyRenderer.image(from: data) {
            VStack(spacing: 6) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                Text(BodyPreview.imageCaption(data))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
        } else {
            EmptyCard(text: "Not a previewable image")
        }
    }
}
#endif
