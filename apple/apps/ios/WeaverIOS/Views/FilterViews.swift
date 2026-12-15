#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Opens the method, status, content type, size and duration filters.
struct FilterButton: View {
    @Binding var filter: FlowFilter
    let flows: [Flow]
    /// Sized like the type chips beside it.
    var isChip = false
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Label(filter.isActive ? "Filters (\(filter.activeCount))" : "Filters",
                  systemImage: "line.3.horizontal.decrease")
                .padding(.horizontal, isChip ? 8 : 0)
                .padding(.vertical, isChip ? 7 : 0)
        }
        .sheet(isPresented: $isPresented) {
            FilterSheet(filter: $filter, methods: filter.methodChoices(in: flows))
        }
    }
}

private struct FilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filter: FlowFilter
    let methods: [String]

    var body: some View {
        NavigationStack {
            Form {
                Section("Method") {
                    grid { ForEach(methods, id: \.self) { choice($0, $0, in: $filter.methods) } }
                }
                Section {
                    grid { ForEach(FlowFilter.Status.allCases) { choice($0.rawValue, $0, in: $filter.statuses) } }
                    field("Codes, such as 401, 500-503", text: $filter.statusCodes.text,
                          isInvalid: filter.statusCodes.isInvalid)
                        .keyboardType(.numbersAndPunctuation)
                } header: {
                    Text("Status")
                } footer: {
                    if filter.statusCodes.isInvalid { Text("Codes that aren't recognized are ignored.") }
                }
                Section("Response content type") {
                    field("Contains, such as image/png", text: $filter.contentType)
                        .keyboardType(.URL)
                }
                Section("Response size (KB)") { range($filter.minSizeKB, $filter.maxSizeKB) }
                Section("Duration (ms)") { range($filter.minDurationMS, $filter.maxDurationMS) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { filter = FlowFilter() }
                        .disabled(filter == FlowFilter())
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8, content: content)
    }

    private func choice<Value: Hashable>(_ title: String, _ value: Value, in selection: Binding<Set<Value>>) -> some View {
        Toggle(isOn: Binding(get: { selection.wrappedValue.contains(value) }, set: { isOn in
            if isOn { selection.wrappedValue.insert(value) } else { selection.wrappedValue.remove(value) }
        })) {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity)
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }

    private func range(_ min: Binding<NumericBound>, _ max: Binding<NumericBound>) -> some View {
        HStack {
            field("Minimum", text: min.text, isInvalid: min.wrappedValue.isInvalid)
            Text("to").foregroundStyle(.secondary)
            field("Maximum", text: max.text, isInvalid: max.wrappedValue.isInvalid)
        }
        .keyboardType(.decimalPad)
    }

    private func field(_ prompt: String, text: Binding<String>, isInvalid: Bool = false) -> some View {
        TextField(prompt, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(isInvalid ? Color.red : Color.primary)
    }
}

/// In place of a list when filters or the search hide every request.
struct NoMatchesView: View {
    let clear: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No Matching Requests", systemImage: "line.3.horizontal.decrease")
        } description: {
            Text("No captured request matches the search and filters.")
        } actions: {
            Button("Clear Search and Filters", action: clear)
        }
    }
}
#endif
