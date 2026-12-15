import Foundation
import ImageIO
import CoreText
import SwiftUI

/// What a body can be previewed as, beyond text.
public enum BodyPreview: Sendable, Equatable {
    case rive, image, svg, html, audio, video, font

    /// Decided from the first bytes, then the content type, because servers
    /// often send media as `application/octet-stream`. Cheap enough for a view
    /// body.
    public static func kind(_ data: Data?, contentType: String?) -> BodyPreview? {
        guard let data, !data.isEmpty else { return nil }
        if RiveDetector.isRive(data) { return .rive }
        if let sniffed = signature(data)?.kind { return sniffed }
        let type = mimeType(contentType)
        // Playlists are text that lists the media.
        if type.contains("mpegurl") { return nil }
        if type.contains("svg") { return .svg }
        if type.hasPrefix("image/") { return .image }
        if type.hasPrefix("video/") { return .video }
        if type.hasPrefix("audio/") { return .audio }
        if type.hasPrefix("font/") || type.contains("font-") || type.contains("x-font") { return .font }
        // An API that mislabels JSON as HTML is better read as text.
        if type.contains("html"), !BodyRenderer.looksLikeJSON(data, contentType: nil) { return .html }
        return nil
    }

    private static func mimeType(_ contentType: String?) -> String {
        (contentType ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
    }

    /// The file type a body's first bytes identify.
    private static func signature(_ data: Data) -> (kind: BodyPreview, fileExtension: String)? {
        let head = [UInt8](data.prefix(16))
        func has(_ text: String, at offset: Int = 0) -> Bool { head.dropFirst(offset).starts(with: Array(text.utf8)) }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (.image, "png") }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return (.image, "jpg") }
        if has("GIF8") { return (.image, "gif") }
        if has("RIFF"), has("WEBP", at: 8) { return (.image, "webp") }
        if has("RIFF"), has("WAVE", at: 8) { return (.audio, "wav") }
        if has("ID3") { return (.audio, "mp3") }
        if has("fLaC") { return (.audio, "flac") }
        if has("OggS") { return (.audio, "ogg") }
        if head.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) { return (.video, "webm") }
        if has("ftyp", at: 4) {
            let brand = String(decoding: head.dropFirst(8).prefix(4), as: UTF8.self)
            if ["avif", "avis", "heic", "heix", "mif1", "msf1"].contains(brand) { return (.image, "heic") }
            if brand.hasPrefix("M4A") || brand.hasPrefix("M4B") { return (.audio, "m4a") }
            return (.video, brand.hasPrefix("qt") ? "mov" : "mp4")
        }
        if has("wOFF") || has("wOF2") || has("OTTO") || has("ttcf") || head.starts(with: [0, 1, 0, 0, 0]) {
            return (.font, "ttf")
        }
        return nil
    }

    /// The extension AVFoundation needs to recognize a media file.
    static func fileExtension(_ data: Data, contentType: String?) -> String {
        if let known = signature(data)?.fileExtension { return known }
        switch mimeType(contentType) {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/aac", "audio/aacp", "audio/x-aac": return "aac"
        case "audio/mp4", "audio/x-m4a": return "m4a"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        case "audio/x-caf": return "caf"
        case "video/quicktime": return "mov"
        case "video/mp2t": return "ts"
        case let type where type.hasPrefix("audio/"): return "mp3"
        default: return "mp4"
        }
    }

    /// An image's real pixel size; `NSImage.size` is in points and shrinks for
    /// high-DPI files.
    public static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double else { return nil }
        return CGSize(width: width, height: height)
    }

    /// "640×480 · 12.0 KB" under an image.
    public static func imageCaption(_ data: Data) -> String {
        [pixelSize(data).map { "\(Int($0.width))×\(Int($0.height))" }, FlowPresentation.byteString(data.count)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// A captured font file, loaded for display without installing it.
public struct FontPreview {
    public let name: String
    public let glyphCount: Int
    /// Letters and digits, or the characters an icon font has instead.
    public let characters: String
    private let font: CTFont

    public static let sentence = "The quick brown fox jumps over the lazy dog"
    public static let sizes: [CGFloat] = [12, 16, 24, 36, 56]

    public init?(data: Data) {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              let descriptor = descriptors.first else { return nil }
        font = CTFontCreateWithFontDescriptor(descriptor, 24, nil)
        name = CTFontCopyFullName(font) as String
        glyphCount = CTFontGetGlyphCount(font)
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 &@?!%$#"
        let supported = CTFontCopyCharacterSet(font) as CharacterSet
        if supported.contains("a") || supported.contains("A") {
            characters = letters
        } else {
            characters = String(String.UnicodeScalarView(
                (0x21...0xFFFF).lazy.compactMap(UnicodeScalar.init).filter(supported.contains).prefix(160)))
        }
    }

    /// Whether the sample sentence can be drawn in this font.
    public var hasLetters: Bool { characters.hasPrefix("ABC") }

    public func font(size: CGFloat) -> Font {
        Font(CTFontCreateCopyWithAttributes(font, size, nil, nil))
    }

    public var summary: String { "\(name) · \(glyphCount) glyphs" }
}
