#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// The main capture screen: hosts with their request counts, narrowed by type
/// chips, filters and search, then connections that aren't listed as requests.
/// A host opens its request list.
struct TrafficScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var captures: TunnelCaptureReader
    @EnvironmentObject var tunnel: TunnelController
    @EnvironmentObject var marks: FlowMarks
    @EnvironmentObject var navigator: Navigator
    @AppStorage(TunnelCaptureReader.showsOtherKey) private var showsOtherConnections = false
    @State private var isOpeningSession = false
    @State private var isComposing = false

    var body: some View {
        NavigationStack(path: $navigator.traffic) {
            content
                .screen("Traffic", subtitle: subtitle, isRoot: true,
                        search: ScreenSearch(text: $inspector.searchText, prompt: "Search requests",
                                             scope: $inspector.searchScope,
                                             activation: navigator.searchActivation(.traffic))) {
                    RoundButton("New Request", systemImage: "square.and.pencil") { isComposing = true }
                    moreMenu
                } accessory: {
                    if let session = store.session {
                        SessionBanner(session: session, close: store.closeSession)
                    }
                    FilterChipBar(selection: $inspector.typeFilter, filter: $inspector.filter, flows: store.flows)
                }
                .task(id: inspector.search.key(for: store.flows)) {
                    await inspector.search.update(store.flows)
                }
                .navigationDestination(for: SidebarSelection.self) { selection in
                    DomainRequestsScreen(selection: selection)
                }
                .navigationDestination(for: Flow.ID.self) { id in
                    FlowDetailScreen(flowID: id)
                }
                .navigationDestination(for: TunnelRecordID.self) { ref in
                    TunnelConnectionDetailScreen(recordID: ref.value)
                }
                .routeDestinations()
                .sheet(isPresented: $isComposing) {
                    RequestEditorScreen(composing: { navigator.traffic.append($0.id) })
                }
                .fileImporter(isPresented: $isOpeningSession, allowedContentTypes: [.data]) { result in
                    switch result {
                    case .success(let url): Task { await store.openSession(url) }
                    case .failure(let error): store.sessionError = error.localizedDescription
                    }
                }
                .alert("Session", isPresented: Binding(get: { store.sessionError != nil },
                                                       set: { if !$0 { store.sessionError = nil } })) {
                    Button("OK") {}
                } message: {
                    Text(store.sessionError ?? "")
                }
                .onAppear { captures.startPolling() }
                .onDisappear { captures.stopPolling() }
                .onChange(of: captures.flowsVersion, initial: true) {
                    store.setTunnelFlows(captures.flows)
                }
        }
    }

    private var subtitle: String {
        let count = store.flows.count
        let requests = count == 1 ? "1 request" : "\(count) requests"
        if store.session != nil { return requests }
        return "\(tunnel.isActive ? (store.isRecording ? "Capturing" : "Paused") : "Not capturing") · \(requests)"
    }

    private var listedRecords: [TunnelCaptureRecord] {
        captures.records.filter { $0.isPlainHTTP || (showsOtherConnections && !$0.isHTTPS) }
    }

    private var tunnelRecords: [TunnelCaptureRecord] {
        // These have no method, status or body to filter on.
        guard store.session == nil, !inspector.filter.isActive else { return [] }
        let base = listedRecords
        guard !inspector.searchText.isEmpty else { return base }
        let q = inspector.searchText.lowercased()
        return base.filter { $0.host.lowercased().contains(q) || $0.note.lowercased().contains(q) }
    }

    private var filtered: [Flow] {
        // Domain list *is* the selector, so ignore sidebarSelection here; honor
        // only the filters and search. `filtered(_:)` already applies them,
        // and the home tab always keeps sidebarSelection == .allTraffic.
        inspector.filtered(store.flows, marks: marks)
    }

    @ViewBuilder
    private var content: some View {
        if store.flows.isEmpty && tunnelRecords.isEmpty && !isNarrowed {
            ScrollView {
                VStack(spacing: 12) {
                    EmptyCaptureState(isRunning: tunnel.isActive || store.isRunning)
                        .padding(.bottom, 16)
                    if let error = tunnel.lastError {
                        Text(error).font(.footnote).foregroundStyle(.danger).card(.danger.opacity(0.1))
                    }
                    if store.trustStatus != .trusted { CertificateNeededCard() }
                }
                .padding(.horizontal, 16)
                .padding(.top, 24)
            }
            .dockInset()
        } else {
            let filtered = filtered
            let groups = inspector.domainGroups(filtered)
            List {
                let markedCount = filtered.count { marks.isMarked($0.id) }
                if markedCount > 0 {
                    NavigationLink(value: SidebarSelection.marked) {
                        MarkedRow(count: markedCount)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .flatRow()
                }
                ForEach(groups) { group in
                    NavigationLink(value: SidebarSelection.domain(group.name)) {
                        DomainRow(group: group)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .flatRow()
                }
                connections("Plain HTTP", tunnelRecords.filter(\.isPlainHTTP),
                            note: "Sent by apps that don't use the system proxy. Only the first request of each connection is read.")
                connections("Other connections", tunnelRecords.filter { !$0.isPlainHTTP },
                            note: "DNS, QUIC and other traffic without a readable request. A green dot means the connection is live.")
            }
            .listStyle(.plain)
            .dockInset()
            .overlay {
                if filtered.isEmpty, tunnelRecords.isEmpty {
                    if inspector.search.isSearching {
                        ProgressView()
                    } else {
                        NoMatchesView(clear: inspector.clearFilters)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func connections(_ title: String, _ records: [TunnelCaptureRecord], note: String) -> some View {
        if !records.isEmpty {
            ListHeading(title: title, count: records.count)
                .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 6)
                .flatRow()
            ForEach(records) { record in
                NavigationLink(value: TunnelRecordID(value: record.id)) {
                    TunnelConnectionRow(record: record)
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .flatRow()
            }
            Text(note)
                .font(.caption).foregroundStyle(.inkFaint)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .flatRow()
        }
    }

    /// Something other than a lack of traffic can be why the list is empty.
    private var isNarrowed: Bool {
        (!store.flows.isEmpty || !listedRecords.isEmpty)
            && (inspector.hasFilters || !inspector.search.trimmedQuery.isEmpty)
    }

    private var moreMenu: some View {
        Menu {
            Toggle("Recording", isOn: $store.isRecording)
            Toggle("Block HTTP/3 (keep capturable)", isOn: $store.blockHTTP3)
            Section {
                Button("Open Session or HAR…", systemImage: "folder") { isOpeningSession = true }
                if !store.flows.isEmpty { SessionShareItems() }
            } footer: {
                Text("Session files include passwords and tokens found in requests.")
            }
            Button("Clear Traffic", systemImage: "trash", role: .destructive) {
                store.clear()
                captures.clear()
            }
            .disabled(store.session != nil || (store.flows.isEmpty && captures.records.isEmpty))
        } label: {
            RoundIcon(systemImage: "ellipsis")
        }
        .accessibilityLabel("More")
    }
}

extension View {
    /// Room to scroll the last row clear of the dock.
    func dockInset() -> some View {
        contentMargins(.bottom, Dock.height + 32, for: .scrollContent)
    }
}

/// One captured tunnel connection: live/closed dot, host, protocol/note, bytes.
private struct TunnelConnectionRow: View {
    let record: TunnelCaptureRecord

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: TunnelConnectionStyle.icon(record))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.inkMuted)
                .frame(width: 40, height: 40)
                .background(.surface, in: .circle)
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(record.closed ? Color.inkFaint : .success)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(.canvas, lineWidth: 2))
                        .accessibilityLabel(record.closed ? "Closed" : "Live")
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(record.host)
                    .font(.subheadline.weight(.medium)).foregroundStyle(.ink)
                    .lineLimit(1).truncationMode(.middle)
                Text("\(record.note) · ↑\(FlowPresentation.byteString(record.bytesUp)) ↓\(FlowPresentation.byteString(record.bytesDown))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(verbatim: ":\(record.port)").font(.caption.monospacedDigit()).foregroundStyle(.inkFaint)
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
    }
}

/// Shared icon/label logic for a tunnel connection (row + detail).
enum TunnelConnectionStyle {
    static func icon(_ record: TunnelCaptureRecord) -> String {
        switch record.proto {
        case "UDP": return record.port == 53 ? "list.bullet.rectangle" : "dot.radiowaves.left.and.right"
        default: return record.port == 443 ? "lock.fill" : "network"
        }
    }

    static func kind(_ record: TunnelCaptureRecord) -> String {
        if record.proto == "UDP" { return record.port == 53 ? "DNS lookup" : (record.port == 443 ? "QUIC (encrypted)" : "UDP") }
        if record.port == 443 { return "HTTPS (encrypted)" }
        if record.port == 80 { return "HTTP" }
        return "TCP"
    }
}

private struct MarkedRow: View {
    let count: Int

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "pin.fill")
                .font(.system(size: 15, weight: .medium)).foregroundStyle(.warning)
                .frame(width: 40, height: 40)
                .background(.warning.opacity(0.14), in: .circle)
            Text("Marked").font(.body.weight(.medium)).foregroundStyle(.ink)
            Spacer()
            Text("\(count)").font(.footnote.monospacedDigit()).foregroundStyle(.inkFaint)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
}

/// A host: its initial, how many requests it got, how many of those failed,
/// and when the last one was sent.
private struct DomainRow: View {
    let group: FlowGroup

    var body: some View {
        HStack(spacing: 14) {
            HostAvatar(group.name)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(group.name)
                        .font(.body.weight(.medium)).foregroundStyle(.ink)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let latest = group.latest {
                        Text(latest.formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit()).foregroundStyle(.inkFaint)
                    }
                }
                HStack(spacing: 5) {
                    Text("^[\(group.count) request](inflect: true)").foregroundStyle(.inkMuted)
                    if group.failures > 0 {
                        Text("·").foregroundStyle(.inkFaint)
                        Text("\(group.failures) failed").foregroundStyle(.danger)
                    }
                }
                .font(.footnote)
                .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
    }
}

private struct EmptyCaptureState: View {
    let isRunning: Bool
    var body: some View {
        EmptyState(isRunning ? "Waiting for traffic" : "Nothing caught yet",
                   message: isRunning
                       ? "Requests from this device appear here as apps make them."
                       : "Tap play to capture this device's HTTPS traffic. The first time, iOS asks you to allow the VPN.")
    }
}

/// Shown while there's no traffic until the CA is trusted: without it the VPN
/// still captures connections, but HTTPS stays encrypted.
private struct CertificateNeededCard: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        NavigationLink(value: Route.certificates) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark.seal")
                    .font(.system(size: 20, weight: .medium)).foregroundStyle(.warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.trustStatus == .installedNotTrusted
                         ? "Turn on Full Trust for the certificate"
                         : "Install the certificate")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.ink)
                    Text("Needed to decrypt HTTPS. Until then, connections show up but stay encrypted.")
                        .font(.caption).foregroundStyle(.inkMuted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .card()
        }
        .buttonStyle(.press)
    }
}

