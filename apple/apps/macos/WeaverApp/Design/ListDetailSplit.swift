import SwiftUI
import InspectorKit

/// A list over a detail panel. The panel is a card of its own, raised off the
/// list, so it doesn't read as more rows. Drag the gap between them to resize.
struct ListDetailSplit<List: View, Detail: View>: View {
    @AppStorage("detailPanelHeight") private var detailHeight = 340.0
    @State private var dragStart: Double?
    private let list: List
    private let detail: Detail

    private static var minListHeight: Double { 140 }
    private static var minDetailHeight: Double { 180 }
    private static var gap: Double { 10 }

    init(@ViewBuilder list: () -> List, @ViewBuilder detail: () -> Detail) {
        self.list = list()
        self.detail = detail()
    }

    var body: some View {
        GeometryReader { proxy in
            let tallest = max(proxy.size.height - Self.minListHeight - Self.gap, Self.minDetailHeight)
            VStack(spacing: 0) {
                list.frame(maxHeight: .infinity)
                handle(tallest: tallest)
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.floating)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.hairline).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.22), radius: 10, y: -2)
                    .padding([.horizontal, .bottom], 6)
                    .frame(height: min(max(detailHeight, Self.minDetailHeight), tallest))
            }
        }
    }

    private func handle(tallest: Double) -> some View {
        Capsule()
            .fill(.hairline)
            .frame(width: 36, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: Self.gap)
            .contentShape(.rect)
            .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragStart ?? min(detailHeight, tallest)
                    dragStart = start
                    detailHeight = min(max(start - drag.translation.height, Self.minDetailHeight), tallest)
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityHidden(true)
    }
}
