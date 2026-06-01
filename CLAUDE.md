# Caffeinated — project guide

Native macOS menu bar app that keeps the Mac awake via **IOKit power assertions**
(no `caffeinate` subprocess). Features: timer, bedtime, battery rules, "keep awake
while an app runs", recordable global hotkey, launch-at-login, notifications, and a
stats history chart. AppKit `NSStatusItem` + SwiftUI menu, Swift 6.

## Layout

- `Sources/CaffeinatedKit/` — pure, dependency-free decision logic (no AppKit), unit tested.
  `CaffeineLogic` (watch/battery/bedtime/stats/toggle-toast decisions), `BatteryRule`, `DailyStat`.
- `Sources/Caffeinated/` — the app. `CaffeinatedApp`/`AppDelegate` (owns the
  `NSStatusItem` + `NSPopover`, routes clicks), `CaffeineController` (`@MainActor
  @Observable`, all state + wiring) plus engines: `KeepAwake` (IOKit), `PowerMonitor`
  (battery, IOKit.ps), `AppWatcher` (NSWorkspace), `Notifier` (UserNotifications), and
  `CaffeineMenu` (the dropdown UI).
- `Tests/CaffeinatedKitTests/` — XCTest over `CaffeineLogic`.
- `Tests/e2e/run.sh` — drives real apps, asserts behaviour via `pmset`.
- `Tools/` — `make-icon.swift` (generates AppIcon.icns), `running-apps.swift` (debug).

## Commands

- Build: `swift build` · Run (dev, unbundled): `swift run` · Unit tests: `swift test`
- E2E: `./Tests/e2e/run.sh [bundleID ...]`
- Deploy (canonical): `./build-app.sh` — release build → install to `/Applications` → launch.
  Always run from the installed bundle; `swift run` lacks login-item/icon/notifications.

## Conventions

- Swift 6 strict concurrency. The controller is `@MainActor`; `Timer`/C/notification
  callbacks hop back with `Task { @MainActor in … }`.
- Keep decisions in `CaffeineLogic` (pure) so they're testable without the system.
- The menu bar item is a hand-managed `NSStatusItem` (not `MenuBarExtra`, which can't
  tell left- from right-click). `AppDelegate.statusButtonClicked` branches on
  `NSApp.currentEvent`: left-click → `controller.toggle()`; right/control-click →
  the `NSPopover` hosting `CaffeineMenu` (which keeps the real controls — switches,
  pickers, chart). The icon mirrors `isActive`/`blinkVisible` via `withObservationTracking`.
- Bundle id `app.caffeinated`; settings persist in `UserDefaults` (the notifications
  setting still uses the legacy `notifyOnAutoOff` key for back-compat).

## Debugging (commands used while building this)

- Power assertions held: `pmset -g assertions | grep Caffeinated`
- App process running? `pgrep -lf "Caffeinated.app/Contents/MacOS/Caffeinated"`
- Persisted settings: `defaults read app.caffeinated`
- A watched app's processes: `ps -axo pid,ppid,comm | grep -i <app>`
- Is an app running (Apple Events): `osascript -e 'application id "BID" is running'`
- NSWorkspace's view (what AppWatcher sees): `swift Tools/running-apps.swift <filter>`
- Preview the icon: `sips -s format png AppIcon.icns --out /tmp/i.png -Z 256`

## Gotchas (learned the hard way)

- The watcher is bidirectional: launch/quit `NSWorkspace` notifications AND a 4 s
  `runningApplications` poll both drive `reconcileWatch`, so it self-heals from any
  missed event. The poll is essential because multi-process / Electron apps (e.g.
  WhatsApp leaves a `ServiceExtension.appex`) don't reliably post
  `didTerminateApplicationNotification` on quit.
- The earlier "launch not detected" e2e symptom was the `pipefail`+`grep -q` bug
  below (a false negative in the test), NOT a real miss — background (`open -gj`)
  launches were observed to turn on in ~1 s, faster than the poll, so `didLaunch`
  does fire for them.
- In shell tests, `set -o pipefail` + `grep -q` SIGPIPEs `pmset` and reports a false
  failure; count matches (`grep -c`) instead and don't use `pipefail`.
- Launch-at-login (`SMAppService`) needs the bundled app in a stable path
  (`/Applications`); it won't stick from `swift run`.
- IOKit disk-idle (`caffeinate -m`) isn't cleanly exposed to Swift — intentionally omitted.
