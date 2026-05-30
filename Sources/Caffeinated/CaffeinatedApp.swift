import SwiftUI

/// The app shell. A `MenuBarExtra` is a SwiftUI scene that lives entirely in the
/// macOS menu bar (top-right icons) — there's no main window and no dock icon.
@main
struct CaffeinatedApp: App {
    // Lets us tweak NSApplication at launch (hide the dock icon).
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // The single source of truth. @State owns it; @Observable makes views update.
    @State private var controller = CaffeineController()

    var body: some Scene {
        MenuBarExtra {
            CaffeineMenu(controller: controller)
        } label: {
            Image(systemName: menuBarSymbol)
        }
        // `.window` lets us render real SwiftUI (switches, pickers, stats) in
        // the dropdown instead of a plain system menu.
        .menuBarExtraStyle(.window)
    }

    /// Menu bar indicator: an empty circle when off; a dot-in-circle that blinks
    /// once a second when keeping the Mac awake.
    private var menuBarSymbol: String {
        guard controller.isActive else { return "circle" }
        return controller.blinkVisible ? "smallcircle.filled.circle" : "circle"
    }
}

/// Minimal delegate whose only job is to make this an "accessory" app:
/// no dock icon, no app menu — it lives purely in the menu bar.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
