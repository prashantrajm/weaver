import SwiftUI
import WeaverCore
import InspectorKit

/// Left sidebar: traffic grouped by client app and by domain, with capture
/// controls at the bottom. Counts update live. Grouping and selection state
/// live in `InspectorViewModel`; this view renders them.
struct SidebarView: View {
    @EnvironmentObject var controller: CaptureController
    @EnvironmentObject var marks: FlowMarks
    @EnvironmentObject var saved: SavedRequests
    @ObservedObject var model: InspectorViewModel
    @AppStorage("sidebar.appsCollapsed") private var appsCollapsed = false
    @AppStorage("sidebar.domainsCollapsed") private var domainsCollapsed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Spacer()
                Button("Settings", systemImage: "gearshape") {
                    controller.settingsSection = controller.settingsSection == nil ? .general : nil
                }
                .buttonStyle(.icon(isOn: controller.settingsSection != nil))
                .help("Settings (⌘,)")
                Button("New Request", systemImage: "square.and.pencil", action: controller.compose)
                    .buttonStyle(.icon)
                    .help("Write a request and send it (⌘N)")
            }
            .frame(height: 28)
            .padding(.horizontal, 8)
            .padding(.bottom, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    row("All Traffic", icon: "arrow.left.arrow.right", count: controller.flows.count, selection: .allTraffic)
                    row("Marked", icon: "pin", count: controller.flows.count { marks.isMarked($0.id) }, selection: .marked)
                    row("Saved", icon: "bookmark", count: saved.requests.count, selection: .saved)

                    let apps = model.appGroups(controller.flows)
                    if !apps.isEmpty {
                        heading("Apps", isCollapsed: $appsCollapsed)
                        if !appsCollapsed { ForEach(apps, content: appRow) }
                    }
                    let domains = model.domainGroups(controller.flows)
                    if !domains.isEmpty {
                        heading("Domains", isCollapsed: $domainsCollapsed)
                        if !domainsCollapsed { ForEach(domains, content: domainRow) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.never)

            CapturePanel().padding(8)
        }
    }

    private func appRow(_ item: FlowGroup) -> some View {
        SidebarRow(title: item.name, count: item.count, isSelected: model.sidebarSelection == .app(item.name)) {
            model.sidebarSelection = .app(item.name)
        } icon: {
            // A resolved local app gets its real icon; User-Agent groups don't have one.
            if let path = item.bundlePath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 16, height: 16)
            } else {
                Image(systemName: "app.dashed")
            }
        }
        .contextMenu {
            Button("Clear \(item.name) requests (\(item.count))", role: .destructive) {
                controller.clearApp(item.name)
                if model.sidebarSelection == .app(item.name) { model.sidebarSelection = .allTraffic }
            }
            .disabled(controller.session != nil)
            if item.bundlePath != nil {
                Button("Capture Only \(item.name)") { controller.add(item.name, to: .allowApps) }
            }
        }
    }

    private func domainRow(_ item: FlowGroup) -> some View {
        SidebarRow(title: item.name, count: item.count, hasFailures: item.failures > 0,
                   isSelected: model.sidebarSelection == .domain(item.name)) {
            model.sidebarSelection = .domain(item.name)
        } icon: {
            HostAvatar(item.name, size: 18)
        }
        .help(item.failures > 0 ? "\(item.name): \(item.failures) failed" : item.name)
        .contextMenu {
            Button("Clear \(item.name) requests (\(item.count))", role: .destructive) {
                controller.clearDomain(item.name)
                if model.sidebarSelection == .domain(item.name) { model.sidebarSelection = .allTraffic }
            }
            .disabled(controller.session != nil)
            Button("Bypass \(item.name)") { controller.addBypass(item.name) }
            Button("Block \(item.name)") { controller.add(item.name, to: .block) }
            Button("Capture Only \(item.name)") { controller.add(item.name, to: .allow) }
        }
    }

    private func row(_ title: String, icon: String, count: Int, selection: SidebarSelection) -> some View {
        SidebarRow(title: title, count: count, isSelected: model.sidebarSelection == selection) {
            model.sidebarSelection = selection
        } icon: {
            Image(systemName: icon)
        }
    }

    private func heading(_ title: String, isCollapsed: Binding<Bool>) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { isCollapsed.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed.wrappedValue ? -90 : 0))
                Spacer()
            }
            .foregroundStyle(.inkFaint)
            .padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isCollapsed.wrappedValue ? "Collapsed" : "Expanded")
    }
}

private struct SidebarRow<Icon: View>: View {
    let title: String
    let count: Int
    var hasFailures = false
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @EnvironmentObject private var controller: CaptureController
    @State private var isHovered = false

