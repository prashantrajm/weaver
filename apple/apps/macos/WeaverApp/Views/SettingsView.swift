import SwiftUI
import WeaverCore
import InspectorKit

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, certificate, devices, hostRules, mapLocal, breakpoints, assistants, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .certificate: "Certificate"
        case .devices: "Devices"
        case .hostRules: "Host Rules"
        case .mapLocal: "Map Local"
        case .breakpoints: "Breakpoints"
        case .assistants: "AI Assistants"
        case .about: "About"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .certificate: "checkmark.seal"
        case .devices: "iphone"
        case .hostRules: "arrow.triangle.branch"
        case .mapLocal: "arrow.down.doc"
        case .breakpoints: "pause.circle"
        case .assistants: "sparkles"
        case .about: "info.circle"
        }
    }
}

/// Everything that isn't traffic, shown in the main panel in place of it.
struct SettingsView: View {
    @EnvironmentObject var controller: CaptureController
    let section: SettingsSection

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                Hairline()
                VStack(spacing: 1) {
                    ForEach(SettingsSection.allCases) { item in
                        SettingsNavRow(section: item, isSelected: item == section) {
                            controller.settingsSection = item
                        }
                    }
                }
                .padding(8)
                Spacer()
            }
            .frame(width: 190)
            Rectangle().fill(.hairline).frame(width: 1).accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack {
                    Text(section.title)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                    Spacer()
                    Button("Close Settings", systemImage: "xmark") { controller.settingsSection = nil }
                        .buttonStyle(.icon)
                        .keyboardShortcut(.cancelAction)
                        .help("Back to traffic (Esc)")
                }
                .padding(.leading, 20).padding(.trailing, 10)
                .frame(height: 46)
                Hairline()
                ScrollView {
                    content
                        .frame(maxWidth: 640, alignment: .leading)
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .general: GeneralSettings()
        case .certificate: CertificateSettings()
        case .devices: DeviceSettings()
        case .hostRules:
            HostRulesEditorView(tab: controller.isAllowListActive ? .allow : .bypass, isEmbedded: true)
        case .mapLocal: MapLocalListView()
        case .breakpoints: BreakpointListView()
        case .assistants: AssistantSettings()
        case .about: AboutSettings()
        }
    }
}

private struct SettingsNavRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.ink : .inkMuted)
                    .frame(width: 18)
                Text(section.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected || isHovered ? Color.ink : .inkMuted)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isSelected ? Color.raisedStrong.opacity(0.8) : isHovered ? .raised : .clear,
                        in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Sections

private struct GeneralSettings: View {
    @EnvironmentObject var controller: CaptureController

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup("Capture") {
                SettingsToggle("Capture This Mac", icon: "desktopcomputer",
                               detail: "Routes this Mac's HTTP and HTTPS through Weaver while capture runs. The previous network settings come back on Stop or Quit.",
                               isOn: $controller.captureThisMac)
                RowDivider()
                SettingsToggle("Skip Apple services", icon: "apple.logo",
                               detail: "Spotlight, iTunes, iCloud and similar services mostly can't be decrypted, so they go around Weaver.",
                               isOn: $controller.skipAppleServices)
                RowDivider()
                SettingsToggle("Block HTTP/3", icon: "bolt.slash",
                               detail: "Keeps apps on TCP, because QUIC can't be decrypted.",
                               isOn: $controller.blockHTTP3)
            }
            SettingsGroup("Proxy") {
                SettingsRow("Port", icon: "number") {
                    Text(verbatim: "\(controller.listenPort)").font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.inkMuted)
                }
                RowDivider()
                SettingsRow("Status", icon: "dot.radiowaves.left.and.right") {
                    Text(controller.isRunning ? "Capturing" : "Off")
                        .font(.system(size: 12)).foregroundStyle(controller.isRunning ? .success : .inkMuted)
                }
            }
        }
    }
}

