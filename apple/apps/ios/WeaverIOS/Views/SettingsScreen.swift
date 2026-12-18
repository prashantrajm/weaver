#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Everything that isn't traffic: a live readiness banner, capture, tools,
/// appearance and honest About info. No upsell, one license, so there's
/// deliberately no paywall or "upgrade" surface here.
struct SettingsScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var tunnel: TunnelController
    @EnvironmentObject var navigator: Navigator
    @AppStorage(TunnelCaptureReader.showsOtherKey) private var showsOtherConnections = false
    @AppStorage(AppearanceMode.storageKey) private var appearance: AppearanceMode = .dark

    var body: some View {
        NavigationStack(path: $navigator.settings) {
            ScrollView {
                VStack(spacing: 26) {
                    ReadinessBanner(trust: store.trustStatus, vpnConnected: tunnel.status == .connected)

                    Panel("Capture", footer: "Captures this device's traffic through an on-device VPN. Nothing leaves the device; the VPN only routes traffic through Weaver so it can be inspected. Blocking HTTP/3 keeps apps on TCP, because QUIC can't be decrypted. Apple's own services, like Spotlight, iTunes and iCloud, mostly can't be decrypted either, so they skip Weaver. Other connections are DNS, QUIC and the like: they have no readable request, but can show why an app's traffic is missing.") {
                        Toggle(isOn: vpnOn) {
                            PanelRow("Capture", icon: "network.badge.shield.half.filled", subtitle: tunnel.statusText)
                        }
                        .disabled(tunnel.isTransitioning || store.authority == nil)
                        .panelPadding()
                        Toggle(isOn: $store.isRecording) { PanelRow("Recording", icon: "record.circle") }
                            .panelPadding()
                        Toggle(isOn: $store.blockHTTP3) { PanelRow("Block HTTP/3", icon: "bolt.slash") }
                            .panelPadding()
                        Toggle(isOn: $store.skipAppleServices) { PanelRow("Skip Apple Services", icon: "apple.logo") }
                            .panelPadding()
                        Toggle(isOn: $showsOtherConnections) { PanelRow("Show Other Connections", icon: "network") }
                            .panelPadding()
                        if let error = tunnel.lastError {
                            Text(error).font(.caption).foregroundStyle(.danger).panelPadding()
                        }
                    }

                    Panel("Tools") {
                        link(.setupGuide, "Setup Guide", icon: "book")
                        link(.certificates, "Certificates", icon: "checkmark.seal", value: trustValue,
                             valueColor: store.trustStatus == .installedNotTrusted ? .warning : .inkMuted)
                        link(.hostList(.bypass), "Bypass List", icon: "arrow.triangle.branch",
                             value: store.bypassList.isEmpty ? nil : "\(store.bypassList.count)")
                        link(.hostList(.block), "Block List", icon: "nosign",
                             value: store.blockList.isEmpty ? nil : "\(store.blockList.count)")
                        link(.hostList(.allow), "Allow List", icon: "checkmark.circle",
                             value: store.allowList.isEmpty ? nil : "Only \(store.allowList.count)",
                             valueColor: store.allowList.isEmpty ? .inkMuted : .warning)
                        link(.mapLocal, "Map Local", icon: "arrow.down.doc",
                             value: store.mapLocal.enabledCount == 0 ? nil : "\(store.mapLocal.enabledCount) on",
                             valueColor: store.mapLocal.enabledCount == 0 ? .inkMuted : .violet)
                        link(.breakpoints, "Breakpoints", icon: "pause.circle",
                             value: store.breakpoints.enabledCount == 0 ? nil : "\(store.breakpoints.enabledCount) on",
                             valueColor: store.breakpoints.enabledCount == 0 ? .inkMuted : .caution)
                        link(.wifiProxy, "Wi-Fi Proxy", icon: "wifi", value: store.isRunning ? "On" : "Off")
                        if store.flows.isEmpty {
                            PanelRow("Export Session as HAR", icon: "square.and.arrow.up", subtitle: "Capture some traffic first")
                                .opacity(0.45)
                                .panelPadding()
                        } else {
                            ShareLink(item: SessionExport(format: .har, flows: store.flows, marks: store.marks.marks),
                                      preview: SharePreview("Weaver Session (HAR)")) {
                                PanelRow("Export Session as HAR", icon: "square.and.arrow.up").panelPadding()
                            }
                            .buttonStyle(.row)
                        }
                    }

                    Panel("Appearance") {
                        Menu {
                            Picker("Theme", selection: $appearance) {
                                ForEach(AppearanceMode.allCases) { mode in
                                    Label(mode.label, systemImage: mode.icon).tag(mode)
                                }
                            }
                        } label: {
                            PanelRow("Theme", icon: "circle.lefthalf.filled") {
                                HStack(spacing: 6) {
                                    Text(appearance.label).font(.subheadline)
                                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(.inkMuted)
                            }
                            .panelPadding()
                        }
                        .buttonStyle(.row)
                    }

                    Panel("About", footer: "On-device HTTPS inspection: no desktop, no jailbreak. Capture runs in a VPN extension, so it keeps working while Weaver is in the background. IPv4 traffic is captured; apps that pin certificates and QUIC stay encrypted.") {
                        if let version = appVersion { value("Version", version) }
                        value("Capture backend", "On-device VPN")
                    }
                }
                .toggleStyle(SwitchStyle())
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }
            .dockInset()
            .screen("Settings", isRoot: true)
            .routeDestinations()
            .onAppear { store.refreshTrustStatus() }
        }
    }

    private func link(_ route: Route, _ title: String, icon: String, value: String? = nil,
                      valueColor: Color = .inkMuted) -> some View {
        NavigationLink(value: route) {
            PanelRow(title, icon: icon) {
                HStack(spacing: 8) {
                    if let value { Text(value).font(.subheadline).foregroundStyle(valueColor) }
                    Chevron()
                }
            }
            .panelPadding()
        }
        .buttonStyle(.row)
    }

    private func value(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.ink)
            Spacer()
            Text(value).font(.subheadline).foregroundStyle(.inkMuted)
        }
        .panelPadding()
        .accessibilityElement(children: .combine)
    }

    /// The capture switch drives the tunnel; its state follows the live VPN
    /// status rather than the tap, so it can't show "on" for a failed start.
    private var vpnOn: Binding<Bool> {
        Binding(
            get: { tunnel.isActive },
            set: { newValue in
                guard newValue != tunnel.isActive else { return }
                Task { await store.toggleCapture(tunnel) }
            }
        )
    }

    private var trustValue: String {
        switch store.trustStatus {
        case .trusted: return "Trusted"
        case .installedNotTrusted: return "Action needed"
        case .unknown: return "Not installed"
        }
    }

    private var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}

