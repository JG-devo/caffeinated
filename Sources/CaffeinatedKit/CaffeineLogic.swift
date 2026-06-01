import Foundation

/// What the watcher should do when keep-awake is reconciled against whether the
/// watched app is running.
public enum WatchAction: Equatable, Sendable {
    case activate
    case deactivate
    case none
}

/// The result of reconciling the watcher: the action plus the resulting flag
/// state. `activatedByWatch` distinguishes a watch-driven session from a manual
/// one (so the poll only switches off sessions it started); `manuallyPaused`
/// records a user/auto-off override that survives until the app relaunches.
public struct WatchReconcile: Equatable, Sendable {
    public let action: WatchAction
    public let activatedByWatch: Bool
    public let manuallyPaused: Bool

    public init(_ action: WatchAction, activatedByWatch: Bool, manuallyPaused: Bool) {
        self.action = action
        self.activatedByWatch = activatedByWatch
        self.manuallyPaused = manuallyPaused
    }
}

/// Pure decision logic, with no side effects — easy to unit test.
public enum CaffeineLogic {
    /// Reconciles keep-awake against the watched app's running state.
    ///
    /// - Running + off + not paused → activate (and mark watch-driven).
    /// - Not running + on + watch-driven → deactivate. A *manual* session
    ///   (`activatedByWatch == false`) is left alone, so the watcher never kills
    ///   a hotkey/timer session just because the watched app is closed.
    /// - `manuallyPaused` is only ever cleared by a real launch (handled by the
    ///   caller), never here, so a transient "not running" tick can't cause an
    ///   on/off oscillation.
    public static func reconcileWatch(
        watchEnabled: Bool,
        appRunning: Bool,
        isActive: Bool,
        activatedByWatch: Bool,
        manuallyPaused: Bool
    ) -> WatchReconcile {
        guard watchEnabled else {
            return WatchReconcile(.none, activatedByWatch: activatedByWatch, manuallyPaused: manuallyPaused)
        }
        if appRunning {
            if !isActive, !manuallyPaused {
                return WatchReconcile(.activate, activatedByWatch: true, manuallyPaused: false)
            }
            return WatchReconcile(.none, activatedByWatch: activatedByWatch, manuallyPaused: manuallyPaused)
        } else {
            if isActive, activatedByWatch {
                return WatchReconcile(.deactivate, activatedByWatch: false, manuallyPaused: manuallyPaused)
            }
            return WatchReconcile(.none, activatedByWatch: false, manuallyPaused: manuallyPaused)
        }
    }

