import Foundation
import os

/// Watches how much memory iOS still allows this process and asks for some
/// back before it runs out. iOS ends the extension at its limit, which turns
/// the VPN off.
final class MemoryGuard {
    private let timer: DispatchSourceTimer
    private let pressure: DispatchSourceMemoryPressure

    /// `free` is given how many seconds a connection may have been idle, and
    /// whether memory is nearly gone.
    init(free: @escaping @Sendable (_ idleSeconds: Double, _ isCritical: Bool) -> Void) {
        let queue = DispatchQueue(label: "com.weaver.tunnel.memory", qos: .userInitiated)
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler {
            let left = os_proc_available_memory()
            guard left > 0, left < 18 << 20 else { return }
            Self.run(free, isCritical: left < 12 << 20)
        }
        pressure = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: queue)
        pressure.setEventHandler { Self.run(free, isCritical: true) }
        timer.resume()
        pressure.resume()
    }

    deinit {
        timer.cancel()
        pressure.cancel()
    }

    private static func run(_ free: (Double, Bool) -> Void, isCritical: Bool) {
        free(isCritical ? 3 : 10, isCritical)
        // Return pages malloc is keeping for reuse; they count too.
        malloc_zone_pressure_relief(nil, 0)
    }
}
