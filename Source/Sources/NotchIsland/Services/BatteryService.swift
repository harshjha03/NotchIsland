import AppKit
import IOKit.ps

/// Battery state via IOKit power-source notifications — event-driven, no
/// polling, no permissions.
@MainActor
final class BatteryService: ObservableObject {
    @Published var percent = 0
    @Published var isCharging = false
    @Published var hasBattery = true

    init() {
        refresh()
        // ponytail: run-loop source never removed — service lives for the
        // app's lifetime.
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<BatteryService>.fromOpaque(context).takeUnretainedValue().refresh()
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(
            callback, Unmanaged.passUnretained(self).toOpaque()
        )?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func refresh() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let source = sources.first,
              let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        else {
            hasBattery = false
            return
        }
        hasBattery = true
        percent = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
        isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
    }
}
