import AppKit
import CaffeinatedKit
import Foundation
import KeyboardShortcuts
import Observation
import ServiceManagement

extension KeyboardShortcuts.Name {
    /// The global toggle shortcut. Default is Control-Option-Command-C; the user
    /// can re-record it from the menu.
    static let toggleCaffeinate = Self(
        "toggleCaffeinate",
        default: .init(.c, modifiers: [.control, .option, .command])
    )
}

/// Owns all state and behaviour for the app. The actual decisions live in
/// `CaffeineLogic` (pure, unit-tested); this class wires them to the system.
@MainActor
@Observable
final class CaffeineController {
    // MARK: - State read by the UI

    private(set) var isActive = false
    private(set) var autoOffDate: Date?
    private(set) var timerMinutes: Int
    private(set) var bedtimeEnabled: Bool
    private(set) var bedtimeHour: Int
    private(set) var bedtimeMinute: Int
    private(set) var launchAtLogin: Bool
    private(set) var keepDisplayAwake: Bool
    /// Master notifications switch: gates both auto-off toasts and the on/off
    /// toasts posted when keep-awake is toggled manually (e.g. clicking the icon).
    private(set) var notificationsEnabled: Bool
    private(set) var batteryRule: BatteryRule
    private(set) var watchEnabled: Bool
    private(set) var watchedBundleID: String?
    private(set) var watchedAppName: String?

    /// Drives the blinking dot in the menu bar while active.
    private(set) var blinkVisible = true

    // Stats
    private(set) var sessionStart: Date?
    private(set) var activationsToday: Int
    /// Per-day awake totals, accumulated additively, oldest first.
    private(set) var history: [DailyStat]

    // MARK: - Private

    @ObservationIgnored private let keepAwake = KeepAwake()
    @ObservationIgnored private var autoOffTimer: Timer?
    @ObservationIgnored private var blinkTimer: Timer?
    @ObservationIgnored private var watchPollTimer: Timer?
    @ObservationIgnored private var powerMonitor: PowerMonitor?
    @ObservationIgnored private var appWatcher: AppWatcher?
    /// True while the current session was started by the watcher (vs manually),
    /// so the poll only switches off sessions it started.
    @ObservationIgnored private var activatedByWatch = false
    /// True when the user (or an auto-off rule) switched keep-awake off while the
    /// watched app is still running, so the poll shouldn't re-activate it until
    /// the app relaunches.
    @ObservationIgnored private var watchManuallyPaused = false
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var activationsDay: Date

    private enum Keys {
        static let timerMinutes = "timerMinutes"
        static let bedtimeEnabled = "bedtimeEnabled"
        static let bedtimeHour = "bedtimeHour"
        static let bedtimeMinute = "bedtimeMinute"
        static let bedtimeSet = "bedtimeSet"
        static let keepDisplayAwake = "keepDisplayAwake"
        static let notifyOnAutoOff = "notifyOnAutoOff"
        static let batteryRule = "batteryRule"
        static let watchEnabled = "watchEnabled"
        static let watchedBundleID = "watchedBundleID"
        static let watchedAppName = "watchedAppName"
        static let activationsDay = "activationsDay"
        static let activationsToday = "activationsToday"
        static let history = "history"
    }

