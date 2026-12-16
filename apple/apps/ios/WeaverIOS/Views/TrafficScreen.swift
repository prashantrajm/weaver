#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// The main capture screen. iPhone default per the plan: a domain-grouped list
/// (scannable folder rows with per-domain counts), a
/// content-type filter chip bar, an inline search field, and a
/// start/stop control in the toolbar that turns the capture VPN on and off.
/// Tapping a domain pushes its request list; tapping a request pushes the
/// detail screen.
struct TrafficScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var inspector: InspectorViewModel
    @EnvironmentObject var captures: TunnelCaptureReader
    @EnvironmentObject var tunnel: TunnelController
    @EnvironmentObject var marks: FlowMarks
    @State private var isOpeningSession = false
    @State private var isComposing = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            content
            .navigationTitle("Traffic")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $inspector.searchText, prompt: "Search requests")
            .searchScopes($inspector.searchScope, activation: .onSearchPresentation) {
                ForEach(FlowSearchScope.allCases) { Text($0.rawValue).tag($0) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .task(id: inspector.search.key(for: store.flows)) {
                await inspector.search.update(store.flows)
            }
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if let session = store.session {
                        SessionBanner(session: session, close: store.closeSession)
                    }
                    FilterChipBar(selection: $inspector.typeFilter, filter: $inspector.filter, flows: store.flows)
                }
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
            .sheet(isPresented: $isComposing) {
                RequestEditorScreen(composing: { path.append($0.id) })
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

    private var tunnelRecords: [TunnelCaptureRecord] {
        // These have no method, status or body to filter on.
        guard store.session == nil, !inspector.filter.isActive else { return [] }
        // 443/TCP is shown decrypted in the request list, so keep only the rest
        // here (DNS, QUIC, plain HTTP, other TCP) to avoid duplicating rows.
        let base = captures.records.filter { !($0.proto == "TCP" && $0.port == 443) }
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
                VStack(spacing: 16) {
                    EmptyCaptureState(isRunning: tunnel.isActive || store.isRunning)
                        .frame(maxWidth: .infinity)
                    VPNCard()
                        .padding(.horizontal, 16)
                    if store.trustStatus != .trusted {
                        CertificateNeededCard()
                            .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 40)
                .padding(.bottom, 24)
            }
        } else {
            List {
                let markedCount = filtered.count { marks.isMarked($0.id) }
                if markedCount > 0 {
                    NavigationLink(value: SidebarSelection.marked) {
                        Label {
                            Text("Marked").font(.body.weight(.medium))
                        } icon: {
                            Image(systemName: "pin.fill").foregroundStyle(.orange)
                        }
                        .badge(markedCount)
                    }
                }
                if !inspector.domainGroups(filtered).isEmpty {
                    Section {
                        ForEach(inspector.domainGroups(filtered)) { group in
                            NavigationLink(value: SidebarSelection.domain(group.name)) {
                                DomainRow(group: group)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    } header: {
                        Label("Requests (decrypted)", systemImage: "lock.open.fill")
                    }
                }
                if !tunnelRecords.isEmpty {
                    Section {
                        ForEach(tunnelRecords) { record in
                            NavigationLink(value: TunnelRecordID(value: record.id)) {
                                TunnelConnectionRow(record: record)
                            }
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    } header: {
                        Label("Other connections", systemImage: "dot.radiowaves.left.and.right")
                    } footer: {
                        Text("Non-HTTPS traffic (DNS, QUIC, plain HTTP). A green dot means live, grey means closed. QUIC can't be decrypted — it's part of the honest ceiling.")
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if filtered.isEmpty, tunnelRecords.isEmpty {
                    if inspector.search.isSearching {
                        ProgressView("Searching…")
                    } else {
                        NoMatchesView(clear: inspector.clearFilters)
                    }
                }
            }
        }
    }

    /// Something other than a lack of traffic can be why the list is empty.
    private var isNarrowed: Bool {
        (!store.flows.isEmpty || !captures.records.isEmpty)
            && (inspector.hasFilters || !inspector.search.trimmedQuery.isEmpty)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Clear", systemImage: "trash", role: .destructive) {
                store.clear()
                captures.clear()
            }
            .disabled(store.session != nil || (store.flows.isEmpty && captures.records.isEmpty))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("New Request…", systemImage: "square.and.pencil") { isComposing = true }
                Toggle("Recording", isOn: $store.isRecording)
                Toggle("Block HTTP/3 (keep capturable)", isOn: $store.blockHTTP3)
                Section {
                    Button("Open Session or HAR…", systemImage: "folder") { isOpeningSession = true }
                    if !store.flows.isEmpty { SessionShareItems() }
                } footer: {
                    Text("Session files include passwords and tokens found in requests.")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(tunnel.isActive ? "Stop" : "Start",
                   systemImage: tunnel.isActive ? "stop.fill" : "play.fill") {
                Task { await tunnel.toggle() }
            }
            .tint(tunnel.isActive ? .red : .green)
            .disabled(tunnel.isTransitioning || store.authority == nil)
        }
    }
}

/// One captured tunnel connection: live/closed dot, host, protocol/note, bytes.
private struct TunnelConnectionRow: View {
    let record: TunnelCaptureRecord

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: TunnelConnectionStyle.icon(record))
                    .font(.system(size: 18))
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                Circle()
                    .fill(record.closed ? Color.secondary : Color.green)
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(record.host)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: 8) {
                    Text(record.note).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("↑\(FlowPresentation.byteString(record.bytesUp)) ↓\(FlowPresentation.byteString(record.bytesDown))")
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(":\(record.port)").font(.caption2.monospaced()).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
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

/// One folder-style row: a domain, its trust/lock state, and its request count.
private struct DomainRow: View {
    let group: FlowGroup

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 20))
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("^[\(group.count) request](inflect: true)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

private struct EmptyCaptureState: View {
    let isRunning: Bool
    var body: some View {
        ContentUnavailableView {
            Label(isRunning ? "Waiting for traffic" : "Not capturing",
                  systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            Text(isRunning
                 ? "Requests from this device will appear here as apps make them."
                 : "Tap the play button in the top right to begin capturing this device's HTTPS traffic.")
        }
    }
}

/// Shown on the empty Traffic tab until the CA is trusted: without it the VPN
/// still captures connections, but HTTPS stays encrypted.
private struct CertificateNeededCard: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        NavigationLink {
            CertificateScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: store.trustStatus == .installedNotTrusted
                      ? "exclamationmark.triangle.fill" : "checkmark.seal")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.trustStatus == .installedNotTrusted
                         ? "Turn on Full Trust for the certificate"
                         : "Install the certificate")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Needed to decrypt HTTPS. Until then, connections show up but stay encrypted.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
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
                        .font(.subheadline).foregroundStyle(.secondary)
                    + Text(store.listenHost).font(.subheadline.monospaced())
                    + Text("  Port ").font(.subheadline).foregroundStyle(.secondary)
                    + Text(verbatim: String(store.listenPort)).font(.subheadline.monospaced())
                    Spacer()
                    Button {
                        UIPasteboard.general.string = store.listenHost
                    } label: {
                        Image(systemName: "doc.on.doc").font(.caption)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .help("Copy server address")
                }
                stepLine("4", "Install & trust the CA in Settings ▸ Certificates.")
            }

            Button {
                if let url = URL(string: "App-Prefs:") { UIApplication.shared.open(url) }
            } label: {
                Label("Open Settings", systemImage: "gearshape")
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .font(.subheadline)

            Divider()

            HStack(spacing: 10) {
                Button {
                    store.runSelfTest()
                } label: {
                    Label(selfTestLabel, systemImage: selfTestIcon)
                }
                .buttonStyle(.glassProminent)
                .disabled(store.selfTestState == .running)

                if case .passed(let status) = store.selfTestState {
                    Text("HTTP \(status)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.green)
                } else if case .failed = store.selfTestState {
                    Text("failed").font(.caption).foregroundStyle(.red)
                }
                Spacer()
            }
            Text("The self-test sends one real HTTPS request through the proxy — no Wi-Fi setup needed — so a genuine decrypted flow appears above.")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 16)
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
            Text(text).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
