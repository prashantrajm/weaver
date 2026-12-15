#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// The request list for one domain (or app), pushed from the home list. Each
/// row is a compact request summary; tapping pushes the detail screen. Row
/// formatting comes entirely from `FlowPresentation` so the view stays thin.
///
/// Searchable across this host's requests: URL (with method and status code)
/// by default, or headers, bodies, or everything via the search scopes. Body
/// searches run off the main thread.
struct DomainRequestsScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var marks: FlowMarks
    let selection: SidebarSelection

    @State private var query = ""
    @State private var scope: FlowSearchScope = .url
    /// Result of the last background (header/body) search; nil until it lands.
    @State private var backgroundMatches: Set<Flow.ID>?
    /// The flow whose request is open in the editor sheet.
    @State private var editing: Flow?
    @State private var editingNote: Flow?
    /// Bumped on each resend, for haptic feedback.
    @State private var resendCount = 0

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        List {
            ForEach(visibleFlows) { flow in
                NavigationLink(value: flow.id) {
                    RequestRow(flow: flow, mark: marks[flow.id], showsHost: selection == .marked)
                }
                .listRowBackground(marks[flow.id].highlight?.color.opacity(0.18))
                .swipeActions(edge: .leading) {
                    Button(marks[flow.id].isPinned ? "Unpin" : "Pin",
                           systemImage: marks[flow.id].isPinned ? "pin.slash" : "pin") {
                        withAnimation { marks.togglePin(flow.id) }
                    }
                    .tint(.orange)
                }
                .contextMenu {
                    Section {
                        FlowMarkMenuItems(flowID: flow.id) { editingNote = flow }
                    }
                    if IOSCaptureStore.canReplay(flow) {
                        Section {
                            ReplayMenuItems(resend: {
                                if store.resend(flow) != nil { resendCount += 1 }
                            }, edit: { editing = flow })
                        }
                    }
                    Button("Copy URL", systemImage: "link") {
                        UIPasteboard.general.string = flow.url.absoluteString
                    }
                    if !flow.bypassed {
                        CopyAsMenuItems(flow: flow)
                    }
                }
            }
        }
        .listStyle(.plain)
        .sheet(item: $editing) { flow in
            RequestEditorScreen(flow: flow)
        }
        .sheet(item: $editingNote) { NoteEditorSheet(flow: $0) }
        .sensoryFeedback(.success, trigger: resendCount)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search \(scope.rawValue.lowercased())")
        .searchScopes($scope, activation: .onSearchPresentation) {
            ForEach(FlowSearchScope.allCases) { Text($0.rawValue).tag($0) }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: BackgroundSearchKey(query: trimmedQuery, scope: scope, flowIDs: flows.map(\.id))) {
            await runBackgroundSearch()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if case .domain(let host) = selection {
                    Button("Clear", systemImage: "trash", role: .destructive) {
                        store.clearDomain(host)
                    }
                    .disabled(store.session != nil)
                }
            }
        }
        .overlay {
            if flows.isEmpty {
                ContentUnavailableView("No requests", systemImage: "tray",
                                       description: Text("Nothing matches the current filter here yet."))
            } else if !trimmedQuery.isEmpty, visibleFlows.isEmpty, !isSearchPending {
                ContentUnavailableView.search(text: trimmedQuery)
            }
        }
    }

    // MARK: - Search

    private struct BackgroundSearchKey: Equatable {
        let query: String
        let scope: FlowSearchScope
        let flowIDs: [Flow.ID]
    }

    private var isSearchPending: Bool {
        !trimmedQuery.isEmpty && scope.isExpensive && backgroundMatches == nil
    }

    /// `flows` narrowed by the search. URL search is cheap and runs inline;
    /// header/body search uses the background result (all rows stay visible
    /// until the first one arrives).
    private var visibleFlows: [Flow] {
        guard !trimmedQuery.isEmpty else { return flows }
        if scope.isExpensive {
            guard let backgroundMatches else { return flows }
            return flows.filter { backgroundMatches.contains($0.id) || (scope == .all && noteMatches($0)) }
        }
        return flows.filter {
            FlowSearch.matches($0, query: trimmedQuery, scope: scope) || (scope == .url && noteMatches($0))
        }
    }

    private func noteMatches(_ flow: Flow) -> Bool { marks.noteMatches(flow.id, query: trimmedQuery) }

    private func runBackgroundSearch() async {
        guard !trimmedQuery.isEmpty, scope.isExpensive else {
            backgroundMatches = nil
            return
        }
        // Debounce typing; .task(id:) cancels this when the inputs change.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let snapshot = flows, query = trimmedQuery, scope = scope
        let ids = await Task.detached(priority: .userInitiated) {
            FlowSearch.matchingIDs(snapshot, query: query, scope: scope)
        }.value
        guard !Task.isCancelled else { return }
        backgroundMatches = ids
    }

    private var title: String {
        switch selection {
        case .allTraffic: return "All Traffic"
        case .marked: return "Marked"
        case .app(let name): return name
        case .domain(let host): return host
        }
    }

    private var flows: [Flow] {
        marks.pinnedFirst(store.flows.filter { flow in
            switch selection {
            case .allTraffic: return true
            case .marked: return marks.isMarked(flow.id)
            case .app(let name): return flow.appDisplayName == name
            case .domain(let host): return flow.host == host
            }
        }.filter { flow in
            guard let typeFilter = inspector.typeFilter else { return true }
            return flow.kind == typeFilter
        })
    }
}

