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
                .navigationLinkIndicatorVisibility(.hidden)
                .flatRow(background: marks[flow.id].highlight?.color.opacity(0.14) ?? .clear)
                .swipeActions(edge: .leading) {
                    Button(marks[flow.id].isPinned ? "Unpin" : "Pin",
                           systemImage: marks[flow.id].isPinned ? "pin.slash" : "pin") {
                        withAnimation { marks.togglePin(flow.id) }
                    }
                    .tint(.warning)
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
                    Section {
                        Button("Block \(flow.host)", systemImage: "nosign") { store.add(flow.host, to: .block) }
                        Button("Capture Only \(flow.host)", systemImage: "checkmark.circle") {
                            store.add(flow.host, to: .allow)
                        }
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
        .screen(title, subtitle: subtitle,
                search: ScreenSearch(text: $search.query,
                                     prompt: "Search \(search.scope == .url ? "URL, method, status" : search.scope.rawValue.lowercased())",
                                     scope: $search.scope)) {
            FilterButton(filter: $inspector.filter, flows: store.flows) { open in
                Menu {
                    Button(inspector.filter.isActive ? "Filters (\(inspector.filter.activeCount))…" : "Filters…",
                           systemImage: "line.3.horizontal.decrease", action: open)
                    if case .domain(let host) = selection {
                        Button("Clear Requests", systemImage: "trash", role: .destructive) { store.clearDomain(host) }
                            .disabled(store.session != nil)
                    }
                } label: {
                    RoundIcon(systemImage: inspector.filter.isActive ? "line.3.horizontal.decrease" : "ellipsis",
                              isOn: inspector.filter.isActive)
                }
                .accessibilityLabel("More")
            }
        }
        .task(id: search.key(for: flows)) { await search.update(flows) }
        .onAppear {
            guard !tookHomeSearch else { return }
            tookHomeSearch = true
            search.query = inspector.searchText
            search.scope = inspector.searchScope
        }
        .overlay {
            if visibleFlows.isEmpty {
                if search.isSearching {
                    ProgressView()
                } else if inspector.hasFilters || !search.trimmedQuery.isEmpty {
                    NoMatchesView {
                        inspector.clearFilters()
                        search.query = ""
                    }
                } else {
                    EmptyState("No requests", message: "Nothing has been captured here yet.")
                }
            }
        }
    }

    /// `flows` narrowed by the search.
    private var visibleFlows: [Flow] { flows.filter { search.matches($0, marks: marks) } }

    private var subtitle: String { flows.count == 1 ? "1 request" : "\(flows.count) requests" }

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

/// A single request: how it ended, then method, status, duration, size and
/// protocol with the time it was sent on the right, then the whole endpoint,
/// wrapped rather than cut, with its query quietened.
struct RequestRow: View {
    let flow: Flow
    var mark = FlowMark()
    /// For lists that mix hosts.
    var showsHost = false

    var body: some View {
        let outcome = FlowPresentation.outcome(flow)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: outcome.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(outcome.color)
                .frame(width: 20, height: 18)
                .accessibilityLabel(outcome.label)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    facts
                    Spacer(minLength: 0)
                    Text(FlowPresentation.timeOfDay(flow.startedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.inkFaint)
                        .fixedSize()
                }
                endpoint
                if showsHost {
                    Text(flow.host).font(.caption).foregroundStyle(.inkFaint).lineLimit(1)
                }
                if !mark.note.isEmpty {
                    Label(mark.note, systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
    }

    private var endpoint: some View {
        Text("\(badges)\(target)")
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var badges: Text {
        var text = Text(verbatim: "")
        if mark.isPinned {
            text = Text("\(text)\(Text(Image(systemName: "pin.fill")).font(.caption2).foregroundStyle(.warning).accessibilityLabel("Pinned")) ")
        }
        if flow.isReplay {
            text = Text("\(text)\(Text(Image(systemName: "arrow.clockwise")).font(.caption2.weight(.bold)).foregroundStyle(.brand).accessibilityLabel("Replay")) ")
        }
        return text
    }

    private var target: Text {
        if let graphQL = flow.graphQL {
            return Text(graphQL.title)
                .foregroundStyle(GraphQLPresentation.kindColor(graphQL.operations.first?.kind))
        }
        let parts = FlowPresentation.pathAndQuery(flow.path)
        let path = Text(verbatim: parts.path).foregroundStyle(.ink)
        guard let query = parts.query else { return path }
        return Text("\(path)\(Text(verbatim: query).foregroundStyle(.inkMuted))")
    }

    private var facts: some View {
        let status = FlowPresentation.statusText(flow)
        return HStack(spacing: 8) {
            Text(flow.method)
                .fontWeight(.semibold)
                .foregroundStyle(FlowPresentation.methodColor(flow.method))
            Text(status.text).fontWeight(.semibold).foregroundStyle(status.color)
            if let ms = flow.durationMS, let duration = FlowPresentation.durationString(ms) {
                Text(duration).foregroundStyle(ms < 1000 ? Color.inkMuted : FlowPresentation.durationColor(ms))
            }
            Text(FlowPresentation.sizeLabel(flow)).foregroundStyle(.inkMuted)
            Text(FlowPresentation.protoLabel(flow)).foregroundStyle(.inkFaint)
            if !flow.isTLS {
                Image(systemName: "lock.open").foregroundStyle(.inkFaint).accessibilityLabel("Not encrypted")
            }
        }
        .font(.caption.monospaced())
        .lineLimit(1)
    }
}
#endif