    init() {
        timerMinutes = defaults.integer(forKey: Keys.timerMinutes)
        bedtimeEnabled = defaults.bool(forKey: Keys.bedtimeEnabled)
        if defaults.bool(forKey: Keys.bedtimeSet) {
            bedtimeHour = defaults.integer(forKey: Keys.bedtimeHour)
            bedtimeMinute = defaults.integer(forKey: Keys.bedtimeMinute)
        } else {
            bedtimeHour = 23 // 11:00 PM default
            bedtimeMinute = 0
        }
        keepDisplayAwake = defaults.bool(forKey: Keys.keepDisplayAwake)
        notificationsEnabled = defaults.bool(forKey: Keys.notifyOnAutoOff)
        batteryRule = BatteryRule(rawValue: defaults.integer(forKey: Keys.batteryRule)) ?? .never
        watchEnabled = defaults.bool(forKey: Keys.watchEnabled)
        watchedBundleID = defaults.string(forKey: Keys.watchedBundleID)
        watchedAppName = defaults.string(forKey: Keys.watchedAppName)
        launchAtLogin = (SMAppService.mainApp.status == .enabled)

        if let data = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([DailyStat].self, from: data) {
            history = CaffeineLogic.sanitized(decoded)
        } else {
            history = []
        }

        // Session count resets each calendar day.
        let savedDay: Date? = defaults.object(forKey: Keys.activationsDay) != nil
            ? Date(timeIntervalSinceReferenceDate: defaults.double(forKey: Keys.activationsDay))
            : nil
        activationsDay = savedDay ?? Calendar.current.startOfDay(for: Date())
        activationsToday = CaffeineLogic.activationsToday(
            savedDay: savedDay,
            savedCount: defaults.integer(forKey: Keys.activationsToday),
            now: Date()
        )

        // Global toggle hotkey.
        KeyboardShortcuts.onKeyUp(for: .toggleCaffeinate) { [weak self] in
            self?.toggle()
        }

        // Monitors.
        powerMonitor = PowerMonitor { [weak self] in
            Task { @MainActor in self?.evaluateBattery() }
        }
        appWatcher = AppWatcher { [weak self] bundleID, launched in
            Task { @MainActor in self?.handleApp(bundleID: bundleID, launched: launched) }
        }

        // Fold the in-progress session into stats on quit (assertions are also
        // released by KeepAwake.deinit as a backstop).
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // queue: .main guarantees this runs on the main thread, so
            // assumeIsolated is valid (and runs synchronously before exit).
            MainActor.assumeIsolated { self?.deactivate() }
        }

