import AppKit
import SwiftUI
import Combine
import ServiceManagement

let commandName = Notification.Name("local.awake.command")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let keeper = Keeper()
    private var item: NSStatusItem!
    private var window: NSWindow?
    private var bag: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self; item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        keeper.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.redraw() }.store(in: &bag)
        DistributedNotificationCenter.default().addObserver(forName: commandName, object: nil, queue: .main) { [weak self] n in self?.command(n.object as? String ?? "") }
        keeper.start(); redraw()
    }
    func applicationWillTerminate(_ n: Notification) { keeper.quit() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    private func redraw() {
        let on = keeper.decision.awake
        item.button?.image = Glyph.menuImage(keeper.dark ? .dark : on ? .awake : .asleep)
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

    // Left click opens the menu; right click switches on or off at once.
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { keeper.toggle(); return }
        let m = menu(); m.delegate = self
        item.menu = m; item.button?.performClick(nil)
    }
    func menuDidClose(_ menu: NSMenu) { DispatchQueue.main.async { self.item.menu = nil } }

    private func add(_ m: NSMenu, _ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        let i = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        i.target = self; i.representedObject = Block(run); i.state = on ? .on : .off; m.addItem(i)
    }
    private func label(_ m: NSMenu, _ t: String) { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i) }
    @objc private func run(_ i: NSMenuItem) { (i.representedObject as? Block)?.run() }
    private final class Block { let run: () -> Void; init(_ r: @escaping () -> Void) { run = r } }

    func menu() -> NSMenu {
        let m = NSMenu(), k = keeper; m.autoenablesItems = false
        label(m, k.summary)
        for r in k.decision.reasons { label(m, "   " + r) }
        m.addItem(.separator())
        add(m, "Keep Awake", on: k.manual != .off && !k.dark) { k.toggle() }
        let times = NSMenu()
        for (t, min) in [("15 Minutes", 15.0), ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("4 Hours", 240), ("8 Hours", 480)] { add(times, t) { k.keep(minutes: min) } }
        times.addItem(.separator()); add(times, "Other…") { [weak self] in self?.askMinutes() }
        let sub = NSMenuItem(title: "Keep Awake For", action: nil, keyEquivalent: ""); sub.submenu = times; m.addItem(sub)
        add(m, "Dark Screen, Stay Unlocked", on: k.dark) { [weak self] in k.dark ? k.leaveDark() : self?.confirmDark() }
        m.addItem(.separator())
        add(m, "While Claude or Codex Is Working", on: k.settings.whileAI) { k.settings.whileAI.toggle() }
        add(m, "Keep the Screen On Too", on: k.settings.screenToo) { k.settings.screenToo.toggle() }
        m.addItem(.separator())
        add(m, "Settings…") { [weak self] in self?.openSettings() }
        add(m, "Quit Awake") { NSApp.terminate(nil) }
        return m
    }
    private func askMinutes() {
        let a = NSAlert(); a.messageText = "Keep awake for how many minutes?"
        let f = NSTextField(string: "90"); f.frame = NSRect(x: 0, y: 0, width: 80, height: 24); a.accessoryView = f
        a.addButton(withTitle: "Start"); a.addButton(withTitle: "Cancel"); a.window.initialFirstResponder = f
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn, f.doubleValue > 0 { keeper.keep(minutes: min(f.doubleValue, 60 * 24 * 7)) }
    }
    private func confirmDark() {
        if !UserDefaults.standard.bool(forKey: "darkExplained") {
            let a = NSAlert(); a.messageText = "The screen goes black, but the Mac stays unlocked"
            a.informativeText = "Use this when you work on this Mac from your phone. Anyone who can touch it can use it, so only do this where you trust the people around.\n\nTo see again, press the brightness-up key: that also ends dark mode. ⌃⌘Q locks the Mac at any time."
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
case "--snapshot" where args.count > 1: SelfTest.snapshot(args[1]); exit(0)
case "--login-on": do { try SMAppService.mainApp.register() } catch { print(error.localizedDescription) }; print("open at login:", SMAppService.mainApp.status == .enabled ? "on" : "off"); exit(0)
default: break
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
