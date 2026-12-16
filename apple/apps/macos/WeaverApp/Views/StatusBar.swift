import SwiftUI
import WeaverCore
import InspectorKit
import UniformTypeIdentifiers

/// Bottom status bar: search with its scope, selection count, throughput, and HAR
/// export (M1.3 / M1.5).
struct StatusBar: View {
    @EnvironmentObject var controller: CaptureController
    @Binding var searchText: String
    @Binding var searchScope: FlowSearchScope
    let isSearching: Bool
    let visibleCount: Int
    let totalCount: Int
    var showsSaved = false

    @State private var isExporting = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 11))
            TextField(searchPrompt, text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(maxWidth: 320)
            if isSearching {
                ProgressView().controlSize(.mini).accessibilityLabel("Searching")
            }
            if !searchText.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { searchText = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Picker("Search in", selection: $searchScope) {
                ForEach(FlowSearchScope.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Where to search")
            .disabled(showsSaved)

            Divider().frame(height: 14)

            Text("\(visibleCount)/\(totalCount) shown")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            Label(byteRate(controller.bytesIn), systemImage: "arrow.down")
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            Label(byteRate(controller.bytesOut), systemImage: "arrow.up")
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)

            Divider().frame(height: 14)

            Button {
                isExporting = true
            } label: {
                Label("Export HAR", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11))
            }
            .disabled(controller.flows.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .fileExporter(
            isPresented: $isExporting,
            document: HARDocument(flows: isExporting ? controller.flows : [], marks: controller.marks.marks),
            contentType: .json,
            defaultFilename: "weaver-session"
        ) { _ in }
    }

    private var searchPrompt: String {
        if showsSaved { return "Search saved requests…" }
        switch searchScope {
        case .url: return "Search URL, method, status…"
        case .headers: return "Search headers…"
        case .body: return "Search bodies…"
        case .all: return "Search URLs, headers and bodies…"
        }
    }

    private func byteRate(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}
