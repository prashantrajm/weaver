import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Weaver's colors, shared by both apps. Views use these instead of system
/// colors, so nothing on screen depends on the platform's own look.
public extension Color {
    /// Behind everything: true black in dark mode.
    static let canvas = adaptive(light: 0xFFFFFF, dark: 0x000000)
    /// Cards, grouped rows and code blocks.
    static let surface = adaptive(light: 0xF6F6F7, dark: 0x101011)
    /// Controls and chips.
    static let raised = adaptive(light: 0xECECEE, dark: 0x1B1B1D)
    /// Selected or pressed.
    static let raisedStrong = adaptive(light: 0xDEDEE2, dark: 0x2A2A2D)
    /// Things that float over content: the dock, sheets.
    static let floating = adaptive(light: 0xFFFFFF, dark: 0x151516)
    static let hairline = adaptive(light: 0xE3E3E6, dark: 0x232325)

    static let ink = adaptive(light: 0x0B0B0C, dark: 0xF1F1F3)
    static let inkMuted = adaptive(light: 0x5D5D64, dark: 0xA0A0A7)
    static let inkFaint = adaptive(light: 0x7A7A82, dark: 0x77777E)

    static let brand = adaptive(light: 0x0A5FD0, dark: 0x5A9BFF)
    /// A brand fill that carries white text.
    static let brandFill = adaptive(light: 0x0A5FD0, dark: 0x1F6FE5)

    static let success = adaptive(light: 0x1B7F4B, dark: 0x4CC38A)
    static let info = adaptive(light: 0x0A5FD0, dark: 0x6CA8FF)
    static let caution = adaptive(light: 0x8A6A00, dark: 0xF0C94B)
    static let warning = adaptive(light: 0xB25000, dark: 0xF0A050)
    static let danger = adaptive(light: 0xC62F35, dark: 0xF26D70)
    static let violet = adaptive(light: 0x7343C9, dark: 0xB59CFF)

    internal static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            let c = channels(traits.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #elseif canImport(AppKit)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = channels(isDark ? dark : light)
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }

    private static func channels(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
        (CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
    }
}

/// So styles can be written `.foregroundStyle(.inkMuted)`.
public extension ShapeStyle where Self == Color {
    static var canvas: Color { Color.canvas }
    static var surface: Color { Color.surface }
    static var raised: Color { Color.raised }
    static var raisedStrong: Color { Color.raisedStrong }
    static var floating: Color { Color.floating }
    static var hairline: Color { Color.hairline }
    static var ink: Color { Color.ink }
    static var inkMuted: Color { Color.inkMuted }
    static var inkFaint: Color { Color.inkFaint }
    static var brand: Color { Color.brand }
    static var brandFill: Color { Color.brandFill }
    static var success: Color { Color.success }
    static var info: Color { Color.info }
    static var caution: Color { Color.caution }
    static var warning: Color { Color.warning }
    static var danger: Color { Color.danger }
    static var violet: Color { Color.violet }
}

/// The web from the app icon, as line art: five spokes a side and three rings
/// that sag between them.
public struct WebShape: Shape {
    var rings: Int
    public init(rings: Int = 3) { self.rings = rings }

    public func path(in rect: CGRect) -> Path {
        let spokes = 10
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        func point(_ index: Int, _ distance: CGFloat) -> CGPoint {
            let angle = CGFloat(index) / CGFloat(spokes) * 2 * .pi - .pi / 2
            return CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
        }
        var path = Path()
        for spoke in 0..<spokes {
            path.move(to: center)
            path.addLine(to: point(spoke, radius))
        }
        for ring in 1...rings {
            let distance = radius * 0.9 * CGFloat(ring) / CGFloat(rings)
            path.move(to: point(0, distance))
            for spoke in 0..<spokes {
                let a = point(spoke, distance), b = point(spoke + 1, distance)
                let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                path.addQuadCurve(to: b, control: CGPoint(x: middle.x + (center.x - middle.x) * 0.28,
                                                          y: middle.y + (center.y - middle.y) * 0.28))
            }
        }
        return path
    }
}

/// The web, faint and fading out downwards, behind an empty screen.
public struct WebBackdrop: View {
    public init() {}
    public var body: some View {
        WebShape()
            .stroke(Color.ink.opacity(0.13), lineWidth: 1)
            .aspectRatio(1, contentMode: .fit)
            .mask(LinearGradient(colors: [.black, .black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A host's initial on a color of its own, to tell rows apart at a glance.
public struct HostAvatar: View {
    let host: String
    let size: CGFloat

    public init(_ host: String, size: CGFloat = 40) {
        self.host = host
        self.size = size
    }

    public var body: some View {
        let color = HostIdentity.color(host)
        Text(HostIdentity.initial(host))
            .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: .circle)
            .accessibilityHidden(true)
    }
}

public enum HostIdentity {
    private static let colors: [Color] = [.info, .success, .caution, .warning, .danger, .violet]

    /// The site's name within a host: "github" in `api.github.com`.
    static func site(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".").map(String.init)
        guard parts.count > 1, UInt8(parts.last ?? "") == nil else { return parts.first ?? host }
        // `example.co.uk`: a short label before a two-letter country isn't a name.
        let isCountrySuffix = parts.count > 2 && parts[parts.count - 1].count == 2 && parts[parts.count - 2].count <= 3
        return parts[parts.count - (isCountrySuffix ? 3 : 2)]
    }

    static func initial(_ host: String) -> String {
        site(host).first { $0.isLetter || $0.isNumber }.map { $0.uppercased() } ?? "#"
    }

    /// The same for every subdomain of a site, and on every launch.
    static func color(_ host: String) -> Color {
        let hash = site(host).unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        return colors[Int(hash % UInt32(colors.count))]
    }
}