/// Manual alternative to the VPN: point the device's Wi-Fi proxy at the in-app
/// proxy, or tap Run self-test to prove the decrypt pipeline works right now.
/// Shown in Settings ▸ Wi-Fi Proxy.
struct CaptureSetupCard: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Capture real traffic", systemImage: "point.3.filled.connected.trianglepath.dotted")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                stepLine("1", "Turn on the Proxy switch above.")
                stepLine("2", "iOS Settings ▸ Wi-Fi ▸ (i) ▸ Configure Proxy ▸ Manual.")
                HStack(spacing: 6) {
                    Text("3").font(.caption.weight(.bold).monospaced())
                        .frame(width: 16)
                    Text("Server ")
                        .font(.subheadline).foregroundStyle(.inkMuted)
                    + Text(store.listenHost).font(.subheadline.monospaced())
                    + Text("  Port ").font(.subheadline).foregroundStyle(.inkMuted)
                    + Text(verbatim: String(store.listenPort)).font(.subheadline.monospaced())
                    Spacer()
                    Button {
                        UIPasteboard.general.string = store.listenHost
                    } label: {
                        Image(systemName: "doc.on.doc").font(.caption)
                    }
                    .buttonStyle(.pill)
                    .accessibilityLabel("Copy server address")
                }
                stepLine("4", "Install & trust the CA in Settings ▸ Certificates.")
            }

            Button {
                if let url = URL(string: "App-Prefs:") { UIApplication.shared.open(url) }
            } label: {
                Label("Open Settings", systemImage: "gearshape")
            }
            .buttonStyle(.pill)

            Hairline()

            HStack(spacing: 10) {
                Button {
                    store.runSelfTest()
                } label: {
                    Label(selfTestLabel, systemImage: selfTestIcon)
                }
                .buttonStyle(.pill)
                .disabled(store.selfTestState == .running)

                if case .passed(let status) = store.selfTestState {
                    Text("HTTP \(status)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.success)
                } else if case .failed = store.selfTestState {
                    Text("failed").font(.caption).foregroundStyle(.danger)
                }
                Spacer()
            }
            Text("The self-test sends one real HTTPS request through the proxy — no Wi-Fi setup needed — so a genuine decrypted flow appears above.")
                .font(.caption2).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private var selfTestLabel: String {
        switch store.selfTestState {
        case .running: return "Testing…"
        default: return "Run self-test"
        }
    }
    private var selfTestIcon: String {
        switch store.selfTestState {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        default: return "bolt.fill"
        }
    }

    private func stepLine(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(n).font(.caption.weight(.bold).monospaced()).frame(width: 16)
            Text(text).font(.subheadline).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
