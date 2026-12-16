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
/// searches run off the main thread. Starts with the home list's search, so the
/// requests that put this host in its results are the ones shown.
struct DomainRequestsScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var marks: FlowMarks
    let selection: SidebarSelection

    @StateObject private var search = FlowSearchModel()
    @State private var tookHomeSearch = false
    /// The flow whose request is open in the editor sheet.
    @State private var editing: Flow?
    @State private var editingNote: Flow?
    @State private var saving: SavedRequestForm?
    /// Bumped on each resend, for haptic feedback.
    @State private var resendCount = 0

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
                    Button("Save Request…", systemImage: "bookmark") { saving = SavedRequestForm(saving: flow) }
                        .disabled(!SavedRequests.canSave(flow))
                    Section {
                        FlowMarkMenuItems(flowID: flow.id) { editingNote = flow }
                    }
                    if flow.canResend {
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
        .sheet(item: $saving) { SavedRequestSheet(form: $0) }
        .sheet(item: $editingNote) { NoteEditorSheet(flow: $0) }
        .sensoryFeedback(.success, trigger: resendCount)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search \(search.scope == .url ? "URL, method, status" : search.scope.rawValue.lowercased())")
        .searchScopes($search.scope, activation: .onSearchPresentation) {
            ForEach(FlowSearchScope.allCases) { Text($0.rawValue).tag($0) }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: search.key(for: flows)) { await search.update(flows) }
        .onAppear {
            guard !tookHomeSearch else { return }
            tookHomeSearch = true
            search.query = inspector.searchText
            search.scope = inspector.searchScope
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                FilterButton(filter: $inspector.filter, flows: store.flows)
                    .labelStyle(.iconOnly)
                    .tint(inspector.filter.isActive ? .accentColor : nil)
            }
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
            if visibleFlows.isEmpty {
                if search.isSearching {
                    ProgressView("Searching…")
                } else if inspector.hasFilters || !search.trimmedQuery.isEmpty {
                    NoMatchesView {
                        inspector.clearFilters()
                        search.query = ""
                    }
                } else {
                    ContentUnavailableView("No requests", systemImage: "tray",
                                           description: Text("Nothing has been captured here yet."))
                }
            }
        }
    }

    /// `flows` narrowed by the search.
    private var visibleFlows: [Flow] { flows.filter { search.matches($0, marks: marks) } }

    private var title: String {
        switch selection {
        case .allTraffic: return "All Traffic"
        case .marked: return "Marked"
        case .saved: return "Saved"
        case .app(let name): return name
        case .domain(let host): return host
        }
    }

    private var flows: [Flow] {
        marks.pinnedFirst(store.flows.filter { flow in
            switch selection {
            case .allTraffic: return true
            case .marked: return marks.isMarked(flow.id)
            case .saved: return false
            case .app(let name): return flow.appDisplayName == name
            case .domain(let host): return flow.host == host
            }
        }.filter(inspector.passesFilters))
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
