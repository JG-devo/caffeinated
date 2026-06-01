import XCTest
@testable import CaffeinatedKit

final class CaffeineLogicTests: XCTestCase {
    // A fixed UTC calendar so date math is deterministic across machines.
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: - reconcileWatch

    func testReconcileDisabledIsNoOp() {
        let r = CaffeineLogic.reconcileWatch(watchEnabled: false, appRunning: true, isActive: false, activatedByWatch: false, manuallyPaused: true)
        XCTAssertEqual(r, WatchReconcile(.none, activatedByWatch: false, manuallyPaused: true))
    }

    func testReconcileRunningAndOffActivates() {
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: true, isActive: false, activatedByWatch: false, manuallyPaused: false)
        XCTAssertEqual(r, WatchReconcile(.activate, activatedByWatch: true, manuallyPaused: false))
    }

    func testReconcileRunningButPausedStaysOff() {
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: true, isActive: false, activatedByWatch: false, manuallyPaused: true)
        XCTAssertEqual(r, WatchReconcile(.none, activatedByWatch: false, manuallyPaused: true))
    }

    func testReconcileRunningAndAlreadyOnIsNoOp() {
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: true, isActive: true, activatedByWatch: true, manuallyPaused: false)
        XCTAssertEqual(r, WatchReconcile(.none, activatedByWatch: true, manuallyPaused: false))
    }

    func testReconcileQuitDeactivatesWatchSession() {
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: false, isActive: true, activatedByWatch: true, manuallyPaused: false)
        XCTAssertEqual(r, WatchReconcile(.deactivate, activatedByWatch: false, manuallyPaused: false))
    }

    func testReconcileLeavesManualSessionAloneWhenAppClosed() {
        // The regression fix: a manual/hotkey session (not watch-driven) must NOT
        // be switched off just because the watched app isn't running.
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: false, isActive: true, activatedByWatch: false, manuallyPaused: false)
        XCTAssertEqual(r, WatchReconcile(.none, activatedByWatch: false, manuallyPaused: false))
    }

    func testReconcileNotRunningNotActivePreservesPause() {
        // A latched pause (e.g. from a battery auto-off) survives a not-running tick.
        let r = CaffeineLogic.reconcileWatch(watchEnabled: true, appRunning: false, isActive: false, activatedByWatch: false, manuallyPaused: true)
        XCTAssertEqual(r, WatchReconcile(.none, activatedByWatch: false, manuallyPaused: true))
    }

    // MARK: - activationsToday

    func testActivationsTodaySameDay() {
        let now = date(2026, 5, 30, 12, 0)
        XCTAssertEqual(CaffeineLogic.activationsToday(savedDay: date(2026, 5, 30, 1, 0), savedCount: 4, now: now, calendar: cal), 4)
    }

    func testActivationsTodayDifferentDayResets() {
        let now = date(2026, 5, 30, 12, 0)
        XCTAssertEqual(CaffeineLogic.activationsToday(savedDay: date(2026, 5, 29), savedCount: 4, now: now, calendar: cal), 0)
        XCTAssertEqual(CaffeineLogic.activationsToday(savedDay: nil, savedCount: 4, now: now, calendar: cal), 0)
    }

    // MARK: - sanitized

    func testSanitizedDropsBadEntries() {
        let input = [
            DailyStat(dayStart: date(2026, 5, 30), seconds: 100),
            DailyStat(dayStart: date(2026, 5, 29), seconds: .nan),
            DailyStat(dayStart: date(2026, 5, 28), seconds: .infinity),
            DailyStat(dayStart: date(2026, 5, 27), seconds: -5),
        ]
        let out = CaffeineLogic.sanitized(input)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.seconds, 100)
    }

    // MARK: - batteryShouldTurnOff

    func testBatteryNeverNeverOff() {
        XCTAssertFalse(CaffeineLogic.batteryShouldTurnOff(rule: .never, onBattery: true, percent: 5))
    }

    func testBatteryOnBatteryRule() {
        XCTAssertTrue(CaffeineLogic.batteryShouldTurnOff(rule: .onBattery, onBattery: true, percent: nil))
        XCTAssertFalse(CaffeineLogic.batteryShouldTurnOff(rule: .onBattery, onBattery: false, percent: nil))
    }

    func testBatteryBelowThreshold() {
        XCTAssertTrue(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: true, percent: 20))
        XCTAssertTrue(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: true, percent: 10))
        XCTAssertTrue(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: true, percent: 0))
        XCTAssertFalse(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: true, percent: 21))
        XCTAssertFalse(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: true, percent: nil))
        XCTAssertFalse(CaffeineLogic.batteryShouldTurnOff(rule: .belowThreshold, onBattery: false, percent: 5))
    }

    // MARK: - batteryOffReason

    func testBatteryOffReason() {
        XCTAssertNil(CaffeineLogic.batteryOffReason(rule: .never, percent: 5))
        XCTAssertEqual(CaffeineLogic.batteryOffReason(rule: .onBattery, percent: nil), "Your Mac is running on battery.")
        XCTAssertEqual(CaffeineLogic.batteryOffReason(rule: .belowThreshold, percent: 12), "Battery dropped to 12%.")
        // No fabricated number when the percentage is unknown.
        XCTAssertNil(CaffeineLogic.batteryOffReason(rule: .belowThreshold, percent: nil))
    }

    // MARK: - nextBedtime

    func testNextBedtimeLaterToday() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertEqual(CaffeineLogic.nextBedtime(after: now, hour: 23, minute: 0, calendar: cal), date(2026, 5, 30, 23, 0))
    }

    func testNextBedtimeAlreadyPastRollsToTomorrow() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertEqual(CaffeineLogic.nextBedtime(after: now, hour: 9, minute: 0, calendar: cal), date(2026, 5, 31, 9, 0))
    }

    func testNextBedtimeExactlyNowFiresToday() {
        let now = date(2026, 5, 30, 23, 0)
        // Boundary: exactly at bedtime should fire today, not roll ~24h.
        XCTAssertEqual(CaffeineLogic.nextBedtime(after: now, hour: 23, minute: 0, calendar: cal), date(2026, 5, 30, 23, 0))
    }

    // MARK: - autoOffDate

    func testAutoOffTimerOnly() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertEqual(
            CaffeineLogic.autoOffDate(timerMinutes: 60, bedtimeEnabled: false, bedtimeHour: 23, bedtimeMinute: 0, now: now, calendar: cal),
            now.addingTimeInterval(3600)
        )
    }

    func testAutoOffBedtimeOnly() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertEqual(
            CaffeineLogic.autoOffDate(timerMinutes: 0, bedtimeEnabled: true, bedtimeHour: 23, bedtimeMinute: 0, now: now, calendar: cal),
            date(2026, 5, 30, 23, 0)
        )
    }

    func testAutoOffPicksEarlierOfTimerAndBedtime() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertEqual(
            CaffeineLogic.autoOffDate(timerMinutes: 30, bedtimeEnabled: true, bedtimeHour: 23, bedtimeMinute: 0, now: now, calendar: cal),
            now.addingTimeInterval(1800)
        )
    }

    func testAutoOffNoneIsIndefinite() {
        let now = date(2026, 5, 30, 10, 0)
        XCTAssertNil(CaffeineLogic.autoOffDate(timerMinutes: 0, bedtimeEnabled: false, bedtimeHour: 23, bedtimeMinute: 0, now: now, calendar: cal))
    }

    // MARK: - daySegments

    func testDaySegmentsWithinOneDay() {
        let segs = CaffeineLogic.daySegments(from: date(2026, 5, 30, 10, 0), to: date(2026, 5, 30, 11, 30), calendar: cal)
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs.first?.dayStart, cal.startOfDay(for: date(2026, 5, 30)))
        XCTAssertEqual(segs.first?.seconds, 5400)
    }

    func testDaySegmentsSpanningMidnight() {
        let segs = CaffeineLogic.daySegments(from: date(2026, 5, 30, 23, 30), to: date(2026, 5, 31, 0, 30), calendar: cal)
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].dayStart, cal.startOfDay(for: date(2026, 5, 30)))
        XCTAssertEqual(segs[0].seconds, 1800) // 23:30 -> 00:00
        XCTAssertEqual(segs[1].dayStart, cal.startOfDay(for: date(2026, 5, 31)))
        XCTAssertEqual(segs[1].seconds, 1800) // 00:00 -> 00:30
    }

    func testDaySegmentsEmptyWhenEndNotAfterStart() {
        XCTAssertTrue(CaffeineLogic.daySegments(from: date(2026, 5, 30, 10), to: date(2026, 5, 30, 10), calendar: cal).isEmpty)
    }

    // MARK: - merging

    func testMergingAddsAndAccumulates() {
        var h = CaffeineLogic.merging([], day: date(2026, 5, 30), seconds: 100, calendar: cal)
        XCTAssertEqual(h.count, 1)
        h = CaffeineLogic.merging(h, day: date(2026, 5, 30, 18), seconds: 50, calendar: cal)
        XCTAssertEqual(h.count, 1)
        XCTAssertEqual(h.first?.seconds, 150) // accumulates within the same day
    }

    func testMergingIgnoresZero() {
        let existing = [DailyStat(dayStart: date(2026, 5, 29), seconds: 50)]
        XCTAssertEqual(CaffeineLogic.merging(existing, day: date(2026, 5, 30), seconds: 0, calendar: cal), existing)
    }

    func testMergingTrimsToMaxDays() {
        var h: [DailyStat] = []
        for day in 1...40 {
            h = CaffeineLogic.merging(h, day: date(2026, 1, day), seconds: 60, calendar: cal, maxDays: 30)
        }
        XCTAssertEqual(h.count, 30)
        XCTAssertEqual(h.first?.dayStart, cal.startOfDay(for: date(2026, 1, 11)))
    }

    // MARK: - recordingSession

    func testRecordingSessionWithinDay() {
        let h = CaffeineLogic.recordingSession([], from: date(2026, 5, 30, 9), to: date(2026, 5, 30, 10), calendar: cal)
        XCTAssertEqual(h.count, 1)
        XCTAssertEqual(h.first?.seconds, 3600)
    }

    func testRecordingSessionSpanningMidnightSplitsAcrossDays() {
        let h = CaffeineLogic.recordingSession([], from: date(2026, 5, 30, 23, 30), to: date(2026, 5, 31, 0, 30), calendar: cal)
        XCTAssertEqual(h.count, 2)
        XCTAssertEqual(h.first { cal.isDate($0.dayStart, inSameDayAs: date(2026, 5, 30)) }?.seconds, 1800)
        XCTAssertEqual(h.first { cal.isDate($0.dayStart, inSameDayAs: date(2026, 5, 31)) }?.seconds, 1800)
    }

    // MARK: - awakeToday

    func testAwakeTodayHistoryOnly() {
        let h = [DailyStat(dayStart: date(2026, 5, 30), seconds: 100)]
        XCTAssertEqual(CaffeineLogic.awakeToday(history: h, sessionStart: nil, now: date(2026, 5, 30, 12), calendar: cal), 100)
    }

    func testAwakeTodayAddsLiveSession() {
        let h = [DailyStat(dayStart: date(2026, 5, 30), seconds: 100)]
        let now = date(2026, 5, 30, 12, 0)
        let start = now.addingTimeInterval(-30) // 30s ago
        XCTAssertEqual(CaffeineLogic.awakeToday(history: h, sessionStart: start, now: now, calendar: cal), 130)
    }

    func testAwakeTodayOnlyCountsTodaysPortionOfSessionSpanningMidnight() {
        // Session started yesterday 23:30; now is today 00:30. Only today's 30 min counts.
        let now = date(2026, 5, 31, 0, 30)
        let start = date(2026, 5, 30, 23, 30)
        XCTAssertEqual(CaffeineLogic.awakeToday(history: [], sessionStart: start, now: now, calendar: cal), 1800)
    }

    // MARK: - recentDays

    func testRecentDaysCountAndTodayLive() {
        let now = date(2026, 5, 30, 12, 0)
        let result = CaffeineLogic.recentDays(7, asOf: now, todayTotal: 3600, history: [], calendar: cal)
        XCTAssertEqual(result.count, 7)
        XCTAssertEqual(result.last?.dayStart, cal.startOfDay(for: now))
        XCTAssertEqual(result.last?.seconds, 3600)
    }

    func testRecentDaysFillsMissingWithZeroAndUsesHistory() {
        let now = date(2026, 5, 30, 12, 0)
        let history = [DailyStat(dayStart: date(2026, 5, 28), seconds: 1800)]
        let result = CaffeineLogic.recentDays(7, asOf: now, todayTotal: 0, history: history, calendar: cal)
        XCTAssertEqual(result.first { cal.isDate($0.dayStart, inSameDayAs: date(2026, 5, 28)) }?.seconds, 1800)
        XCTAssertEqual(result.first { cal.isDate($0.dayStart, inSameDayAs: date(2026, 5, 29)) }?.seconds, 0)
    }

    // MARK: - manualToggleToast

    func testManualToggleToastTurnedOnIndefinite() {
        let toast = CaffeineLogic.manualToggleToast(wasActive: false, isActive: true, autoOffDate: nil)
        XCTAssertEqual(toast?.title, "Caffeinated on")
        XCTAssertEqual(toast?.body, "Your Mac will stay awake.")
    }

    func testManualToggleToastTurnedOnTimedMentionsAutoOff() {
        let toast = CaffeineLogic.manualToggleToast(wasActive: false, isActive: true, autoOffDate: date(2026, 5, 30, 23, 0))
        XCTAssertEqual(toast?.title, "Caffeinated on")
        XCTAssertEqual(toast?.body.hasPrefix("Awake until"), true)
    }

    func testManualToggleToastTurnedOff() {
        let toast = CaffeineLogic.manualToggleToast(wasActive: true, isActive: false, autoOffDate: nil)
        XCTAssertEqual(toast?.title, "Caffeinated off")
        XCTAssertEqual(toast?.body, "Your Mac can sleep again.")
    }

    func testManualToggleToastNoOpWhenStaysOff() {
        XCTAssertNil(CaffeineLogic.manualToggleToast(wasActive: false, isActive: false, autoOffDate: nil))
    }

    func testManualToggleToastNoOpWhenStaysOn() {
        XCTAssertNil(CaffeineLogic.manualToggleToast(wasActive: true, isActive: true, autoOffDate: nil))
    }

    func testManualToggleToastSilentWhenManualOnVetoed() {
        // Asked to turn on but ended up off (battery veto): the auto-off path owns
        // that notification, so this must stay silent to avoid a duplicate toast.
        XCTAssertNil(CaffeineLogic.manualToggleToast(wasActive: false, isActive: false, autoOffDate: nil))
    }
}
