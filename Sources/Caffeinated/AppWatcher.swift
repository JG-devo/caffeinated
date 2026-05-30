import AppKit

/// Reports when any app launches or quits, identified by bundle ID. This is the
/// fast/instant path for the watcher; the controller pairs it with a periodic
/// `isRunning(bundleID:)` poll, because multi-process / Electron apps don't
/// reliably post `didTerminateApplicationNotification`.
final class AppWatcher {
    private var observers: [NSObjectProtocol] = []

    /// `onEvent(bundleID, launched)` — `launched` is true for a launch,
    /// false for a termination.
    init(onEvent: @escaping @Sendable (String, Bool) -> Void) {
        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, Bool)] = [
            (NSWorkspace.didLaunchApplicationNotification, true),
            (NSWorkspace.didTerminateApplicationNotification, false),
        ]
        var tokens: [NSObjectProtocol] = []
        for (name, launched) in events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                    let bundleID = app.bundleIdentifier
                else { return }
                onEvent(bundleID, launched)
            }
            tokens.append(token)
        }
        observers = tokens
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0) }
    }

    static func isRunning(bundleID: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID }
    }
}
