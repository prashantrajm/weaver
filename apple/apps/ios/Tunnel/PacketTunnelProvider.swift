import NetworkExtension
import os
import WeaverCore

/// The on-device packet tunnel — the extension process that captures traffic in
/// the background. It claims the IPv4 default route, hands every packet to a
/// userspace TCP/IP stack (`TunnelStack`) that terminates connections locally
/// and relays them to the real destination, capturing each connection to the
/// shared App Group store the app reads.
///
/// IPv6 is deliberately left unrouted so v6 traffic flows natively and keeps
/// working while capture covers IPv4. `:443` is decrypted by the in-extension
/// MITM proxy when the shared CA is present; everything else is relayed and
/// recorded at the connection level.
///
/// Capture settings (bypass list, HTTP/3 blocking, recording) are edited in the
/// app and read here from the App Group, then re-read whenever the app posts
/// `SharedCaptureSettings.changedNotification`.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let log = Logger(subsystem: "com.weaver.ios.tunnel", category: "tunnel")
    private var stack: TunnelStack?
    private var mitm: MITMProxy?
    private var captureStore: SharedCaptureStore?

    private let settings = AppGroup.identifier.flatMap(SharedCaptureSettings.init(appGroup:))
    private let filter = HostFilter()
    private let isRecording = LockedFlag(true)
    private let signalQueue = DispatchQueue(label: "com.weaver.tunnel.signals")
    private var observations: [SharedCaptureSettings.Observation] = []

    override func startTunnel(options: [String: NSObject]?,
                              completionHandler: @escaping (Error?) -> Void) {
        log.log("startTunnel")
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["10.64.0.2"], subnetMasks: ["255.255.255.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]   // capture all IPv4
        settings.ipv4Settings = ipv4
        settings.mtu = 1500
        // Route DNS through the tunnel too, so name lookups are relayed.
        settings.dnsSettings = NEDNSSettings(servers: ["8.8.8.8", "1.1.1.1"])

        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else { completionHandler(nil); return }
            if let error {
                self.log.error("setTunnelNetworkSettings failed: \(error.localizedDescription)")
                completionHandler(error)
                return
            }
            Self.apply(self.settings, filter: self.filter, isRecording: self.isRecording)

            // Start the in-extension MITM proxy; :443 connections are decrypted
            // through it. If the CA hasn't been exported yet, it returns nil and
            // 443 falls back to an encrypted relay (still captured, not decrypted).
            let mitm = MITMProxy(filter: self.filter, isRecording: self.isRecording)
            let mitmPort = mitm.start()
            self.mitm = mitm

            let store = SharedCaptureStore(isRecording: self.isRecording)
            self.captureStore = store
            self.observeApp(mitm: mitm, store: store)
            self.stack = TunnelStack(
                writePacket: { [weak self] packet in
                    self?.packetFlow.writePackets([packet], withProtocols: [AF_INET as NSNumber])
                },
                store: store,
                mitmProxyPort: mitmPort)
            self.log.log("tunnel up — capturing IPv4 (MITM \(mitmPort != nil ? "on" : "off"))")
            self.readPackets()
            completionHandler(nil)
        }
    }

    /// Load the app's capture settings into this process's live state.
    private static func apply(_ settings: SharedCaptureSettings?, filter: HostFilter,
                              isRecording: LockedFlag) {
        guard let settings else { return }
        settings.apply(to: filter)
        isRecording.value = settings.isRecording
    }

    /// React to the app: re-read settings when they change, empty the stores
    /// when the user clears the capture. The handlers capture only the
    /// thread-safe pieces they touch, never the provider itself.
    private func observeApp(mitm: MITMProxy, store: SharedCaptureStore?) {
        let settings = self.settings
        let filter = self.filter
        let isRecording = self.isRecording
        let changed = SharedCaptureSettings.observe(
            SharedCaptureSettings.changedNotification, queue: signalQueue
        ) {
            Self.apply(settings, filter: filter, isRecording: isRecording)
        }
        let cleared = SharedCaptureSettings.observe(
            SharedCaptureSettings.clearNotification, queue: signalQueue
        ) {
            mitm.clear()
            store?.clear()
        }
        observations = [changed, cleared].compactMap { $0 }
    }

    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            for packet in packets { self.stack?.input(packet) }
            self.readPackets()
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason,
                             completionHandler: @escaping () -> Void) {
        log.log("stopTunnel: \(String(describing: reason))")
        observations.removeAll()
        stack?.shutdown()
        stack = nil
        captureStore = nil
        mitm?.stop()
        mitm = nil
        completionHandler()
    }
}
