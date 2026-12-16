#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Content-type chips in a row that scrolls sideways, after a button for the
/// other filters. Tapping the active chip clears it.
struct FilterChipBar: View {
    @Binding var selection: FlowKind?
    @Binding var filter: FlowFilter
    let flows: [Flow]

    private let kinds: [FlowKind] = [
        .http, .https, .websocket, .graphql, .grpc, .eventStream, .json, .form, .xml, .js, .css, .document, .media,
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterButton(filter: $filter, flows: flows) { open in
                    Chip(title: filter.isActive ? "Filters (\(filter.activeCount))" : "Filters",
                         systemImage: "line.3.horizontal.decrease", isSelected: filter.isActive, action: open)
                }
                Chip(title: "All", isSelected: selection == nil) { selection = nil }
                ForEach(kinds, id: \.self) { kind in
                    Chip(title: kind.rawValue, isSelected: selection == kind) {
                        selection = (selection == kind) ? nil : kind
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
#endif