        if notificationsEnabled { Notifier.requestAuthorization() }
        if watchEnabled {
            reconcileWatch() // honour "while app running" at launch
            startWatchPolling()
        }
    }

    // MARK: - Master on/off

    func setActive(_ shouldBeActive: Bool) {
        let wasActive = isActive
        let appRunning = watchedAppIsRunning()
        var assertionRefused = false
        if shouldBeActive {
            watchManuallyPaused = false
            assertionRefused = !activate()
            // A manual-on while the watched app is running behaves like a
            // watch-driven session, so quitting the app still switches it off.
            activatedByWatch = isActive && appRunning
        } else {
            if appRunning { watchManuallyPaused = true } // a deliberate pause while it runs
            activatedByWatch = false
            deactivate()
        }
        notifyManualToggle(wasActive: wasActive, assertionRefused: assertionRefused)
    }

    /// Toasts the result of a user-initiated toggle (icon click, header switch,
    /// or hotkey). Gated on `notificationsEnabled`. The on/off decision is the pure
    /// `CaffeineLogic.manualToggleToast` (unit-tested, and silent for a no-op or a
    /// battery-vetoed manual-on — `autoOff` owns that toast). The one case the pure
    /// helper can't see is IOKit flatly refusing the assertion: that leaves us off
    /// with nothing posted, so surface it here rather than failing silently.
    private func notifyManualToggle(wasActive: Bool, assertionRefused: Bool) {
        guard notificationsEnabled else { return }
        if assertionRefused {
            Notifier.post(title: "Couldn't keep your Mac awake",
                          body: "macOS declined the keep-awake request.")
            return
        }
        if let toast = CaffeineLogic.manualToggleToast(wasActive: wasActive, isActive: isActive, autoOffDate: autoOffDate) {
            Notifier.post(title: toast.title, body: toast.body)
        }
    }

    func toggle() { setActive(!isActive) }

    /// Returns whether the IOKit assertion was successfully held — `false` only
    /// when IOKit refused outright (distinct from a battery rule vetoing it after,
    /// which still counts as held). Lets `setActive` surface a silent IOKit failure.
    @discardableResult
    private func activate() -> Bool {
        guard !isActive else { return true }
        keepAwake.start(keepDisplayAwake: keepDisplayAwake)
        guard keepAwake.isHeld else { return false } // IOKit refused — stay off
        isActive = true
        evaluateBattery() // may immediately switch off (e.g. on battery)
        guard isActive else { return true } // vetoed after being held; autoOff owns the toast
        sessionStart = Date()
        startBlinking()
        rescheduleAutoOff()
        rollActivationsDayIfNeeded()
        activationsToday += 1
        persistActivations()
        return true
    }

    private func deactivate() {
        keepAwake.stop()
        if let start = sessionStart {
            history = CaffeineLogic.recordingSession(history, from: start, to: Date())
            persistHistory()
        }
        sessionStart = nil
        isActive = false
        autoOffDate = nil
        autoOffTimer?.invalidate()
        autoOffTimer = nil
        stopBlinking()
    }

    private func autoOff(reason: String) {
        guard isActive else { return }
        // If the watched app is still running, an automatic off should stick
        // until the app relaunches rather than being re-asserted by the poll.
        if watchedAppIsRunning() { watchManuallyPaused = true }
        activatedByWatch = false
        deactivate()
        if notificationsEnabled {
            Notifier.post(title: "Caffeinated switched off", body: reason)
        }
    }

    // MARK: - Keep display awake

    func setKeepDisplayAwake(_ enabled: Bool) {
        keepDisplayAwake = enabled
        defaults.set(enabled, forKey: Keys.keepDisplayAwake)
        if isActive {
            keepAwake.stop()
            keepAwake.start(keepDisplayAwake: enabled)
        }
    }

    // MARK: - Timer

    func setTimerMinutes(_ minutes: Int) {
        timerMinutes = minutes
        defaults.set(minutes, forKey: Keys.timerMinutes)
        if isActive { rescheduleAutoOff() }
    }

    // MARK: - Bedtime

    func setBedtimeEnabled(_ enabled: Bool) {
        bedtimeEnabled = enabled
        defaults.set(enabled, forKey: Keys.bedtimeEnabled)
        if isActive { rescheduleAutoOff() }
    }

    func setBedtime(hour: Int, minute: Int) {
        bedtimeHour = hour
        bedtimeMinute = minute
        defaults.set(hour, forKey: Keys.bedtimeHour)
        defaults.set(minute, forKey: Keys.bedtimeMinute)
        defaults.set(true, forKey: Keys.bedtimeSet)
        if isActive { rescheduleAutoOff() }
    }

    // MARK: - Battery rule

    func setBatteryRule(_ rule: BatteryRule) {
        batteryRule = rule
        defaults.set(rule.rawValue, forKey: Keys.batteryRule)
        if isActive { evaluateBattery() }
    }

    private func evaluateBattery() {
        guard isActive else { return }
        let state = PowerMonitor.currentState()
        guard CaffeineLogic.batteryShouldTurnOff(rule: batteryRule, onBattery: state.onBattery, percent: state.percent),
              let reason = CaffeineLogic.batteryOffReason(rule: batteryRule, percent: state.percent)
        else { return }
        autoOff(reason: reason)
    }

    // MARK: - Watch an app

    func setWatchEnabled(_ enabled: Bool) {
        watchEnabled = enabled
        defaults.set(enabled, forKey: Keys.watchEnabled)
        watchManuallyPaused = false
        if enabled {
            reconcileWatch()
            startWatchPolling()
        } else {
            stopWatchPolling()
        }
    }

    func chooseWatchedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let displayName = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            let alert = NSAlert()
            alert.messageText = "Couldn't read that app"
            alert.informativeText = "“\(displayName)” has no readable bundle identifier, so it can't be watched. Try picking an app from /Applications."
            alert.runModal()
            return
        }
        watchedBundleID = bundleID
        watchedAppName = displayName
        defaults.set(bundleID, forKey: Keys.watchedBundleID)
        defaults.set(displayName, forKey: Keys.watchedAppName)
        watchManuallyPaused = false
        reconcileWatch()
    }

    /// React to the watched app launching or quitting (instant path).
    private func handleApp(bundleID: String, launched: Bool) {
        guard watchEnabled, bundleID == watchedBundleID else { return }
        if launched { watchManuallyPaused = false } // a fresh launch clears a pause
        reconcileWatch()
    }

    private func watchedAppIsRunning() -> Bool {
        guard watchEnabled, let bundleID = watchedBundleID else { return false }
        return AppWatcher.isRunning(bundleID: bundleID)
    }

    /// Single source of truth for the watcher, driven by both the launch/quit
    /// notifications and the 4 s poll so it self-heals from missed events. The
    /// decision is the pure `CaffeineLogic.reconcileWatch`; this just applies it.
    private func reconcileWatch() {
        guard watchEnabled, watchedBundleID != nil else { return }
        let decision = CaffeineLogic.reconcileWatch(
            watchEnabled: watchEnabled,
            appRunning: watchedAppIsRunning(),
            isActive: isActive,
            activatedByWatch: activatedByWatch,
            manuallyPaused: watchManuallyPaused
        )
        switch decision.action {
        case .activate:
            activate()
            activatedByWatch = isActive // false if a battery rule vetoed it
            if isActive { watchManuallyPaused = false }
        case .deactivate:
            autoOff(reason: "\(watchedAppName ?? "The watched app") quit.")
        case .none:
            activatedByWatch = decision.activatedByWatch
            watchManuallyPaused = decision.manuallyPaused
        }
    }

    private func startWatchPolling() {
        watchPollTimer?.invalidate()
        watchPollTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reconcileWatch() }
        }
    }

    private func stopWatchPolling() {
        watchPollTimer?.invalidate()
        watchPollTimer = nil
    }

    // MARK: - Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    // MARK: - Notifications

    func setNotificationsEnabled(_ enabled: Bool) {
        notificationsEnabled = enabled
        defaults.set(enabled, forKey: Keys.notifyOnAutoOff)
        if enabled { Notifier.requestAuthorization() }
    }

    // MARK: - Stats

    func totalAwakeToday(asOf now: Date) -> TimeInterval {
        CaffeineLogic.awakeToday(history: history, sessionStart: sessionStart, now: now)
    }

    /// Session count for `now`'s day — rolls to 0 at midnight even if the app
    /// hasn't re-activated since.
    func sessionsToday(asOf now: Date) -> Int {
        CaffeineLogic.activationsToday(savedDay: activationsDay, savedCount: activationsToday, now: now)
    }

    func recentDays(_ count: Int, asOf now: Date) -> [DailyStat] {
        CaffeineLogic.recentDays(count, asOf: now, todayTotal: totalAwakeToday(asOf: now), history: history)
    }

    private func rollActivationsDayIfNeeded() {
        let today = Calendar.current.startOfDay(for: Date())
        if !Calendar.current.isDate(activationsDay, inSameDayAs: today) {
            activationsDay = today
            activationsToday = 0
        }
    }

    private func persistActivations() {
        defaults.set(activationsDay.timeIntervalSinceReferenceDate, forKey: Keys.activationsDay)
        defaults.set(activationsToday, forKey: Keys.activationsToday)
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Keys.history)
        }
    }

    // MARK: - Blinking indicator

    private func startBlinking() {
        blinkVisible = true
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.blinkVisible.toggle() }
        }
    }

    private func stopBlinking() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        blinkVisible = true
    }

    // MARK: - Auto-off scheduling

    private func rescheduleAutoOff() {
        autoOffTimer?.invalidate()
        autoOffTimer = nil
        autoOffDate = nil
        guard isActive else { return }

        let fireDate = CaffeineLogic.autoOffDate(
            timerMinutes: timerMinutes,
            bedtimeEnabled: bedtimeEnabled,
            bedtimeHour: bedtimeHour,
            bedtimeMinute: bedtimeMinute,
            now: Date()
        )
        guard let fireDate else { return } // indefinite

        autoOffDate = fireDate
        let interval = max(1, fireDate.timeIntervalSinceNow)
        autoOffTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.autoOff(reason: "Your sleep timer ended.") }
        }
    }
}
