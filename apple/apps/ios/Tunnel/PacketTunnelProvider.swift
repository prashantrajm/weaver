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
    private var memoryGuard: MemoryGuard?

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

        Self.apply(self.settings, filter: filter, isRecording: isRecording)

        // Start the in-extension MITM proxy; :443 connections are decrypted
        // through it. If the CA hasn't been exported yet, it returns nil and
        // 443 falls back to an encrypted relay (still captured, not decrypted).
        let mitm = MITMProxy(filter: filter, isRecording: isRecording)
        let mitmPort = mitm.start()
        self.mitm = mitm
        if let mitmPort { settings.proxySettings = Self.proxySettings(port: mitmPort) }

        setTunnelNetworkSettings(settings) { [weak self, mitm] error in
            guard let self else { completionHandler(nil); return }
            if let error {
                self.log.error("setTunnelNetworkSettings failed: \(error.localizedDescription)")
                mitm.stop()
                self.mitm = nil
                completionHandler(error)
                return
            }

            let store = SharedCaptureStore(isRecording: self.isRecording)
            self.captureStore = store
            self.observeApp(mitm: mitm, store: store)
            self.stack = TunnelStack(
                writePacket: { [weak self] packet in
                    self?.packetFlow.writePackets([packet], withProtocols: [AF_INET as NSNumber])
                },
                store: store,
                mitmProxyPort: mitmPort)
            self.memoryGuard = MemoryGuard { [weak stack = self.stack, weak mitm] seconds, isCritical in
                mitm?.freeMemory(closingIdleAfter: seconds, clearingCaches: isCritical)
                stack?.closeIdle(after: seconds)
            }
            self.log.log("tunnel up — capturing IPv4 (MITM \(mitmPort != nil ? "on" : "off"))")
            self.readPackets()
            completionHandler(nil)
        }
    }

    /// Send HTTP(S) straight to the proxy. Apps that use the system's
    /// networking connect to it directly, which saves rebuilding those
    /// connections from packets; the rest still arrive through `TunnelStack`.
    private static func proxySettings(port: UInt16) -> NEProxySettings {
        let proxy = NEProxySettings()
        let server = NEProxyServer(address: "127.0.0.1", port: Int(port))
        proxy.httpEnabled = true
        proxy.httpServer = server
        proxy.httpsEnabled = true
        proxy.httpsServer = server
        proxy.matchDomains = [""]   // every domain
        proxy.excludeSimpleHostnames = true
        // Local devices, and system services that only accept Apple's own
        // certificates.
        proxy.exceptionList = [
            "*.local", "169.254/16", "captive.apple.com", "*.push.apple.com", "*.ess.apple.com",
            "*.push-apple.com.akadns.net", "gateway.icloud.com", "ocsp2.apple.com", "*.apple.com",
        ]
        return proxy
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
        log.log("stopTunnel: \(reason.rawValue)")
        memoryGuard = nil
        observations.removeAll()
        stack?.shutdown()
        stack = nil
        captureStore = nil
        mitm?.stop()
        mitm = nil
        completionHandler()
    }
}
