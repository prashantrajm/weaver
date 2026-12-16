#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Opens the method, status, content type, size and duration filters.
struct FilterButton<Face: View>: View {
    @Binding var filter: FlowFilter
    let flows: [Flow]
    @ViewBuilder let face: (_ open: @escaping () -> Void) -> Face
    @State private var isPresented = false

    var body: some View {
        face { isPresented = true }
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
        SheetFrame(title: "Filters", confirm: .init(title: "Done") { dismiss() }, close: { dismiss() }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    group("Method") {
                        WrapLayout { ForEach(methods, id: \.self) { choice($0, $0, in: $filter.methods) } }
                    }
                    group("Status") {
                        WrapLayout { ForEach(FlowFilter.Status.allCases) { choice($0.rawValue, $0, in: $filter.statuses) } }
                        field("Codes, such as 401, 500-503", text: $filter.statusCodes.text,
                              isInvalid: filter.statusCodes.isInvalid)
                            .keyboardType(.numbersAndPunctuation)
                        if filter.statusCodes.isInvalid {
                            Text("Codes that aren't recognized are ignored.").font(.caption).foregroundStyle(.inkFaint)
                        }
                    }
                    group("Response content type") {
                        field("Contains, such as image/png", text: $filter.contentType)
                            .keyboardType(.URL)
                    }
                    group("Response size (KB)") { range($filter.minSizeKB, $filter.maxSizeKB) }
                    group("Duration (ms)") { range($filter.minDurationMS, $filter.maxDurationMS) }
                    Button("Reset Filters") { withAnimation(.snappy) { filter = FlowFilter() } }
                        .buttonStyle(.block(.plain))
                        .disabled(filter == FlowFilter())
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .presentationDetents([.medium, .large])
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ListHeading(title: title)
            content()
        }
    }

    private func choice<Value: Hashable>(_ title: String, _ value: Value, in selection: Binding<Set<Value>>) -> some View {
        let isOn = selection.wrappedValue.contains(value)
        return Chip(title: title, isSelected: isOn) {
            if isOn { selection.wrappedValue.remove(value) } else { selection.wrappedValue.insert(value) }
        }
    }

    private func range(_ min: Binding<NumericBound>, _ max: Binding<NumericBound>) -> some View {
        HStack {
            field("Minimum", text: min.text, isInvalid: min.wrappedValue.isInvalid)
            Text("to").foregroundStyle(.inkMuted)
            field("Maximum", text: max.text, isInvalid: max.wrappedValue.isInvalid)
        }
        .keyboardType(.decimalPad)
    }

    private func field(_ prompt: String, text: Binding<String>, isInvalid: Bool = false) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(.inkFaint))
            .font(.subheadline)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(isInvalid ? Color.danger : .ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.raised, in: .rect(cornerRadius: 14))
            .accessibilityLabel(prompt)
    }
}

/// In place of a list when filters or the search hide every request.
struct NoMatchesView: View {
    let clear: () -> Void

    var body: some View {
        EmptyState("No matching requests", message: "No captured request matches the search and filters.") {
            Button("Clear Search and Filters", action: clear).buttonStyle(.pill)
        }
    }
}
#endif