    var body: some View {
        Button {
            controller.settingsSection = nil
            action()
        } label: {
            HStack(spacing: 9) {
                icon()
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? Color.ink : .inkMuted)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected || isHovered ? Color.ink : .inkMuted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if hasFailures {
                    Circle().fill(.danger).frame(width: 5, height: 5).accessibilityLabel("Has failures")
                }
                if count > 0 {
                    Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.inkFaint)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isSelected ? Color.raisedStrong.opacity(0.8) : isHovered ? .surface : .clear,
                        in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The proxy at a glance: its address and throughput, whether this Mac goes
/// through it, the certificate, and Start / Stop.
private struct CapturePanel: View {
    @EnvironmentObject var controller: CaptureController
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(controller.isRunning ? Color.success : .inkFaint).frame(width: 7, height: 7)
                Text(controller.isRunning ? "Capturing" : "Capture is off")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.ink)
                Spacer()
                if controller.isRunning {
                    Text("↓\(FlowPresentation.byteString(controller.bytesIn)) ↑\(FlowPresentation.byteString(controller.bytesOut))")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(.inkFaint)
                        .lineLimit(1)
                }
            }
            if controller.isRunning {
                HStack(spacing: 4) {
                    Text(verbatim: address).font(.system(size: 11, design: .monospaced)).foregroundStyle(.inkMuted)
                        .lineLimit(1)
                    CopyButton(text: { address }, help: "Copy the proxy address to set on your device's Wi-Fi")
                    Spacer()
                }
            } else {
                Text(controller.statusMessage).font(.system(size: 11)).foregroundStyle(.inkMuted).lineLimit(2)
            }
            Hairline()
            Toggle(isOn: $controller.captureThisMac) {
                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer").foregroundStyle(macColor)
                    Text("This Mac").foregroundStyle(.ink)
                    Spacer()
                }
                .font(.system(size: 11.5, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(.brandFill)
            .help(macHelp)
            certificate
            Button(action: controller.toggleRun) {
                Label(controller.isRunning ? "Stop" : "Start Capture",
                      systemImage: controller.isRunning ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(controller.isRunning ? .stop : .brand))
            .help(controller.isRunning ? "Stop the proxy" : "Start the proxy")
        }
        .padding(12)
        .background(.surface, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.hairline) }
    }

    private var address: String { "\(controller.deviceProxyHost):\(controller.listenPort)" }

    @ViewBuilder
    private var certificate: some View {
        switch controller.trustState {
        case .trusted:
            Menu {
                Button("Show Certificate in Finder", action: controller.revealCACertificate)
                Button("Certificate Settings…") { controller.settingsSection = .certificate }
                Divider()
                Button("Remove Certificate…", role: .destructive) { confirmingRemoval = true }
            } label: {
                HStack(spacing: 6) {
                    if controller.isRemovingCA {
                        ProgressView().controlSize(.mini)
                        Text("Removing certificate…").foregroundStyle(.ink)
                    } else {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.success)
                        Text("Certificate trusted").foregroundStyle(.ink)
                    }
                    Spacer()
                    Image(systemName: "ellipsis").font(.system(size: 10, weight: .semibold)).foregroundStyle(.inkFaint)
                }
                .font(.system(size: 11.5, weight: .medium))
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(controller.isRemovingCA)
            .help("Verified: this Mac accepts certificates Weaver issues, so HTTPS from Mac apps can be decrypted.")
            .confirmationDialog("Remove Weaver's certificate?", isPresented: $confirmingRemoval) {
                Button("Remove Certificate", role: .destructive, action: controller.removeCA)
            } message: {
                Text("This Mac stops trusting it and HTTPS from this Mac's apps can't be captured until you trust it again. This Mac is taken off the proxy first. macOS asks you to confirm.")
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                controller.refreshTrustState()
            }
        case .installedNotTrusted, .notInstalled:
            Button(action: controller.installAndTrustCA) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal").foregroundStyle(.warning)
                    Text(controller.trustState == .notInstalled ? "Install Certificate…" : "Trust Certificate…")
                        .foregroundStyle(.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.inkFaint)
                }
                .font(.system(size: 11.5, weight: .medium))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Adds Weaver's certificate to your login keychain and trusts it for HTTPS. macOS asks for your password to confirm. Only needed to capture Mac apps; for iPhone or Android, install it on the device instead.")
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                controller.refreshTrustState()
            }
        }
    }

    private var macColor: Color {
        switch controller.systemProxyState {
        case .on: return .success
        case .failed: return .warning
        case .off, .configuring: return .inkMuted
        }
    }

    private var macHelp: String {
        switch controller.systemProxyState {
        case .on(let services):
            return "This Mac's HTTP/HTTPS is routed through Weaver (\(services.joined(separator: ", "))). Turn off to restore the previous network settings."
        case .configuring:
            return "Setting this Mac's system proxy…"
        case .failed(let why):
            return "Couldn't route this Mac through Weaver: \(why). Turn it off and on to retry."
        case .off:
            return "Capture this Mac's own traffic: sets the system HTTP/HTTPS proxy automatically while the proxy runs, and restores it on stop or quit."
        }
    }
}
