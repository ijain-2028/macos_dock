import Foundation
import IOKit.ps
import Observation

/// Battery state from IOKit's power-source API, updated through a run-loop notification (no polling).
@MainActor
@Observable
final class BatteryService {
    private(set) var hasBattery = false
    /// 0...1
    private(set) var level: Double = 1
    private(set) var isCharging = false
    private(set) var isOnAC = true
    /// Minutes remaining (to empty, or to full while charging). nil = still calculating.
    private(set) var minutesRemaining: Int?

    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var fallbackTimer: Timer?

    func start() {
        refresh()
        // IOKit calls a C function pointer, so we pass `self` through the context pointer.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<BatteryService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        // Time-remaining estimates change without a power-source event, so refresh them occasionally.
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            hasBattery = true
            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            level = max > 0 ? Double(current) / Double(max) : 0
            isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
            isOnAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            let minutes = isCharging ? desc[kIOPSTimeToFullChargeKey] as? Int : desc[kIOPSTimeToEmptyKey] as? Int
            minutesRemaining = (minutes ?? -1) > 0 ? minutes : nil
            return
        }
        hasBattery = false
        isOnAC = true
    }
}
