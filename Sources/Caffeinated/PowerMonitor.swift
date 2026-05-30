import Foundation
import IOKit.ps

/// Watches for power-source changes (plugged/unplugged, battery level) and
/// reports the current state, so we can auto-off on battery if asked.
final class PowerMonitor {
    private var runLoopSource: CFRunLoopSource?
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue().onChange()
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    deinit {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
    }

    /// Current power state. `percent` is nil on a Mac with no battery (desktop),
    /// which we treat as "always on AC".
    static func currentState() -> (onBattery: Bool, percent: Int?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return (false, nil) }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }

            let onBattery = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSBatteryPowerValue
            var percent: Int?
            if let current = desc[kIOPSCurrentCapacityKey] as? Int,
               let maximum = desc[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                percent = Int((Double(current) / Double(maximum)) * 100.0)
            }
            return (onBattery, percent)
        }
        return (false, nil) // no battery source -> treat as on AC
    }
}
