<p align="center">
  <img src="docs/icon.png" width="120" alt="Caffeinated app icon">
</p>

<h1 align="center">Caffeinated ☕️</h1>

<p align="center">
  A tiny, native macOS menu bar app that keeps your Mac awake —
  a friendlier, modern take on the <code>caffeinate</code> terminal command.
</p>

---

No Electron, no background bloat — just IOKit power assertions and a bit of SwiftUI.
**Left-click** the menu bar icon to start/stop keep-awake; **right-click** (or
control-click) to open the menu. The icon **is** the indicator:

- ○ **empty circle** — your Mac sleeps normally.
- ◉ **blinking dot** — keep-awake is on.

## Features

| Feature | What it does |
|---------|--------------|
| **Master switch** | Keep awake on/off, indefinitely by default. |
| **Shortcut** | A recordable global hotkey (default `⌃⌥⌘C`). Re-bind it from the menu. |
| **Timer** | Auto-off after 15 min / 30 min / 1 / 2 / 4 hours. |
| **Keep display awake** | Off by default — the screen may still sleep while the system stays awake. Turn on to keep the screen lit too. |
| **Bedtime** | If left on, automatically switches off at a set evening time. |
| **On battery** | Auto-off rule: *Never*, *Below 20%*, or *On battery* (the moment you unplug). |
| **While an app runs** | Keep awake while a chosen app is running; release when it quits — robust even for multi-process apps like WhatsApp. |
| **Launch at login** | Start automatically when you log in. |
| **Notifications** | Toast when you turn keep-awake on/off, and when a timer/bedtime/battery rule switches it off. |
| **Stats** | Live "active for" / "switches off in" countdowns, today's total + session count, and a 7-day bar chart of awake time. |

## Install

**Requirements:** macOS 14 (Sonoma) or later, and Xcode / the Swift toolchain to build.

Clone the repo, then from its root:

```bash
./build-app.sh
```

This compiles a release build, generates the app icon, installs
`Caffeinated.app` to `/Applications`, and launches it. Look for the indicator at
the top-right of your menu bar. To quit: right-click to open the menu and choose
**Quit** (or ⌘Q).

For development, `swift run` runs it unbundled — the hotkey and keep-awake work, but
launch-at-login, notifications, and the app icon need the installed bundle.

## How it works

### Keeping awake (no subprocess)

Rather than shelling out to `caffeinate`, the app holds **IOKit power assertions**
directly — promises the OS keeps that it won't sleep. While it's on,
`pmset -g assertions | grep Caffeinated` shows the app holding them by name.

| `caffeinate` flag | IOKit assertion | Held by default? |
|-------------------|-----------------|------------------|
| `-i` | `PreventUserIdleSystemSleep` (no system idle sleep) | always |
| `-s` | `PreventSystemSleep` (no system sleep on AC) | always |
| `-u` | `PreventUserIdleDisplaySleep` (display stays on) | only with "Keep display awake" |

### "While an app runs" (and why it's robust)

Turning **on** is driven by `NSWorkspace`'s launch notification (plus a check at
startup, in case the app is already running). Turning **off** is the subtle part:
multi-process / Electron apps don't reliably post a *terminate* notification — for
example WhatsApp leaves a `ServiceExtension.appex` behind and its quit notification
never arrives. But *querying* `NSWorkspace.runningApplications` still reports the app
as gone. So the app keeps the instant notification **and** polls every 4 seconds as a
reliable backstop, switching off once the app is genuinely no longer running — the
same process-based approach Amphetamine uses.

> **Bedtime note:** turning keep-awake on *after* the configured bedtime schedules the
> auto-off for the *next* day, not immediately — a "did I forget?" safety net.

## Testing

```bash
swift test                 # unit tests for the pure decision logic (CaffeineLogic)
./Tests/e2e/run.sh         # end-to-end: watch TextEdit + Calculator, verify via pmset
./Tests/e2e/run.sh com.apple.TextEdit net.whatsapp.WhatsApp   # test specific apps
```

The e2e script seeds each app as the watched app, relaunches the installed
`Caffeinated.app`, then asserts the real power assertions (`pmset -g assertions`) flip
on at launch and off at quit. It saves and restores your real settings.

## Project structure

```
Package.swift                  # SwiftPM manifest; depends on sindresorhus/KeyboardShortcuts
Info.plist                     # bundle metadata; LSUIElement hides the dock icon
build-app.sh                   # build -> install to /Applications -> launch
Tools/                         # make-icon.swift (app icon), running-apps.swift (debug)
Sources/CaffeinatedKit/        # pure, dependency-free decision logic (unit tested)
Sources/Caffeinated/           # the app: NSStatusItem menu bar UI + system integration
  CaffeinatedApp.swift         #   AppDelegate: status item, click routing, popover
  KeepAwake.swift              #   IOKit power assertions
  PowerMonitor.swift           #   battery / AC power-source watching
  AppWatcher.swift             #   NSWorkspace app launch/quit watching
  Notifier.swift               #   local notifications (toggle + auto-off toasts)
  CaffeineController.swift      #   all state + behaviour (@MainActor @Observable)
  CaffeineMenu.swift           #   the dropdown UI (hosted in the popover)
Tests/CaffeinatedKitTests/     # XCTest unit tests
Tests/e2e/run.sh               # end-to-end test driving real apps
```

## Notes & limitations

- The build uses an **ad-hoc** code signature — fine for your own Mac. To distribute
  it to others you'd want a Developer ID signature and notarization.
- Notifications prompt for permission the first time you enable them.
- App-watching detects a quit within ~4 s (the poll interval), so keep-awake may
  linger a few seconds after the watched app closes.
- Disk idle (`caffeinate -m`) is intentionally omitted — its IOKit constant isn't
  cleanly exposed to Swift and it's meaningless on modern SSDs.

## Acknowledgements

- Global shortcut recording by [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) (Sindre Sorhus).
- Inspired by Caffeine, [Amphetamine](https://apps.apple.com/us/app/amphetamine/id937984704), and the built-in `caffeinate`.

## Roadmap

- Per-weekday bedtime, or a "weekends off" rule.
- Tap a chart bar to see that day's detail (sessions, longest streak).
- Distinct menu bar icons for timed vs indefinite vs app-triggered sessions.

## License

Released under the [MIT License](LICENSE) — free to use, modify, and distribute.
