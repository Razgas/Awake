import AppKit
import SwiftUI

/// The panel under the menu bar icon. macOS does not always make a menu bar app active when its panel opens, and then the
/// panel is never told about clicks elsewhere and stays open. So this watches for them itself. No permission is needed.
@MainActor final class Popup: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private var watcher: Any?, closed = Date.distantPast
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    var isShown: Bool { popover.isShown }
    var isWatching: Bool { watcher != nil }

    override init() { super.init(); popover.behavior = .transient; popover.delegate = self }

    /// Opens the panel, or closes it if it is open.
    func toggle<V: View>(under button: NSView?, _ content: @autoclosure () -> V) {
        if popover.isShown { close(); return }
        // The press on the icon may itself have closed the panel a moment ago; opening it again would look like nothing happened.
        if Date().timeIntervalSince(closed) < 0.3 { return }
        guard let button else { return }
        let host = NSHostingController(rootView: content())
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
        watch()
    }
    func close() { popover.performClose(nil); if popover.isShown { popover.close() } }

    func watch() {
        unwatch()
        // Only clicks in other apps arrive here, never those inside the panel or its menus.
        watcher = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        func on(_ c: NotificationCenter, _ n: Notification.Name) { observers.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } })) }
        on(.default, NSApplication.didResignActiveNotification)
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
    }
    func unwatch() {
        if let watcher { NSEvent.removeMonitor(watcher) }; watcher = nil
        observers.forEach { $0.0.removeObserver($0.1) }; observers = []
    }
    func popoverDidClose(_ n: Notification) { closed = Date(); unwatch(); popover.contentViewController = nil }
}
