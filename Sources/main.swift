import AppKit
import SwiftUI
import Combine
import ServiceManagement

let commandName = Notification.Name("local.awake.command")

final class AppDelegate: NSObject, NSApplicationDelegate {
    let keeper = Keeper()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?
    private var bag: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self; item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        keeper.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.redraw() }.store(in: &bag)
        DistributedNotificationCenter.default().addObserver(forName: commandName, object: nil, queue: .main) { [weak self] n in self?.command(n.object as? String ?? "") }
        keeper.ticked = { [weak self] in self?.redraw() }
        keeper.start(); redraw()
    }
    func applicationWillTerminate(_ n: Notification) { keeper.quit() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    private func redraw() {
        let on = keeper.decision.awake
        item.button?.image = Glyph.menuImage(keeper.face)
        let time = keeper.settings.showTime ? keeper.timeLeft : nil
        item.button?.title = time.map { " " + $0 } ?? ""
        item.button?.imagePosition = time == nil ? .imageOnly : .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.setAccessibilityLabel(on ? "Awake is on" : "Awake is off")
        item.button?.toolTip = keeper.summary
    }
    private func command(_ c: String) {
        let w = c.split(separator: " ")
        switch w.first {
        case "on": if w.count > 1, let m = Double(w[1]), m > 0, m <= 60 * 24 * 7 { keeper.keep(minutes: m) } else if w.count == 1 { keeper.set(.forever) }
        case "off": if keeper.dark { keeper.leaveDark() } else { keeper.set(.off) }
        default: break
        }
    }

    // Left click opens the panel; right click switches on or off at once.
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { keeper.toggle(); return }
        if popover.isShown { popover.performClose(nil); return }
        keeper.update()
        let host = NSHostingController(rootView: PanelView(keeper: keeper,
            goDark: { [weak self] in self?.popover.performClose(nil); self?.confirmDark() },
            openSettings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() },
            quit: { NSApp.terminate(nil) }))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        NSApp.activate(ignoringOtherApps: true)
        if let b = item.button { popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func confirmDark() {
        if !UserDefaults.standard.bool(forKey: "darkExplained") {
            let a = NSAlert(); a.messageText = "The screen goes black, but the Mac stays unlocked"
            a.informativeText = "Use this when you work on this Mac from your phone. Anyone who can touch it can use it, so only do this where you trust the people around.\n\nTo see again, press a key or touch the trackpad. Clicks and keys from Claude or other software leave it dark. ⌃⌘Q locks the Mac at any time."
            a.addButton(withTitle: "Go Dark"); a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(true, forKey: "darkExplained")
        }
        keeper.goDark()
    }
    func openSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(keeper: keeper)))
            w.title = "Awake"; w.styleMask = [.titled, .closable, .miniaturizable]; w.isReleasedWhenClosed = false; w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "on", "off", "status":
    let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "local.awake").isEmpty
    guard running else { print("Awake is not running"); exit(1) }
    if args[0] != "status" {
        if args.count > 1, Double(args[1]) == nil { print("usage: Awake on [minutes] | off | status"); exit(2) }
        DistributedNotificationCenter.default().postNotificationName(commandName, object: args.prefix(2).joined(separator: " "), userInfo: nil, deliverImmediately: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
    }
    print((try? String(contentsOf: Keeper.folder.appendingPathComponent("status.txt"), encoding: .utf8)) ?? "unknown", terminator: "")
    exit(0)
case "--selftest": exit(SelfTest.run())
case "--hands": SelfTest.hands(3); exit(0)
case "--panels" where args.count > 1: SelfTest.panels(args[1]); exit(0)
case "--snapshot" where args.count > 1: SelfTest.snapshot(args[1]); exit(0)
case "--login-on": do { try SMAppService.mainApp.register() } catch { print(error.localizedDescription) }; print("open at login:", SMAppService.mainApp.status == .enabled ? "on" : "off"); exit(0)
default: break
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
