#if os(iOS)
import SwiftUI
import NetworkExtension
import WeaverCore
import InspectorKit

/// The one-stop "are we ready to capture?" screen, pushed from Settings. Two
/// gates, both shown with live state: the VPN packet-tunnel extension (running
/// or not) and the CA (installed + Full-Trust enabled or not). When both are
/// green, capture works with no manual Wi-Fi proxy. Owns no `NavigationStack`;
/// the presenting stack provides it.
struct SetupGuideScreen: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var tunnel: TunnelController

    private var ready: Bool { tunnel.status == .connected && store.trustStatus == .trusted }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ReadyBanner(ready: ready)

                Text("Two steps to start capturing this device's network traffic — no Wi-Fi proxy setup.")
                    .font(.subheadline).foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VPNCard()

                CertificateSetupSection()
            }
            .padding(16)
        }
        .screen("Setup Guide")
        .onAppear { store.refreshTrustStatus() }
    }
}

/// Green when both gates pass; neutral otherwise.
private struct ReadyBanner: View {
    let ready: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: ready ? "checkmark.seal.fill" : "seal")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(ready ? Color.success : .inkMuted)
            VStack(alignment: .leading, spacing: 3) {
                Text(ready ? "Ready to intercept" : "Not ready yet")
                    .font(.headline).foregroundStyle(.ink)
                Text(ready ? "All systems configured correctly"
                           : "Finish the steps below to start capturing")
                    .font(.footnote).foregroundStyle(.inkMuted)
            }
        }
        .card(ready ? .success.opacity(0.12) : .surface)
    }
}

/// VPN extension gate: enable/disable the packet tunnel and show its live state.
struct VPNCard: View {
    @EnvironmentObject var store: IOSCaptureStore
    @EnvironmentObject var tunnel: TunnelController
    @State private var busy = false

    private var on: Bool { tunnel.isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                statusDot
                VStack(alignment: .leading, spacing: 2) {
                    Text(on ? "VPN Extension Enabled" : "VPN Extension")
                        .font(.headline)
                        .foregroundStyle(on ? .success : .ink)
                    Text(tunnel.statusText)
                        .font(.subheadline).foregroundStyle(.inkMuted)
                }
                Spacer()
            }

            Button {
                busy = true
                Task {
                    if on { tunnel.stop() } else { await store.startCapture(tunnel) }
                    busy = false
                }
            } label: {
                Label(on ? "Turn Off" : "Turn On Capture",
                      systemImage: on ? "stop.fill" : "bolt.fill")
            }
            .buttonStyle(.block(on ? .stop : .primary))
            // The extension decrypts with the CA the app exports on launch, so
            // wait for it before the first start.
            .disabled(busy || tunnel.isTransitioning || store.authority == nil)

            if let err = tunnel.lastError {
                Text(err).font(.caption).foregroundStyle(.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("The first time, iOS asks you to allow the VPN configuration. Capture runs in a background extension, so it keeps working when Weaver isn't open.")
                .font(.caption2).foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private var statusDot: some View {
        Circle()
            .fill(dotColor)
            .frame(width: 26, height: 26)
            .overlay {
                Image(systemName: on ? "checkmark" : "bolt.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
            }
    }

    private var dotColor: Color {
        switch tunnel.status {
        case .connected: return .success
        case .connecting, .reasserting, .disconnecting: return .warning
        default: return .inkMuted
        }
    }
}
#endif
