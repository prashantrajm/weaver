#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// A response's Server-Sent Events as they arrive. Tap one to open its data.
struct EventStreamSection: View {
    let flow: Flow
    /// `flow` changes in place, which SwiftUI can't see.
    let key: EventStreamModel.Key

    @StateObject private var model = EventStreamModel()
    @State private var query = ""

    var body: some View {
        let events = EventStreamPresentation.filter(model.events, query: query)
        DetailSection("Events", count: model.events.count) {
            if flow.completedAt == nil {
                Label("Live", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Filter events", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)

                if !model.isLoaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else if model.events.isEmpty {
                    EmptyCard(text: flow.completedAt == nil ? "Waiting for events…" : "No events")
                } else if events.isEmpty {
                    EmptyCard(text: "No events match")
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(events) { event in
                            NavigationLink {
                                EventScreen(event: event)
                            } label: {
                                EventRow(event: event)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Copy Data", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = event.data
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
        }
        .task(id: key) { await model.update(flow) }
    }
}

private struct EventRow: View {
    let event: ServerSentEvent

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(event.type)
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(event.isComplete ? Color.purple : .orange)
                    .lineLimit(1)
                Text(EventStreamPresentation.preview(event))
                    .font(.caption.monospaced())
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(EventStreamPresentation.metadata(event))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct EventScreen: View {
    let event: ServerSentEvent

    var body: some View {
        BodyViewerScreen(title: event.type, data: Data(event.data.utf8),
                         contentType: EventStreamPresentation.contentType(event))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 2) {
                    Text(EventStreamPresentation.metadata(event))
                        .font(.caption2.monospacedDigit())
                    if !event.isComplete {
                        Text("The stream ended before this event did. Browsers ignore it.").font(.caption2)
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(.bar)
            }
    }
}
#endif
