import Foundation

/// Auto-off rule when running on battery.
public enum BatteryRule: Int, CaseIterable, Sendable {
    case never = 0
    case belowThreshold = 1 // off when on battery and at/under `lowThreshold`
    case onBattery = 2      // off whenever unplugged

    public static let lowThreshold = 20
}