/// A single request row: status dot, method, path, status code, size/duration,
/// and — trailing — the wall-clock time it was sent plus its TLS lock.
struct RequestRow: View {
    let flow: Flow
    var mark = FlowMark()
    /// For lists that mix hosts.
    var showsHost = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(FlowPresentation.statusDotColor(flow))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                if showsHost {
                    Text(flow.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if mark.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Pinned")
                    }
                    if flow.isReplay {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Replay")
                    }
                    Text(flow.method)
                        .font(.caption.weight(.bold).monospaced())
                        .foregroundStyle(FlowPresentation.methodColor(flow.method))
                    if let graphQL = flow.graphQL {
                        Text(graphQL.title)
                            .font(.subheadline.weight(.medium).monospaced())
                            .foregroundStyle(GraphQLPresentation.kindColor(graphQL.operations.first?.kind))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(flow.path.isEmpty ? "/" : flow.path)
                            .font(.subheadline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                HStack(spacing: 8) {
                    statusBadge
                    Text(FlowPresentation.protoLabel(flow))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    if let duration = FlowPresentation.durationString(flow.durationMS), let ms = flow.durationMS {
                        Label(duration, systemImage: "timer")
                            .labelStyle(.titleAndIcon)
                            .font(.caption2.monospaced())
                            .foregroundStyle(FlowPresentation.durationColor(ms))
                    }
                    Text(FlowPresentation.sizeLabel(flow))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                if !mark.note.isEmpty {
                    Label(mark.note, systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(FlowPresentation.timeOfDay(flow.startedAt))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Image(systemName: flow.isTLS ? "lock.fill" : "lock.open")
                    .font(.caption2)
                    .foregroundStyle(flow.isTLS ? .green : .secondary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusBadge: some View {
        if flow.bypassed {
            Text("BYPASS").font(.caption2.weight(.bold).monospaced()).foregroundStyle(.secondary)
        } else if flow.tlsInterceptionFailed {
            Text("PINNED").font(.caption2.weight(.bold).monospaced()).foregroundStyle(.orange)
        } else if let status = GRPCPresentation.failure(flow) {
            Text(status.name)
                .font(.caption2.weight(.semibold).monospaced())
                .foregroundStyle(GRPCPresentation.statusColor(status))
        } else if let code = flow.statusCode {
            Text("\(code)")
                .font(.caption2.weight(.semibold).monospaced())
                .foregroundStyle(FlowPresentation.statusCodeColor(code))
        } else if flow.error != nil {
            Text("ERR").font(.caption2.weight(.bold).monospaced()).foregroundStyle(.red)
        } else {
            Text("…").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
#endif
