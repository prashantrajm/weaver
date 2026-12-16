#if os(iOS)
import SwiftUI
import InspectorKit

struct Hairline: View {
    var body: some View { Rectangle().fill(.hairline).frame(height: 1).accessibilityHidden(true) }
}

/// A titled group of rows on one surface, separated by hairlines.
struct Panel<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.medium)).foregroundStyle(.inkMuted)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content()) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id { Hairline().padding(.leading, 16) }
                    }
                }
            }
            .background(.surface)
            .clipShape(.rect(cornerRadius: 22))
            if let footer {
                Text(footer)
                    .font(.caption).foregroundStyle(.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Icon, title and optional second line, then a value or chevron.
struct PanelRow<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String?
    var tint: Color
    @ViewBuilder let trailing: () -> Trailing

    init(_ title: String, icon: String, subtitle: String? = nil, tint: Color = .inkMuted,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
        self.tint = tint
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.ink)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.inkMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension View {
    /// The space around one row of a `Panel`.
    func panelPadding() -> some View {
        padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(.rect)
    }

    func card(_ fill: Color = .surface, cornerRadius: CGFloat = 22) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: .rect(cornerRadius: cornerRadius))
    }

    /// `Form` and `List` on Weaver's surfaces instead of the system's.
    func weaverForm() -> some View {
        scrollContentBackground(.hidden)
            .background(.clear)
            .listRowSeparatorTint(.hairline)
            .environment(\.defaultMinListRowHeight, 48)
    }

    /// A flat, full-width list row.
    func flatRow(background: Color = .clear) -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(background)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold)).foregroundStyle(.inkFaint)
            .accessibilityHidden(true)
    }
}

/// A list section's title inside a scrolling screen.
struct ListHeading: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.inkMuted)
            if let count { Text("\(count)").monospacedDigit().foregroundStyle(.inkFaint) }
        }
        .font(.footnote.weight(.medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// What a screen says when it has nothing to list.
struct EmptyState<Actions: View>: View {
    let title: String
    let message: String
    var showsWeb = true
    @ViewBuilder let actions: () -> Actions

    init(_ title: String, message: String, showsWeb: Bool = true,
         @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.title = title
        self.message = message
        self.showsWeb = showsWeb
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: 8) {
            if showsWeb {
                WebBackdrop().frame(width: 230).padding(.bottom, -36)
            }
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(.ink)
            Text(message)
                .font(.subheadline).foregroundStyle(.inkMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            actions().padding(.top, 10)
        }
        .frame(maxWidth: 320)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }
}
#endif
