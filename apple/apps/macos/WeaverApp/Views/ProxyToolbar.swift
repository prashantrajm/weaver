import SwiftUI
import WeaverCore
import InspectorKit
import UniformTypeIdentifiers

/// Top of the main panel: what is listed and how much of it, search, and the
/// actions on the list.
struct ProxyToolbar: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var mapLocal: MapLocalStore
    @EnvironmentObject var breakpoints: BreakpointStore
    @ObservedObject var model: InspectorViewModel
    let visibleCount: Int
    let totalCount: Int

    @State private var showRules = false
    @State private var showMapLocal = false
    @State private var showBreakpoints = false
    @State private var isExporting = false
    @FocusState private var isSearchFocused: Bool

    private var showsSaved: Bool { model.sidebarSelection == .saved }

    var body: some View {
        HStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text(visibleCount == totalCount ? "\(totalCount)" : "\(visibleCount) of \(totalCount)")
                    .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.inkFaint)
                    .fixedSize()
            }
            Spacer(minLength: 16)
            search.frame(minWidth: 180, idealWidth: 320, maxWidth: 360)
            Spacer().frame(width: 6)
            Button(controller.isRecording ? "Pause Recording" : "Resume Recording",
                   systemImage: controller.isRecording ? "pause.circle" : "record.circle") {
                controller.isRecording.toggle()
            }
            .buttonStyle(.icon(isOn: !controller.isRecording))
            .disabled(!controller.isRunning)
            .help(controller.isRecording ? "Pause recording" : "Resume recording")
            Button("Host Rules", systemImage: "arrow.triangle.branch") { showRules = true }
                .buttonStyle(.icon(isOn: controller.isAllowListActive))
                .help(controller.isAllowListActive
                      ? "Only the allow list is being captured"
                      : "Bypass, block and allow lists")
                .popover(isPresented: $showRules, arrowEdge: .bottom) {
                    HostRulesEditorView(tab: controller.isAllowListActive ? .allow : .bypass)
                        .environmentObject(controller)
                }
            Button("Map Local", systemImage: "arrow.down.doc") { showMapLocal = true }
                .buttonStyle(.icon(isOn: mapLocal.enabledCount > 0))
                .help(mapLocal.enabledCount > 0
                      ? "\(mapLocal.enabledCount) Map Local rules answer with local files"
                      : "Answer matching URLs with local files")
                .popover(isPresented: $showMapLocal, arrowEdge: .bottom) {
                    MapLocalListView { showMapLocal = false }
                        .environmentObject(controller)
                        .environmentObject(mapLocal)
                }
            Button("Breakpoints", systemImage: "pause.circle") { showBreakpoints = true }
                .buttonStyle(.icon(isOn: breakpoints.enabledCount > 0))
                .help(breakpoints.enabledCount > 0
                      ? "\(breakpoints.enabledCount) breakpoints stop matching requests"
                      : "Pause matching requests or responses to edit them")
                .popover(isPresented: $showBreakpoints, arrowEdge: .bottom) {
                    BreakpointListView { showBreakpoints = false }
                        .environmentObject(controller)
                        .environmentObject(breakpoints)
                }
            Button("Clear", systemImage: "trash", action: controller.clear)
                .buttonStyle(.icon)
                .disabled(controller.session != nil)
                .help("Clear all traffic")
            Menu {
                Button("Export HAR…") { isExporting = true }.disabled(controller.flows.isEmpty)
                Divider()
                Toggle("Skip Apple services (Spotlight, iTunes, iCloud…)", isOn: $controller.skipAppleServices)
                Toggle("Block HTTP/3 (force TCP for capture)", isOn: $controller.blockHTTP3)
                Divider()
                Button("Reveal CA Certificate in Finder", action: controller.revealCACertificate)
                Button("Re-check Trust State", action: controller.refreshTrustState)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.icon)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(height: 46)
        .fileExporter(
            isPresented: $isExporting,
            document: HARDocument(flows: isExporting ? controller.flows : [], marks: controller.marks.marks),
            contentType: .json,
            defaultFilename: "weaver-session"
        ) { _ in }
        .background {
            Button("Find") { isSearchFocused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }

    private var title: String {
        switch model.sidebarSelection {
        case .allTraffic: return "All Traffic"
        case .marked: return "Marked"
        case .saved: return "Saved"
        case .app(let name), .domain(let name): return name
        }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(.inkFaint)
            TextField("", text: $model.searchText, prompt: Text(searchPrompt).foregroundStyle(.inkFaint))
                .font(.system(size: 12))
                .focused($isSearchFocused)
                .onExitCommand { model.searchText = "" }
                .accessibilityLabel("Search")
            if model.search.isSearching {
                ProgressView().controlSize(.mini).accessibilityLabel("Searching")
            }
            if !model.searchText.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { model.searchText = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.inkFaint)
            }
            if !showsSaved {
                Menu {
                    Picker("Search in", selection: $model.searchScope) {
                        ForEach(FlowSearchScope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(model.searchScope.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(.inkMuted)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Where to search")
            }
        }
        .fieldSurface()
    }

    private var searchPrompt: String {
        if showsSaved { return "Search saved requests" }
        switch model.searchScope {
        case .url: return "Search URL, method, status"
        case .headers: return "Search headers"
        case .body: return "Search bodies"
        case .all: return "Search everything"
        }
    }
}
