import SwiftUI
import WeaverCore
import InspectorKit

/// Top-level three-region layout — the conventional inspector shell:
/// sidebar (grouping) · traffic list + type tabs · detail pane, with a toolbar
/// and a bottom status bar.
///
/// Screen state and all list/group derivation live in `InspectorViewModel`;
/// the captured data lives in `CaptureController`. This view just wires them
/// together and lays out the regions.
struct ContentView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var marks: FlowMarks
    @StateObject private var model = InspectorViewModel()

    var body: some View {
        let visibleFlows = marks.pinnedFirst(model.filtered(controller.flows, marks: marks))
        VStack(spacing: 0) {
            ProxyToolbar()
            Divider()
            if let session = controller.session {
                SessionBanner(session: session, isCapturing: controller.isRunning, close: controller.closeSession)
                Divider()
            }
            HSplitView {
                SidebarView(model: model)
                    .frame(minWidth: 200, idealWidth: 240, maxWidth: 340)

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        TypeFilterTabs(selection: $model.typeFilter)
                        FilterButton(filter: $model.filter, flows: controller.flows)
                            .padding(.horizontal, 10)
                    }
                    Divider()
                    VSplitView {
                        TrafficListView(flows: visibleFlows, selection: $model.selectedFlowID)
                            .overlay {
                                if visibleFlows.isEmpty, !controller.flows.isEmpty, !model.search.isSearching,
                                   model.hasFilters || !model.search.trimmedQuery.isEmpty {
                                    NoMatchesView(clear: model.clearFilters)
                                }
                            }
                            .frame(minHeight: 180)
                        DetailPaneView(flow: model.selectedFlow(in: controller.flows))
                            .frame(minHeight: 180)
                    }
                }
                .frame(minWidth: 520)
            }
            Divider()
            StatusBar(searchText: $model.searchText, searchScope: $model.searchScope,
                      isSearching: model.search.isSearching, visibleCount: visibleFlows.count,
                      totalCount: controller.flows.count)
        }
        .task(id: model.search.key(for: controller.flows)) {
            await model.search.update(controller.flows)
        }
        .onChange(of: controller.session?.flows.first?.id) {
            // The old list's groups and rows don't exist in the new one.
            model.sidebarSelection = .allTraffic
            model.selectedFlowID = nil
        }
        .onChange(of: controller.lastSent) { _, id in
            guard let id else { return }
            if !model.filtered(controller.flows, marks: marks).contains(where: { $0.id == id }) {
                model.sidebarSelection = .allTraffic
                model.clearFilters()
            }
            model.selectedFlowID = id
        }
        .sheet(item: $controller.editor) { RequestEditorView(editor: $0) }
        .alert("Session", isPresented: Binding(get: { controller.sessionError != nil },
                                               set: { if !$0 { controller.sessionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(controller.sessionError ?? "")
        }
        .task {
            await controller.bootstrap()
            controller.refreshTrustState()
        }
    }
}
