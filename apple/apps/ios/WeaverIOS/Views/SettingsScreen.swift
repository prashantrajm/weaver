#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Settings is the app's "everything else" hub: a live readiness banner up
/// top, then Capture (VPN switch + setup guide), Tools (certificates, bypass
/// list, export), the secondary Wi-Fi proxy, capture options, and honest About
/// info. No upsell, one license — so there's deliberately no paywall or
/// "upgrade" surface here.
struct SettingsScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var tunnel: TunnelController
    @AppStorage(AppearanceMode.storageKey) private var appearance: AppearanceMode = .system

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ReadinessBanner(trust: store.trustStatus, vpnConnected: tunnel.status == .connected)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                Section {
                    Toggle(isOn: vpnOn) {
                        SettingsRow(icon: "network.badge.shield.half.filled", tint: .green,
                                    title: "Capture", subtitle: tunnel.statusText)
                    }
                    .disabled(tunnel.isTransitioning || store.authority == nil)
                    NavigationLink {
                        SetupGuideScreen()
                    } label: {
                        SettingsRow(icon: "book.pages.fill", tint: .blue, title: "Setup Guide")
                    }
                    if let error = tunnel.lastError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text("Capture")
                } footer: {
                    Text("Captures this device's traffic through an on-device VPN. Nothing leaves the device; the VPN only routes traffic through Weaver so it can be inspected.")
                }

                Section("Tools") {
                    NavigationLink {
                        CertificateScreen()
                    } label: {
                        SettingsRow(icon: "checkmark.seal.fill", tint: .orange, title: "Certificates")
                            .badge(trustBadge)
                    }
                    NavigationLink {
                        BypassListScreen()
                    } label: {
                        SettingsRow(icon: "arrow.triangle.branch", tint: .purple, title: "Bypass List")
                            .badge(store.bypassList.count)
                    }
                    NavigationLink {
                        WiFiProxyScreen()
                    } label: {
                        SettingsRow(icon: "wifi", tint: .teal, title: "Wi-Fi Proxy",
                                    subtitle: store.isRunning ? "On" : "Off")
                    }
                    if !store.flows.isEmpty {
                        ShareLink(item: SessionExport(format: .har, flows: store.flows, marks: store.marks.marks),
                                  preview: SharePreview("Weaver Session (HAR)")) {
                            SettingsRow(icon: "square.and.arrow.up.fill", tint: .indigo,
                                        title: "Export Session as HAR")
                        }
                    } else {
                        SettingsRow(icon: "square.and.arrow.up.fill", tint: .indigo,
                                    title: "Export Session as HAR",
                                    subtitle: "Capture some traffic first")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Appearance") {
                    Picker(selection: $appearance) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.icon).tag(mode)
                        }
                    } label: {
                        SettingsRow(icon: "circle.lefthalf.filled", tint: .indigo, title: "Theme")
                    }
                    .pickerStyle(.navigationLink)
                }

                Section {
                    Toggle(isOn: $store.isRecording) {
                        SettingsRow(icon: "record.circle.fill", tint: .red, title: "Recording")
                    }
                    Toggle(isOn: $store.blockHTTP3) {
                        SettingsRow(icon: "bolt.slash.fill", tint: .teal, title: "Block HTTP/3")
                    }
                } header: {
                    Text("Capture Options")
                } footer: {
                    Text("Blocking HTTP/3 strips h3 Alt-Svc so apps stay on capturable TCP. QUIC itself can't be decrypted.")
                }

                Section {
                    if let version = appVersion {
                        LabeledContent("Version", value: version)
                    }
                    LabeledContent("Capture backend", value: "On-device VPN")
                } header: {
                    Text("About")
                } footer: {
                    Text("On-device HTTPS inspection — no desktop, no jailbreak. Capture runs in a VPN extension, so it keeps working while Weaver is in the background. IPv4 traffic is captured; apps that pin certificates and QUIC stay encrypted.")
                }
            }
            .navigationTitle("Settings")
            .onAppear { store.refreshTrustStatus() }
        }
    }

    /// The capture switch drives the tunnel; its state follows the live VPN
    /// status rather than the tap, so it can't show "on" for a failed start.
    private var vpnOn: Binding<Bool> {
        Binding(
            get: { tunnel.isActive },
            set: { newValue in
                guard newValue != tunnel.isActive else { return }
                Task { await tunnel.toggle() }
            }
        )
    }

    private var trustBadge: Text? {
        switch store.trustStatus {
        case .trusted: return nil
        case .installedNotTrusted: return Text("Action needed").foregroundStyle(.orange)
        case .unknown: return Text("Not installed").foregroundStyle(.secondary)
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
                .font(.system(size: 30))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(tint.opacity(0.14)), in: .rect(cornerRadius: 22))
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
        if ready { return .green }
        return trust == .installedNotTrusted ? .orange : .secondary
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

/// Settings-style row: tinted rounded-square icon tile + title (+ optional
/// secondary line), matching the system Settings visual language.
private struct SettingsRow: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// The secondary capture path, pushed from Settings ▸ Tools: an in-app proxy
/// the device's Wi-Fi proxy can point at, plus the self-test that sends one
/// real request through it. Captures only while Weaver is in the foreground.
private struct WiFiProxyScreen: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: proxyRunning) {
                    SettingsRow(icon: "wifi", tint: .teal, title: "Proxy",
                                subtitle: store.statusMessage)
                }
                LabeledContent {
                    Button {
                        UIPasteboard.general.string = store.proxyAddress
                    } label: {
                        HStack(spacing: 6) {
                            Text(store.proxyAddress).font(.callout.monospaced())
                            Image(systemName: "doc.on.doc").font(.caption2)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                } label: {
                    SettingsRow(icon: "number", tint: .gray, title: "Address")
                }
            } footer: {
                Text("An alternative to the VPN for apps that honor the system proxy. It only captures while Weaver is open in the foreground.")
            }

            Section {
                CaptureSetupCard()
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        .navigationTitle("Wi-Fi Proxy")
        .navigationBarTitleDisplayMode(.inline)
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

/// Bypass-list editor, pushed from Settings ▸ Tools. Same rule shape as the
/// macOS `BypassEditor`.
private struct BypassListScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @State private var newBypass = ""

    var body: some View {
        Form {
            Section {
                ForEach(store.bypassList, id: \.self) { pattern in
                    Text(pattern).font(.callout.monospaced())
                        .swipeActions {
                            Button("Remove", role: .destructive) { store.removeBypass(pattern) }
                        }
                }
                HStack {
                    TextField("host or *.example.com", text: $newBypass)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                    Button("Add") {
                        store.addBypass(newBypass)
                        newBypass = ""
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .disabled(newBypass.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Tunnel without decryption")
            } footer: {
                Text("Pinned or noisy hosts you want passed through untouched — their own TLS stays intact and no plaintext is captured.")
            }
        }
        .navigationTitle("Bypass List")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
