import Foundation

/// One day's total awake time, for the history chart.
public struct DailyStat: Identifiable, Codable, Equatable, Sendable {
    public var dayStart: Date
    public var seconds: TimeInterval
    public var id: Date { dayStart }

    public init(dayStart: Date, seconds: TimeInterval) {
        self.dayStart = dayStart
        self.seconds = seconds
    }
}
