import SwiftUI
import WeaverCore
import InspectorKit

/// A response's Server-Sent Events as they arrive, over the selected event's
/// data.
struct EventStreamView: View {
    let flow: Flow
    /// `flow` changes in place, which SwiftUI can't see.
    let key: EventStreamModel.Key
    @ObservedObject var model: EventStreamModel

    @State private var query = ""
    @State private var selection: ServerSentEvent.ID?

    var body: some View {
        let events = EventStreamPresentation.filter(model.events, query: query)
        VSplitView {
            VStack(spacing: 0) {
                toolbar
                Divider()
                if !model.isLoaded {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.events.isEmpty {
                    EmptyPane(text: flow.completedAt == nil ? "Waiting for events…" : "No events")
                } else if events.isEmpty {
                    EmptyPane(text: "No events match")
                } else {
                    table(events)
                }
            }
            .frame(minHeight: 100)

            Group {
                if let id = selection, let event = model.events.first(where: { $0.id == id }) {
                    EventDetail(event: event)
                } else {
                    EmptyPane(text: "Select an event to see its data")
                }
            }
            .frame(minHeight: 80)
        }
        .task(id: key) { await model.update(flow) }
        .onChange(of: flow.id) { selection = nil }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(EventStreamPresentation.summary(model.events, of: flow))
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                .fixedSize()
            TextField("Filter events", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
            if flow.completedAt == nil {
                Label("Live", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
    }

    private func table(_ events: [ServerSentEvent]) -> some View {
        Table(events, selection: $selection) {
            TableColumn("#") { event in
                Text("\(event.id + 1)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 28, ideal: 36)

            TableColumn("Event") { event in
                Text(event.type)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(event.isComplete ? Color.purple : .orange)
                    .lineLimit(1)
                    .help(event.isComplete ? event.type : "The stream ended before this event did. Browsers ignore it.")
            }
            .width(min: 50, ideal: 90)

            TableColumn("Data") { event in
                Text(EventStreamPresentation.preview(event))
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
            }
        }
        .tableStyle(.inset)
    }
}

private struct EventDetail: View {
    let event: ServerSentEvent

    enum Tab: String, CaseIterable { case body = "Data", tree = "Tree", raw = "Raw" }
    @State private var tab: Tab = .body

    var body: some View {
        let data = Data(event.data.utf8)
        let contentType = EventStreamPresentation.contentType(event)
        let isJSON = contentType == "application/json"
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(event.type).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(EventStreamPresentation.metadata(event))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                CopyButton(text: { event.data }, help: "Copy data")
                Spacer()
                if isJSON {
                    Picker("", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 180)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            if isJSON, tab == .tree {
                JSONTreeView(data: data)
            } else {
                BodyView(data: data, contentType: contentType, raw: isJSON && tab == .raw)
            }
        }
    }
}
