import SwiftUI
import WeaverCore
import InspectorKit

/// Top-level three-region layout — the conventional inspector shell:
/// sidebar (grouping and capture) beside one inset panel that holds the traffic
/// list over the detail.
///
/// Screen state and all list/group derivation live in `InspectorViewModel`;
/// the captured data lives in `CaptureController`. This view just wires them
/// together and lays out the regions.
struct ContentView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var marks: FlowMarks
    @EnvironmentObject var saved: SavedRequests
    @EnvironmentObject var breakpoints: BreakpointStore
    @StateObject private var model = InspectorViewModel()
    @AppStorage("sidebar.width") private var sidebarWidth = 236.0
    @State private var dragStart: Double?

    var body: some View {
        let showsSaved = model.sidebarSelection == .saved
        let savedGroups = showsSaved ? saved.groups(matching: model.searchText) : []
        let visibleFlows = marks.pinnedFirst(model.filtered(controller.flows, marks: marks))
        HStack(spacing: 0) {
            SidebarView(model: model).frame(width: sidebarWidth)
            VStack(spacing: 0) {
                if let section = controller.settingsSection {
                    SettingsView(section: section)
                } else {
                    traffic(showsSaved: showsSaved, savedGroups: savedGroups, visibleFlows: visibleFlows)
                }
            }
            .background(.surface)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.hairline).allowsHitTesting(false) }
            .padding([.vertical, .trailing], 8)
            .overlay(alignment: .leading) { sidebarHandle }
        }
        .foregroundStyle(.ink)
        .background(.canvas)
        .ignoresSafeArea()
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
            controller.settingsSection = nil
            if !model.filtered(controller.flows, marks: marks).contains(where: { $0.id == id }) {
                model.sidebarSelection = .allTraffic
                model.clearFilters()
            }
            model.selectedFlowID = id
        }
        .sheet(item: $controller.editor) { RequestEditorView(editor: $0) }
        .sheet(item: $controller.savedForm) { SavedRequestFormView(form: $0) }
        .sheet(item: $controller.mapLocalForm) { MapLocalRuleSheet(form: $0) }
        .sheet(item: $controller.breakpointForm, onDismiss: controller.showNextPause) { BreakpointRuleSheet(form: $0) }
        .sheet(item: $controller.pausedEditor, onDismiss: controller.showNextPause) { PausedEditorSheet(editor: $0) }
        .onChange(of: breakpoints.paused) { controller.showNextPause() }
        .alert("Map Local", isPresented: Binding(get: { controller.mapLocalError != nil },
                                                 set: { if !$0 { controller.mapLocalError = nil } })) {
            Button("OK") {}
        } message: {
            Text(controller.mapLocalError ?? "")
        }
        .alert("Saved Requests", isPresented: Binding(get: { saved.errorMessage != nil },
                                                      set: { if !$0 { saved.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(saved.errorMessage ?? "")
        }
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

    @ViewBuilder
    private func traffic(showsSaved: Bool, savedGroups: [SavedRequests.Group], visibleFlows: [Flow]) -> some View {
        ProxyToolbar(model: model,
                     visibleCount: showsSaved ? savedGroups.reduce(0) { $0 + $1.requests.count } : visibleFlows.count,
                     totalCount: showsSaved ? saved.requests.count : controller.flows.count)
        Hairline()
        if !breakpoints.paused.isEmpty {
            PausedBanner(count: breakpoints.paused.count, isReviewing: controller.pausedEditor != nil,
                         review: { breakpoints.paused.first.map(controller.review) },
                         resumeAll: breakpoints.resumeAll)
            Hairline()
        }
        if let session = controller.session {
            SessionBanner(session: session, isCapturing: controller.isRunning, close: controller.closeSession)
            Hairline()
        }
        if showsSaved {
            SavedRequestsView(groups: savedGroups)
        } else {
            HStack(spacing: 0) {
                TypeFilterTabs(selection: $model.typeFilter)
                FilterButton(filter: $model.filter, flows: controller.flows)
                    .padding(.horizontal, 10)
            }
            Hairline()
            if controller.flows.isEmpty {
                if controller.trustChecked, controller.captureThisMac, controller.trustState != .trusted {
                    TrustGuideView()
                } else {
                    EmptyCapture(isRunning: controller.isRunning)
                }
            } else {
                VSplitView {
                    TrafficListView(flows: visibleFlows, selection: $model.selectedFlowID)
                        .overlay {
                            if visibleFlows.isEmpty, !model.search.isSearching {
                                if model.hasFilters || !model.search.trimmedQuery.isEmpty {
                                    NoMatchesView(clear: model.clearFilters)
                                } else {
                                    EmptyPane(text: "Nothing here yet")
                                }
                            }
                        }
                        .frame(minHeight: 180)
                    DetailPaneView(flow: model.selectedFlow(in: controller.flows))
                        .frame(minHeight: 180)
                }
            }
        }
    }

    private var sidebarHandle: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(.rect)
            .offset(x: -5)
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragStart ?? sidebarWidth
                    dragStart = start
                    sidebarWidth = min(max(start + drag.translation.width, 200), 360)
                }
                .onEnded { _ in dragStart = nil })
            .accessibilityHidden(true)
    }
}

private struct EmptyCapture: View {
    let isRunning: Bool

    var body: some View {
        VStack(spacing: 8) {
            WebBackdrop().frame(width: 300).padding(.bottom, -40)
            Text(isRunning ? "Waiting for traffic" : "Nothing caught yet")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.ink)
            Text(isRunning
                 ? "Requests appear here as apps make them. To capture a phone, set its Wi-Fi proxy to the address on the left."
                 : "Start capture to see this Mac's requests, or those of a device that uses it as its proxy.")
                .font(.system(size: 12.5)).foregroundStyle(.inkMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
