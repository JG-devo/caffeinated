import Foundation
import IOKit.pwr_mgt

/// The native, subprocess-free equivalent of `caffeinate`.
///
/// Instead of shelling out, we ask the OS power manager directly for
/// "assertions" — promises macOS keeps that it won't sleep while held.
/// Releasing them restores normal sleep behaviour.
final class KeepAwake {
    /// IDs of the assertions we currently hold. Empty == not keeping awake.
    private var assertionIDs: [IOPMAssertionID] = []

    var isHeld: Bool { !assertionIDs.isEmpty }

    /// Start holding power assertions.
    ///
    /// - Parameter keepDisplayAwake: when `false` (the default behaviour we
    ///   want), only the *system* is kept awake (`-i`/`-s`) and the display is
    ///   still free to sleep. When `true`, the screen is kept on too (the `-u`
    ///   flag of `caffeinate`).
    func start(keepDisplayAwake: Bool) {
        guard assertionIDs.isEmpty else { return } // already held
        let reason = "Caffeinated is keeping your Mac awake" as CFString

        var types: [String] = [
            kIOPMAssertionTypePreventUserIdleSystemSleep, // -i: no system idle sleep
            kIOPMAssertionTypePreventSystemSleep,         // -s: no system sleep on AC
        ]
        if keepDisplayAwake {
            types.append(kIOPMAssertionTypePreventUserIdleDisplaySleep) // -u: display on
        }

        for type in types {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if result == kIOReturnSuccess {
                assertionIDs.append(id)
            }
        }
    }

    func stop() {
        for id in assertionIDs {
            IOPMAssertionRelease(id)
        }
        assertionIDs.removeAll()
    }

    /// Backstop: release any held assertions if this object is torn down without
    /// an explicit stop() (e.g. on quit). macOS also releases them when the
    /// process exits, but doing it here makes the behaviour explicit.
    deinit {
        stop()
    }
}