    /// Today's session count, honouring the day boundary: returns the saved count
    /// only if it was recorded today, else 0.
    public static func activationsToday(
        savedDay: Date?,
        savedCount: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Int {
        guard let savedDay, calendar.isDate(savedDay, inSameDayAs: now) else { return 0 }
        return savedCount
    }

    /// Drops history entries with non-finite or negative durations (e.g. from a
    /// hand-edited or corrupt `UserDefaults` blob) that would otherwise crash the
    /// chart / duration formatter.
    public static func sanitized(_ history: [DailyStat]) -> [DailyStat] {
        history.filter { $0.seconds.isFinite && $0.seconds >= 0 }
    }

    /// Whether the battery rule says we should switch off right now.
    public static func batteryShouldTurnOff(rule: BatteryRule, onBattery: Bool, percent: Int?) -> Bool {
        guard onBattery else { return false }
        switch rule {
        case .never:
            return false
        case .onBattery:
            return true
        case .belowThreshold:
            guard let percent else { return false }
            return percent <= BatteryRule.lowThreshold
        }
    }

    /// The user-facing reason for a battery-triggered switch-off, or nil if the
    /// rule wouldn't switch off. Derives the message from the actual percentage
    /// (no fabricated number when it's unknown).
    public static func batteryOffReason(rule: BatteryRule, percent: Int?) -> String? {
        switch rule {
        case .never:
            return nil
        case .onBattery:
            return "Your Mac is running on battery."
        case .belowThreshold:
            return percent.map { "Battery dropped to \($0)%." }
        }
    }

    /// The toast for a user-initiated keep-awake toggle (icon click, header
    /// switch, or hotkey), or nil when nothing should be posted. Returns nil for a
    /// no-op (state unchanged) and — crucially — for a manual-on that was vetoed
    /// (asked on but ended off), since the battery/auto-off path owns that toast.
    public static func manualToggleToast(
        wasActive: Bool,
        isActive: Bool,
        autoOffDate: Date?
    ) -> (title: String, body: String)? {
        if isActive, !wasActive {
            let body: String
            if let off = autoOffDate {
                body = "Awake until \(off.formatted(date: .omitted, time: .shortened))."
            } else {
                body = "Your Mac will stay awake."
            }
            return ("Caffeinated on", body)
        }
        if !isActive, wasActive {
            return ("Caffeinated off", "Your Mac can sleep again.")
        }
        return nil
    }

    /// The next time today/tomorrow matching the bedtime. `>=` so that activating
    /// exactly at the bedtime minute fires now rather than ~24h later.
    public static func nextBedtime(
        after now: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        components.second = 0
        guard let todays = calendar.date(from: components) else { return nil }
        return todays >= now ? todays : calendar.date(byAdding: .day, value: 1, to: todays)
    }

    /// The earliest applicable auto-off time from the timer and/or bedtime,
    /// or nil if keep-awake should run indefinitely.
    public static func autoOffDate(
        timerMinutes: Int,
        bedtimeEnabled: Bool,
        bedtimeHour: Int,
        bedtimeMinute: Int,
        now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        var candidate: Date?
        if timerMinutes > 0 {
            candidate = now.addingTimeInterval(TimeInterval(timerMinutes * 60))
        }
        if bedtimeEnabled,
           let bedtime = nextBedtime(after: now, hour: bedtimeHour, minute: bedtimeMinute, calendar: calendar) {
            candidate = [candidate, bedtime].compactMap { $0 }.min()
        }
        return candidate
    }

    // MARK: - Stats (per-day awake time)

    /// Splits an awake interval into per-day segments at midnight boundaries, so
    /// a session that spans midnight is attributed to each day correctly.
    public static func daySegments(
        from start: Date,
        to end: Date,
        calendar: Calendar = .current
    ) -> [DailyStat] {
        guard end > start else { return [] }
        var segments: [DailyStat] = []
        var cursor = start
        while cursor < end {
            let dayStart = calendar.startOfDay(for: cursor)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? end
            let segmentEnd = min(end, nextDay)
            segments.append(DailyStat(dayStart: dayStart, seconds: segmentEnd.timeIntervalSince(cursor)))
            cursor = segmentEnd
        }
        return segments
    }

    /// Adds `seconds` to `day`'s total in `history` (creating the entry if
    /// needed), sorted oldest-first and capped at `maxDays`.
    public static func merging(
        _ history: [DailyStat],
        day: Date,
        seconds: TimeInterval,
        calendar: Calendar = .current,
        maxDays: Int = 30
    ) -> [DailyStat] {
        guard seconds > 0 else { return history }
        let dayStart = calendar.startOfDay(for: day)
        var result = history
        if let index = result.firstIndex(where: { calendar.isDate($0.dayStart, inSameDayAs: dayStart) }) {
            result[index].seconds += seconds
        } else {
            result.append(DailyStat(dayStart: dayStart, seconds: seconds))
        }
        result.sort { $0.dayStart < $1.dayStart }
        if result.count > maxDays {
            result.removeFirst(result.count - maxDays)
        }
        return result
    }

    /// Records a completed awake session into `history`, split across any days
    /// it spanned.
    public static func recordingSession(
        _ history: [DailyStat],
        from start: Date,
        to end: Date,
        calendar: Calendar = .current,
        maxDays: Int = 30
    ) -> [DailyStat] {
        var result = history
        for segment in daySegments(from: start, to: end, calendar: calendar) {
            result = merging(result, day: segment.dayStart, seconds: segment.seconds, calendar: calendar, maxDays: maxDays)
        }
        return result
    }

    /// Total awake seconds for `now`'s day: recorded history for today plus the
    /// portion of any in-progress session that falls on today (so a session that
    /// started yesterday only counts from midnight).
    public static func awakeToday(
        history: [DailyStat],
        sessionStart: Date?,
        now: Date,
        calendar: Calendar = .current
    ) -> TimeInterval {
        var total = history.first { calendar.isDate($0.dayStart, inSameDayAs: now) }?.seconds ?? 0
        if let start = sessionStart {
            let from = max(start, calendar.startOfDay(for: now))
            if now > from { total += now.timeIntervalSince(from) }
        }
        return total
    }

    /// The last `count` days (oldest first): today uses `todayTotal`, past days
    /// come from `history`, and any missing day is zero. This is the chart data.
    public static func recentDays(
        _ count: Int,
        asOf now: Date,
        todayTotal: TimeInterval,
        history: [DailyStat],
        calendar: Calendar = .current
    ) -> [DailyStat] {
        let todayStart = calendar.startOfDay(for: now)
        var result: [DailyStat] = []
        for offset in stride(from: count - 1, through: 0, by: -1) {
            guard let dayStart = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { continue }
            let seconds: TimeInterval
            if calendar.isDate(dayStart, inSameDayAs: todayStart) {
                seconds = todayTotal
            } else {
                seconds = history.first { calendar.isDate($0.dayStart, inSameDayAs: dayStart) }?.seconds ?? 0
            }
            result.append(DailyStat(dayStart: dayStart, seconds: seconds))
        }
        return result
    }
}