private struct CertificateSettings: View {
    @EnvironmentObject var controller: CaptureController
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 14) {
                Image(systemName: isTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(isTrusted ? Color.success : .warning)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isTrusted ? "Trusted on this Mac" : "Not trusted on this Mac")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
                    Text(isTrusted
                         ? "Verified: this Mac accepts the certificates Weaver issues, so HTTPS from Mac apps can be decrypted."
                         : "HTTPS from this Mac's apps can't be decrypted until macOS trusts Weaver's certificate.")
                        .font(.system(size: 12)).foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background((isTrusted ? Color.success : .warning).opacity(0.08), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder((isTrusted ? Color.success : .warning).opacity(0.2)) }

            HStack(spacing: 8) {
                if isTrusted {
                    Button(role: .destructive) { confirmingRemoval = true } label: {
                        if controller.isRemovingCA {
                            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Removing…") }
                        } else {
                            Text("Remove Certificate…")
                        }
                    }
                    .buttonStyle(.pill)
                    .disabled(controller.isRemovingCA)
                } else {
                    Button(action: controller.installAndTrustCA) {
                        if controller.isTrustingCA {
                            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Waiting for macOS…") }
                        } else {
                            Text("Trust Certificate…")
                        }
                    }
                    .buttonStyle(.pill(.brand))
                }
                Button("Show in Finder", action: controller.revealCACertificate).buttonStyle(.pill)
                Button("Check Again", action: controller.refreshTrustState).buttonStyle(.pill)
            }
            if controller.trustAttemptFailed, !isTrusted {
                Text("macOS didn't trust the certificate. Try again and confirm the prompt.")
                    .font(.system(size: 12)).foregroundStyle(.warning)
            }

            Text("Weaver makes its own certificate authority on this Mac. Its private key stays in your login keychain and never leaves this Mac. Removing it takes this Mac off the proxy first.")
                .font(.system(size: 12)).foregroundStyle(.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog("Remove Weaver's certificate?", isPresented: $confirmingRemoval) {
            Button("Remove Certificate", role: .destructive, action: controller.removeCA)
        } message: {
            Text("This Mac stops trusting it and HTTPS from this Mac's apps can't be captured until you trust it again. macOS asks you to confirm.")
        }
        .onAppear(perform: controller.refreshTrustState)
    }

    private var isTrusted: Bool { controller.trustState == .trusted }
}

private struct DeviceSettings: View {
    @EnvironmentObject var controller: CaptureController

    private var address: String { "\(controller.deviceProxyHost):\(controller.listenPort)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup("Proxy Address") {
                SettingsRow("Address", icon: "wifi") {
                    HStack(spacing: 6) {
                        Text(verbatim: address).font(.system(size: 12, design: .monospaced)).foregroundStyle(.ink)
                        CopyButton(text: { address }, help: "Copy the proxy address")
                    }
                }
                if !controller.isRunning {
                    RowDivider()
                    Text("Start capture so devices can connect.")
                        .font(.system(size: 12)).foregroundStyle(.warning)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }

            SettingsGroup("Set Up a Phone or Tablet") {
                step(1, "Join the same Wi-Fi network as this Mac.")
                RowDivider()
                step(2, "In the network's settings, set the HTTP proxy to Manual, with server \(controller.deviceProxyHost) and port \(controller.listenPort).")
                RowDivider()
                step(3, "Send Weaver's certificate to the device, for example with AirDrop, and install it.")
                RowDivider()
                step(4, "On iPhone and iPad, turn on full trust for it in Settings › General › About › Certificate Trust Settings.")
                RowDivider()
                HStack(spacing: 8) {
                    if let url = controller.caCertificateURL {
                        ShareLink(item: url) { Text("Share Certificate…") }.buttonStyle(.pill(.brand))
                    }
                    Button("Show in Finder", action: controller.revealCACertificate).buttonStyle(.pill)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }

            Text("Android apps only trust certificates you install if they opt in, so HTTPS from most Android apps stays encrypted. Turn off Capture This Mac in General to capture only a device.")
                .font(.system(size: 12)).foregroundStyle(.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.inkMuted)
                .frame(width: 18, height: 18)
                .background(.raisedStrong, in: .circle)
            Text(text).font(.system(size: 12.5)).foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

private struct AboutSettings: View {
    private static let repository = URL(string: "https://github.com/prashantrajm/weaver")!

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Weaver").font(.system(size: 17, weight: .semibold)).foregroundStyle(.ink)
                    Text(version).font(.system(size: 12)).foregroundStyle(.inkMuted)
                }
            }
            SettingsGroup {
                link("Source Code", icon: "chevron.left.forwardslash.chevron.right", url: Self.repository)
                RowDivider()
                link("Releases", icon: "shippingbox", url: Self.repository.appending(path: "releases"))
                RowDivider()
                link("Report an Issue", icon: "exclamationmark.bubble", url: Self.repository.appending(path: "issues"))
            }
            Text("An HTTP and HTTPS debugging proxy that runs on your Mac. Open source under the Apache License 2.0.")
                .font(.system(size: 12)).foregroundStyle(.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(short) (\($0))" } ?? "Version \(short)"
    }

    private func link(_ title: String, icon: String, url: URL) -> some View {
        Link(destination: url) {
            SettingsRow(title, icon: icon) {
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.inkFaint)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.inkMuted)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .background(.raised.opacity(0.5), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.hairline) }
        }
    }
}

struct RowDivider: View {
    var body: some View { Hairline().padding(.leading, 42) }
}

struct SettingsRow<Accessory: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let accessory: () -> Accessory

    init(_ title: String, icon: String, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.title = title
        self.icon = icon
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(.inkMuted).frame(width: 18)
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.ink)
            Spacer()
            accessory()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
    }
}

struct SettingsToggle: View {
    let title: String
    let icon: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, icon: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(.inkMuted).frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.ink)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(.brandFill)
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}
