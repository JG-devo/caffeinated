import CaffeinatedKit
import Charts
import KeyboardShortcuts
import SwiftUI

/// The panel that drops down from the menu bar icon. Each feature is a row with
/// its own control, so everything can be turned on and off here.
struct CaffeineMenu: View {
    let controller: CaffeineController

    @State private var statsExpanded = false

    private let chartDays = 7

    private let timerOptions: [(label: String, minutes: Int)] = [
        ("None", 0), ("15 min", 15), ("30 min", 30),
        ("1 hour", 60), ("2 hours", 120), ("4 hours", 240),
    ]

    private let batteryOptions: [(label: String, rule: BatteryRule)] = [
        ("Never", .never),
        ("Below \(BatteryRule.lowThreshold)%", .belowThreshold),
        ("On battery", .onBattery),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            divider
            shortcutRow
            divider
            timerRow
            divider
            displaySection
            divider
            bedtimeSection
            divider
            batteryRow
            divider
            watchSection
            divider
            launchRow
            divider
            notifyRow
            divider
            statsSection
            divider
            quitRow
        }
        .padding(16)
        .frame(width: 300)
    }

    private var divider: some View { Divider().padding(.vertical, 9) }

    /// A labelled row with a trailing switch — the shape used by most settings.
    private func toggleRow(_ title: String, systemImage: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden().tint(.orange)
        }
    }

    // MARK: - Header (status + master switch)

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: controller.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: 22))
                .foregroundStyle(controller.isActive ? Color.orange : Color.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text("Caffeinated").font(.headline)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Toggle("", isOn: Binding(
                get: { controller.isActive },
                set: { controller.setActive($0) }
            ))
            .toggleStyle(.switch).labelsHidden().tint(.orange)
        }
    }

    // MARK: - Shortcut (recordable hotkey)

    private var shortcutRow: some View {
        HStack {
            Label("Shortcut", systemImage: "command")
            Spacer()
            KeyboardShortcuts.Recorder(for: .toggleCaffeinate)
        }
    }

    // MARK: - Timer

    private var timerRow: some View {
        HStack {
            Label("Timer", systemImage: "timer")
            Spacer()
            Picker("", selection: Binding(
                get: { controller.timerMinutes },
                set: { controller.setTimerMinutes($0) }
            )) {
                ForEach(timerOptions, id: \.minutes) { option in
                    Text(option.label).tag(option.minutes)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    // MARK: - Keep display awake

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 2) {
            toggleRow("Keep display awake", systemImage: "display", isOn: Binding(
                get: { controller.keepDisplayAwake },
                set: { controller.setKeepDisplayAwake($0) }
            ))
            Text(controller.keepDisplayAwake ? "Screen stays on" : "Screen can sleep")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Bedtime

    private var bedtimeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            toggleRow("Bedtime", systemImage: "moon.zzz", isOn: Binding(
                get: { controller.bedtimeEnabled },
                set: { controller.setBedtimeEnabled($0) }
            ))
            HStack {
                Text("Auto-off at").font(.caption).foregroundStyle(.secondary)
                Spacer()
                DatePicker("", selection: bedtimeBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .disabled(!controller.bedtimeEnabled)
            }
        }
    }

    // MARK: - Battery

    private var batteryRow: some View {
        HStack {
            Label("On battery", systemImage: "battery.50percent")
            Spacer()
            Picker("", selection: Binding(
                get: { controller.batteryRule },
                set: { controller.setBatteryRule($0) }
            )) {
                ForEach(batteryOptions, id: \.rule) { option in
                    Text(option.label).tag(option.rule)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    // MARK: - Watch an app

    private var watchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            toggleRow("While an app runs", systemImage: "macwindow", isOn: Binding(
                get: { controller.watchEnabled },
                set: { controller.setWatchEnabled($0) }
            ))
            HStack {
                Text(controller.watchedAppName ?? "No app chosen")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(controller.watchedAppName == nil ? "Choose\u{2026}" : "Change\u{2026}") {
                    controller.chooseWatchedApp()
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Launch at login

    private var launchRow: some View {
        toggleRow("Launch at login", systemImage: "power", isOn: Binding(
            get: { controller.launchAtLogin },
            set: { controller.setLaunchAtLogin($0) }
        ))
    }

    // MARK: - Notifications

    private var notifyRow: some View {
        toggleRow("Notifications", systemImage: "bell", isOn: Binding(
            get: { controller.notificationsEnabled },
            set: { controller.setNotificationsEnabled($0) }
        ))
    }

    // MARK: - Stats (whole row toggles it open)

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { statsExpanded.toggle() }
            } label: {
                HStack {
                    Label("Stats", systemImage: "chart.bar")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(statsExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if statsExpanded { statsContent }
        }
    }

    private var statsContent: some View {
        // Re-renders every second while open for the live countdowns and chart.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    if controller.isActive, let start = controller.sessionStart {
                        statRow("Active for", hms(now.timeIntervalSince(start)))
                    }
                    if let off = controller.autoOffDate {
                        statRow("Switches off in", hms(off.timeIntervalSince(now)))
                    }
                    statRow("Total today", hms(controller.totalAwakeToday(asOf: now)))
                    statRow("Sessions today", "\(controller.sessionsToday(asOf: now))")
                }
                Text("LAST \(chartDays) DAYS")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                historyChart(controller.recentDays(chartDays, asOf: now))
            }
            .padding(.top, 10)
        }
    }

    private func historyChart(_ days: [DailyStat]) -> some View {
        Chart(days) { day in
            BarMark(
                x: .value("Day", day.dayStart, unit: .day),
                y: .value("Hours", day.seconds / 3600)
            )
            .foregroundStyle(Color.orange.gradient)
            .cornerRadius(3)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let hours = value.as(Double.self) {
                        Text("\(Int(hours))h").font(.system(size: 9))
                    }
                }
            }
        }
        .frame(height: 92)
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(.caption, design: .monospaced))
        }
    }

    // MARK: - Quit

    private var quitRow: some View {
        Button {
            NSApp.terminate(nil)
        } label: {
            HStack {
                Label("Quit Caffeinated", systemImage: "xmark.circle")
                Spacer()
                Text("\u{2318}Q").foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("q", modifiers: .command)
    }

    // MARK: - Helpers

    private var statusText: String {
        guard controller.isActive else { return "Sleep allowed" }
        if let off = controller.autoOffDate {
            return "Awake until \(off.formatted(date: .omitted, time: .shortened))"
        }
        return "Awake indefinitely"
    }

    private func hms(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    private var bedtimeBinding: Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.hour = controller.bedtimeHour
                components.minute = controller.bedtimeMinute
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { newDate in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                controller.setBedtime(hour: parts.hour ?? 23, minute: parts.minute ?? 0)
            }
        )
    }
}
