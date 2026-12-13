#if os(iOS)
import Foundation
import NetworkExtension
import Combine

/// App-side control of the packet-tunnel VPN, the app's primary capture path.
/// Installs the VPN configuration (the profile the user approves once),
/// starts/stops it, and publishes live status for the one-button "turn on
/// capture" flow. The capture itself runs in the `PacketTunnelProvider`
/// extension; this just drives its lifecycle.
@MainActor
final class TunnelController: ObservableObject {
    /// The embedded extension's bundle ID: always `<app bundle ID>.tunnel`
    /// (see project.yml).
    static var providerBundleID: String {
        (Bundle.main.bundleIdentifier ?? "") + ".tunnel"
    }

    @Published private(set) var status: NEVPNStatus = .invalid
    @Published private(set) var lastError: String?

    private var manager: NETunnelProviderManager?
    nonisolated(unsafe) private var statusObserver: NSObjectProtocol?

    var isActive: Bool { status == .connected || status == .connecting || status == .reasserting }

    /// True while the system is moving between on and off; controls should
    /// wait rather than send another start/stop.
    var isTransitioning: Bool { status == .connecting || status == .disconnecting }

    /// One-line, user-facing description of the tunnel state.
    var statusText: String {
        switch status {
        case .connected: return "Running and capturing traffic"
        case .connecting: return "Connecting…"
        case .disconnecting: return "Stopping…"
        case .reasserting: return "Reconnecting…"
        case .disconnected: return "Off"
        case .invalid: return "Not installed yet"
        @unknown default: return "Unknown"
        }
    }

    init() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange, object: nil, queue: .main
        ) { [weak self] note in
            // Delivered on the main queue; read the Sendable status synchronously
            // so the non-Sendable connection never crosses an isolation boundary.
            guard let status = (note.object as? NEVPNConnection)?.status else { return }
            Task { @MainActor in self?.status = status }
        }
    }

    deinit {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
    }

    /// Load an existing saved VPN configuration, if the user installed one before.
    func refresh() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            self.manager = managers.first
            self.status = manager?.connection.status ?? .invalid
        } catch {
            self.lastError = "Load failed: \(error.localizedDescription)"
        }
    }

    /// Create + save the VPN configuration if needed. The first save prompts the
    /// user to allow the VPN profile (system dialog + Face ID / passcode).
    @discardableResult
    func install() async -> Bool {
        let manager = self.manager ?? NETunnelProviderManager()
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.providerBundleID
        // Required by NE even for on-device tunnels; not a real server.
        proto.serverAddress = "Weaver (on-device)"
        manager.protocolConfiguration = proto
        manager.localizedDescription = "Weaver Capture"
        manager.isEnabled = true
        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()   // re-load so it's usable now
            self.manager = manager
            self.status = manager.connection.status
            self.lastError = nil
            return true
        } catch {
            self.lastError = "Install failed: \(error.localizedDescription)"
            return false
        }
    }

    /// Install (if needed) and start the tunnel.
    ///
    /// iOS allows one enabled VPN configuration at a time: starting another
    /// app's VPN quietly disables ours, and it stays disabled after that VPN
    /// stops (`NEVPNError.configurationDisabled`). So reload the saved
    /// configuration first, re-enable it when needed, and retry once if the
    /// system still reports it disabled or stale.
    func start() async {
        await refresh()
        if manager?.isEnabled != true { guard await install() else { return } }
        do {
            try manager?.connection.startVPNTunnel()
            self.lastError = nil
        } catch let error as NEVPNError where error.code == .configurationDisabled || error.code == .configurationStale {
            guard await install() else { return }
            do {
                try manager?.connection.startVPNTunnel()
                self.lastError = nil
            } catch {
                self.lastError = "Start failed: \(error.localizedDescription)"
            }
        } catch {
            self.lastError = "Start failed: \(error.localizedDescription)"
        }
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
    }

    /// Start when off, stop when on.
    func toggle() async {
        if isActive { stop() } else { await start() }
    }
}
#endif
