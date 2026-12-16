#if os(iOS)
import SwiftUI
import InspectorKit

/// A floating surface's edge: brighter on top, as if lit from above.
struct FloatingSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill: Color = .floating

    func body(content: Content) -> some View {
        content
            .background { shape.fill(fill).shadow(color: .black.opacity(0.35), radius: 18, y: 8) }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.ink.opacity(0.2), .ink.opacity(0.07)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func floatingSurface(_ shape: some InsettableShape, fill: Color = .floating) -> some View {
        modifier(FloatingSurface(shape: shape, fill: fill))
    }
}

/// Dims and shrinks slightly while pressed.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// Lights up the whole row while pressed.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.raised : .clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A small capsule for a secondary action.
struct PillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressStyle().makeBody(configuration: configuration)
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(configuration.role == .destructive ? Color.danger : .ink)
            .padding(.horizontal, 13).padding(.vertical, 8)
            .background(.raised, in: .capsule)
            .contentShape(.capsule)
    }
}

/// A full-width action.
struct BlockStyle: ButtonStyle {
    enum Kind { case primary, plain, stop }
    var kind: Kind = .primary

    func makeBody(configuration: Configuration) -> some View {
        PressStyle().makeBody(configuration: configuration)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(background, in: .capsule)
            .contentShape(.capsule)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .canvas
        case .plain: return .ink
        case .stop: return .danger
        }
    }
    private var background: Color {
        switch kind {
        case .primary: return .ink
        case .plain: return .raised
        case .stop: return .danger.opacity(0.14)
        }
    }
}

extension ButtonStyle where Self == PressStyle { static var press: PressStyle { PressStyle() } }
extension ButtonStyle where Self == RowPressStyle { static var row: RowPressStyle { RowPressStyle() } }
extension ButtonStyle where Self == PillStyle { static var pill: PillStyle { PillStyle() } }
extension ButtonStyle where Self == BlockStyle {
    static var block: BlockStyle { BlockStyle() }
    static func block(_ kind: BlockStyle.Kind) -> BlockStyle { BlockStyle(kind: kind) }
}

/// The face of a round icon button, also used as a menu's label.
struct RoundIcon: View {
    let systemImage: String
    var isOn = false
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(isOn ? Color.brand : .ink)
            .frame(width: size, height: size)
            .background(isOn ? Color.brand.opacity(0.16) : .raised, in: .circle)
            .overlay { Circle().strokeBorder(.ink.opacity(0.07)) }
            .padding(2)
            .contentShape(.circle)
    }
}

struct RoundButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isOn = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) { RoundIcon(systemImage: systemImage, isOn: isOn) }
            .buttonStyle(.press)
            .accessibilityLabel(title)
    }
}

/// A choice in a row of filters.
struct Chip: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    var fillsWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.caption.weight(.semibold)) }
                Text(title).lineLimit(1)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(isSelected ? Color.ink : .inkMuted)
            .padding(.horizontal, 13)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 34)
            .background(isSelected ? Color.raisedStrong : .surface, in: .capsule)
            .overlay { Capsule().strokeBorder(isSelected ? Color.ink.opacity(0.2) : .hairline) }
            .contentShape(.capsule)
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Mutually exclusive choices with a sliding thumb.
struct SegmentedBar<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = option }
                } label: {
                    Text(title(option))
                        .font(.footnote.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.ink : .inkMuted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if isSelected {
                                Capsule().fill(.raisedStrong)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.surface, in: .capsule)
        .overlay { Capsule().strokeBorder(.hairline) }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.inkFaint)
            field
                .font(.subheadline)
                .foregroundStyle(.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .font(.footnote)
                    .foregroundStyle(.inkFaint)
                    .buttonStyle(.press)
            }
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 40)
        .background(.raised, in: .capsule)
    }

    @ViewBuilder
    private var field: some View {
        let field = TextField("", text: $text, prompt: Text(prompt).foregroundStyle(.inkFaint))
        if let focus { field.focused(focus) } else { field }
    }
}

struct SwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                Capsule()
                    .fill(configuration.isOn ? Color.brandFill : .raisedStrong)
                    .frame(width: 44, height: 26)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 20, height: 20).padding(3)
                    }
                    .opacity(isEnabled ? 1 : 0.4)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: configuration.isOn)
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Lays its children out in rows, wrapping when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var origin = CGPoint.zero, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, origin.x - spacing)
        }
        return (frames, CGSize(width: usedWidth, height: origin.y + rowHeight))
    }
}
#endif
