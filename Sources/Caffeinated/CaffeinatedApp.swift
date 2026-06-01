import AppKit
import Observation
import SwiftUI

/// The app shell. This is a menu-bar-only (`LSUIElement` / `.accessory`) app: no
/// main window, no dock icon. Unlike a SwiftUI `MenuBarExtra` — which owns every
/// click and only opens its window — we manage the status item ourselves via
/// `NSStatusItem` so a left-click can toggle keep-awake while a right-click opens
/// the menu. All the wiring lives in `AppDelegate`.
@main
struct CaffeinatedApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The UI is the menu-bar status item (built in AppDelegate), not a SwiftUI
        // scene. `Settings` is just a placeholder Scene to satisfy `App`; it never
        // appears — an accessory app has no app menu to open it from.
        Settings { EmptyView() }
    }
}

/// Owns the app's status item and wires it to `CaffeineController`. Lives entirely
/// on the main actor — all `NSApplicationDelegate` callbacks arrive on the main
/// thread, and the controller is `@MainActor`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = CaffeineController()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory app: no dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusButtonClicked(_:))
            // We need both edges so we can branch on left vs right inside the action.
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        // Host the existing rich SwiftUI menu (switches, pickers, chart, recorder)
        // in a transient popover — it dismisses itself when you click away.
        popover.behavior = .transient
        let hosting = NSHostingController(rootView: CaffeineMenu(controller: controller))
        // Keep the popover sized to the SwiftUI content so it grows/shrinks when
        // the Stats section expands and collapses.
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        renderIcon() // initial image + start tracking observable state
    }

    // MARK: - Click handling

    /// Left-click toggles keep-awake (with a toast); right-click — and the
    /// conventional control-click — opens the menu.
    @objc private func statusButtonClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let opensMenu = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)

        if opensMenu {
            togglePopover(sender)
        } else {
            if popover.isShown { popover.performClose(nil) }
            controller.toggle()
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        // Activate so the date picker / shortcut recorder can take keyboard focus.
        NSApp.activate()
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: - Menu bar indicator

    /// Mirrors the controller's observable state into the status item image:
    /// an empty circle when off; a dot-in-circle that blinks once a second while
    /// keeping the Mac awake. `withObservationTracking` fires `onChange` the next
    /// time either property mutates, where we re-arm and re-render.
    private func renderIcon() {
        let symbol = withObservationTracking {
            guard controller.isActive else { return "circle" }
            return controller.blinkVisible ? "smallcircle.filled.circle" : "circle"
        } onChange: { [weak self] in
            Task { @MainActor in self?.renderIcon() }
        }

        // A fixed point size keeps the glyph from visually jumping between the two
        // symbols as it blinks; isTemplate lets it adapt to the menu bar appearance.
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Caffeinated")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        statusItem?.button?.image = image
    }
}