/// Live readiness state, verified not assumed: CA trust comes from
/// `TrustEvaluator` (SecTrust) and the VPN state from `TunnelController`.
/// Green only when both halves are actually in place.
private struct ReadinessBanner: View {
    let trust: TrustEvaluator.Status
    let vpnConnected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.ink)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .card(tint == .inkMuted ? .surface : tint.opacity(0.1))
    }

    private var ready: Bool { trust == .trusted && vpnConnected }

    private var icon: String {
        if ready { return "checkmark.seal.fill" }
        switch trust {
        case .trusted: return "pause.circle.fill"
        case .installedNotTrusted: return "exclamationmark.triangle.fill"
        case .unknown: return "seal"
        }
    }
    private var tint: Color {
        if ready { return .success }
        return trust == .installedNotTrusted ? .warning : .inkMuted
    }
    private var title: String {
        if ready { return "Ready to intercept" }
        switch trust {
        case .trusted: return "Capture is off"
        case .installedNotTrusted: return "Almost there"
        case .unknown: return "Not set up"
        }
    }
    private var subtitle: String {
        if ready {
            return "CA trusted and the VPN is running — HTTPS from apps on this device is decrypted."
        }
        switch trust {
        case .trusted:
            return "The CA is trusted. Turn on Capture to start."
        case .installedNotTrusted:
            return "The profile is installed but Full Trust is off. Finish setup in Certificates."
        case .unknown:
            return "Install and trust the CA in Certificates, then turn on Capture."
        }
    }
}

