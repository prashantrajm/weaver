import SwiftUI
import InspectorKit

struct Hairline: View {
    var body: some View { Rectangle().fill(.hairline).frame(height: 1).accessibilityHidden(true) }
}

/// A square icon button that lights up under the pointer.
struct IconButtonStyle: ButtonStyle {
    var isOn = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isOn: isOn) }

    private struct Face: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOn ? Color.brand : isHovered ? .ink : .inkMuted)
                .frame(width: 28, height: 28)
                .background(configuration.isPressed ? Color.raisedStrong : isHovered && isEnabled ? .raised : .clear,
                            in: .rect(cornerRadius: 7))
                .contentShape(.rect)
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { isHovered = $0 }
        }
    }
}

/// A capsule button: `.primary` for the one main action, `.plain` otherwise.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, plain, brand, stop }
    var kind: Kind = .plain
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, kind: kind) }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(foreground)
                .padding(.horizontal, 12)
                .frame(minHeight: 26)
                .background(background, in: .capsule)
                .overlay { Capsule().strokeBorder(.ink.opacity(kind == .plain ? 0.08 : 0)) }
                .brightness(isHovered && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .contentShape(.capsule)
                .onHover { isHovered = $0 }
        }

        private var foreground: Color {
            switch kind {
            case .primary: return .canvas
            case .plain: return configuration.role == .destructive ? .danger : .ink
            case .brand: return .white
            case .stop: return .danger
            }
        }
        private var background: Color {
            switch kind {
            case .primary: return .ink
            case .plain: return .raised
            case .brand: return .brandFill
            case .stop: return .danger.opacity(0.15)
            }
        }
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
    static func icon(isOn: Bool) -> IconButtonStyle { IconButtonStyle(isOn: isOn) }
}
extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ kind: PillButtonStyle.Kind) -> PillButtonStyle { PillButtonStyle(kind: kind) }
}

/// Text tabs; the selected one sits on a raised capsule.
struct TabStrip<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                TabButton(title: title(option), isSelected: option == selection) { selection = option }
            }
        }
        .fixedSize()
    }
}

struct TabButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSelected || isHovered ? Color.ink : .inkMuted)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(isSelected ? Color.raisedStrong : isHovered ? .raised : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// A text field on Weaver's own surface.
    func fieldSurface() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 9)
            .frame(minHeight: 26)
            .background(.raised, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.ink.opacity(0.07)) }
    }

    func menuSurface() -> some View {
        buttonStyle(.borderless)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(.raised, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.ink.opacity(0.07)) }
    }

    func editorSurface() -> some View {
        scrollContentBackground(.hidden)
            .padding(6)
            .background(.raised, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.ink.opacity(0.07)) }
    }

    /// A popover's padding, width and surface; embedded in a page it takes
    /// the page's width and background instead.
    @ViewBuilder
    func popoverChrome(width: CGFloat, isEmbedded: Bool) -> some View {
        if isEmbedded {
            self
        } else {
            padding(16).frame(width: width).background(Color.floating.padding(-80))
        }
    }

    /// A sheet's surface.
    func sheetSurface() -> some View {
        foregroundStyle(.ink).background(Color.floating).presentationBackground(Color.floating)
    }
}
