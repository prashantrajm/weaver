import SwiftUI
import WeaverCore
import InspectorKit

/// Opens the method, status, content type, size and duration filters.
struct FilterButton: View {
    @Binding var filter: FlowFilter
    let flows: [Flow]
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label(filter.isActive ? "Filters (\(filter.activeCount))" : "Filters",
                  systemImage: "line.3.horizontal.decrease")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(filter.isActive ? Color.brand : .inkMuted)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Filter by method, status, content type, size and duration")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            FilterEditor(filter: $filter, methods: filter.methodChoices(in: flows))
        }
    }
}

private struct FilterEditor: View {
    @Binding var filter: FlowFilter
    let methods: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Method") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 6) {
                    ForEach(methods, id: \.self) { choice($0, $0, in: $filter.methods) }
                }
            }
            section("Status") {
                HStack(spacing: 6) {
                    ForEach(FlowFilter.Status.allCases) { choice($0.rawValue, $0, in: $filter.statuses) }
                }
                field("Codes, such as 401, 500-503", text: $filter.statusCodes.text,
                      isInvalid: filter.statusCodes.isInvalid)
            }
            section("Response content type") {
                field("Contains, such as image/png", text: $filter.contentType)
            }
            section("Response size (KB)") {
                range($filter.minSizeKB, $filter.maxSizeKB)
            }
            section("Duration (ms)") {
                range($filter.minDurationMS, $filter.maxDurationMS)
            }
            HStack {
                Spacer()
                Button("Reset") { filter = FlowFilter() }
                    .buttonStyle(.pill)
                    .disabled(filter == FlowFilter())
            }
        }
        .padding(16)
        .background(Color.floating.padding(-80))
        .frame(width: 360)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.inkMuted)
            content()
        }
    }

    private func choice<Value: Hashable>(_ title: String, _ value: Value, in selection: Binding<Set<Value>>) -> some View {
        let isOn = selection.wrappedValue.contains(value)
        return Button {
            if isOn { selection.wrappedValue.remove(value) } else { selection.wrappedValue.insert(value) }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                .foregroundStyle(isOn ? Color.ink : .inkMuted)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(isOn ? Color.raisedStrong : .raised.opacity(0.6), in: .capsule)
                .overlay { Capsule().strokeBorder(.ink.opacity(isOn ? 0.25 : 0.05)) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func range(_ min: Binding<NumericBound>, _ max: Binding<NumericBound>) -> some View {
        HStack(spacing: 8) {
            field("Minimum", text: min.text, isInvalid: min.wrappedValue.isInvalid)
            Text("to").foregroundStyle(.inkMuted)
            field("Maximum", text: max.text, isInvalid: max.wrappedValue.isInvalid)
        }
    }

    private func field(_ prompt: String, text: Binding<String>, isInvalid: Bool = false) -> some View {
        TextField(prompt, text: text)
            .fieldSurface()
            .foregroundStyle(isInvalid ? Color.danger : Color.ink)
            .help(isInvalid ? "Not recognized, so it isn't applied" : "")
    }
}

/// In place of the list when filters or the search hide every request.
struct NoMatchesView: View {
    let clear: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No matching requests", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("No captured request matches the search and filters.")
        } actions: {
            Button("Clear Search and Filters", action: clear).buttonStyle(.pill)
        }
    }
}