/// The secondary capture path: an in-app proxy
/// the device's Wi-Fi proxy can point at, plus the self-test that sends one
/// real request through it. Captures only while Weaver is in the foreground.
struct WiFiProxyScreen: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Panel(footer: "An alternative to the VPN for apps that honor the system proxy. It only captures while Weaver is open in the foreground.") {
                    Toggle(isOn: proxyRunning) {
                        PanelRow("Proxy", icon: "wifi", subtitle: store.statusMessage)
                    }
                    .toggleStyle(SwitchStyle())
                    .panelPadding()
                    Button {
                        UIPasteboard.general.string = store.proxyAddress
                    } label: {
                        PanelRow("Address", icon: "number") {
                            HStack(spacing: 8) {
                                Text(store.proxyAddress).font(.footnote.monospaced())
                                Image(systemName: "doc.on.doc").font(.caption)
                            }
                            .foregroundStyle(.inkMuted)
                        }
                        .panelPadding()
                    }
                    .buttonStyle(.row)
                    .accessibilityHint("Copies the address")
                }
                CaptureSetupCard()
            }
            .padding(16)
        }
        .screen("Wi-Fi Proxy")
    }

    /// `isRunning` is private(set); the switch drives it through `toggleRun()`.
    private var proxyRunning: Binding<Bool> {
        Binding(
            get: { store.isRunning },
            set: { newValue in
                if newValue != store.isRunning { store.toggleRun() }
            }
        )
    }
}

/// Editor for one host list: bypass, block or allow.
struct HostListScreen: View {
    let list: IOSCaptureStore.RuleList
    @EnvironmentObject var store: IOSCaptureStore
    @State private var newPattern = ""

    private var canAdd: Bool { !newPattern.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let patterns = store.entries(in: list)
        ScrollView {
            VStack(spacing: 22) {
                HStack(spacing: 8) {
                    TextField("", text: $newPattern, prompt: Text("host or *.example.com").foregroundStyle(.inkFaint))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                        .onSubmit(add)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 46)
                        .background(.raised, in: .capsule)
                        .accessibilityLabel("Host to add")
                    RoundButton("Add", systemImage: "plus", isOn: canAdd, action: add)
                        .disabled(!canAdd)
                }
                if !patterns.isEmpty {
                    Panel(panelTitle) {
                        ForEach(patterns, id: \.self) { pattern in
                            HStack {
                                Text(pattern).font(.footnote.monospaced()).foregroundStyle(.ink)
                                Spacer()
                                Button("Remove \(pattern)", systemImage: "xmark") {
                                    withAnimation(.snappy) { store.remove(pattern, from: list) }
                                }
                                .labelStyle(.iconOnly)
                                .font(.footnote.weight(.medium)).foregroundStyle(.inkFaint)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                                .buttonStyle(.press)
                            }
                            .padding(.leading, 16).padding(.trailing, 4)
                            .frame(minHeight: 50)
                        }
                    }
                }
                Text(explanation)
                    .font(.footnote).foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .screen(title)
    }

    private var title: String {
        switch list {
        case .bypass: "Bypass List"
        case .block: "Block List"
        case .allow: "Allow List"
        }
    }

    private var panelTitle: String {
        switch list {
        case .bypass: "Tunnelled without decryption"
        case .block: "Refused"
        case .allow: "Captured"
        }
    }

    private var explanation: String {
        switch list {
        case .bypass:
            "Pinned or noisy hosts you want passed through untouched. Their own TLS stays intact and no plaintext is captured."
        case .block:
            "Requests to these hosts are refused, so they never leave the device. Ones that use the system proxy show in Traffic, marked Blocked."
        case .allow:
            "When this list isn't empty, only these hosts are captured. Everything else passes through untouched and isn't listed. iOS doesn't say which app opened a connection, so apps can't be listed here."
        }
    }

    private func add() {
        guard canAdd else { return }
        withAnimation(.snappy) { store.add(newPattern, to: list) }
        newPattern = ""
    }
}
#endif
