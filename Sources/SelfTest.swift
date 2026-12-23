import AppKit
import SwiftUI
import IOKit.pwr_mgt

enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { failures += 1 } }
    /// What macOS itself lists as held by this process.
    static func held() -> [String] {
        var out: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&out)
        let all = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] ?? [:]
        return (all[NSNumber(value: getpid())] ?? []).compactMap { $0["AssertType"] as? String }
    }
    static func run() -> Int32 {
        let now = Date(); var s = Settings()
        func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
        print("Deciding")
        check(!decide(Situation(now: now), s).awake, "off by default")
        check(decide(Situation(now: now, manual: .forever), s).awake, "on until turned off")
        check(decide(Situation(now: now, manual: .until(at(1))), s).awake && !decide(Situation(now: now, manual: .until(at(-1))), s).awake, "a timer ends")
        check(decide(Situation(now: now, lastAI: at(-9)), s).awake && !decide(Situation(now: now, lastAI: at(-11)), s).awake, "Claude counts as busy for 10 quiet minutes")
        check(decide(Situation(now: now, lastAI: at(-40), aiHolding: true), s).awake, "a long silent Claude command still counts")
        check(!decide(Situation(now: now, lastAI: at(-61), aiHolding: true), s).awake, "but not for more than an hour")
        check(decide(Situation(now: now, openApp: "Zoom"), s).awake, "a chosen app keeps it awake")
        check(!decide(Situation(now: now, manual: .forever, onBattery: true, percent: 20), s).awake, "stops at the battery limit")
        check(decide(Situation(now: now, manual: .forever, onBattery: false, percent: 5), s).awake, "no battery limit when plugged in")
        s.onlyOnPower = true
        check(!decide(Situation(now: now, manual: .forever, onBattery: true, percent: 90), s).awake, "only when plugged in")
        s = Settings(); s.whileAI = false
        check(!decide(Situation(now: now, lastAI: now), s).awake, "the Claude rule can be switched off")
        check((try? JSONDecoder().decode(Settings.self, from: Data("{}".utf8))) == Settings(), "older settings load")

        print("macOS")
        let h = PowerHold()
        check(held().isEmpty, "nothing held at first")
        h.hold(screen: true, reason: "test"); check(held() == ["PreventUserIdleDisplaySleep"], "screen kept on: \(held())")
        h.hold(screen: false, reason: "test"); check(held() == ["PreventUserIdleSystemSleep"], "only the Mac kept awake: \(held())")
        h.release(); check(held().isEmpty, "let go again")
        let b = Battery.read(); check((0...100).contains(b.percent), "battery \(Int(b.percent))%, on battery: \(b.onBattery)")
        check(Brightness.level != nil, "brightness readable (not changed)")

        print("Dark screen (pretend screen)")
        func keeper() -> (Keeper, () -> Float, (Float) -> Void) {
            var level: Float = 0.6
            let k = Keeper(); k.testing = true; k.readBattery = { (false, 100) }
            k.readScreen = { level }; k.writeScreen = { level = $0 }
            return (k, { level }, { level = $0 })
        }
        var (k, level, turn) = keeper()
        k.goDark(); k.checkScreen()
        check(k.dark && level() == 0 && k.decision.awake, "goes black, stays awake, ticked")
        turn(0.0625); k.checkScreen()
        check(!k.dark && level() == 0.0625, "one press of brightness-up unticks it and leaves your brightness alone")
        if case .until(let t) = k.manual { check(abs(t.timeIntervalSinceNow - Keeper.grace) < 2, "then normal sleep returns after 10 minutes") } else { check(false, "then normal sleep returns after 10 minutes") }
        turn(0); k.checkScreen()
        check(k.dark && k.manual == .forever, "if the screen is dimmed again soon, dark mode resumes")
        turn(0.4); k.checkScreen(); k.checkScreen(now: Date().addingTimeInterval(Keeper.grace + 1)); turn(0); k.checkScreen()
        check(!k.dark, "dimming much later does not bring it back")
        (k, level, turn) = keeper()
        k.goDark(); turn(0.4); k.checkScreen(); k.set(.off); turn(0); k.checkScreen()
        check(!k.dark && k.manual == .off, "turning Awake off cancels it for good")
        (k, level, turn) = keeper()
        k.set(.forever); k.goDark(); turn(0.4); k.checkScreen()
        check(!k.dark && k.manual == .forever, "Keep Awake stays on if it was on before")
        (k, level, turn) = keeper()
        k.settings.screenToo = false; k.set(.forever); check(!k.holdsScreen, "screen may turn off when you choose that")
        k.goDark(); check(k.holdsScreen, "but never in dark mode, or the Mac would lock")
        turn(0.4); k.checkScreen(); check(k.holdsScreen, "nor in the 10 minutes after")
        k.checkScreen(now: Date().addingTimeInterval(Keeper.grace + 1)); check(!k.holdsScreen, "then your choice applies again")
        k.set(.off)
        (k, level, turn) = keeper()
        k.goDark(); k.leaveDark()
        check(!k.dark && level() == 0.6 && k.manual == .off, "turning it off in the menu brings the brightness back")
        (k, level, turn) = keeper(); k.readBattery = { (true, 10) }
        k.goDark()
        check(!k.dark && level() == 0.6, "does not go black on a low battery")
        k.set(.off)

        print("Noticing Claude")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("awake-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let w = AIWatcher(); w.start([dir.path])
        check(w.last == nil, "no sessions, not busy")
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        try? Data("x".utf8).write(to: dir.appendingPathComponent("a.txt")); RunLoop.main.run(until: Date().addingTimeInterval(7))
        check(w.last == nil, "other files are ignored")
        try? Data("x".utf8).write(to: dir.appendingPathComponent("a.jsonl")); RunLoop.main.run(until: Date().addingTimeInterval(7))
        check(w.last != nil, "a session file change is noticed")
        w.stop(); try? FileManager.default.removeItem(at: dir)
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
    static func snapshot(_ file: String) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: SettingsView(keeper: Keeper()).background(Color(nsColor: .windowBackgroundColor)))
        let w = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 480, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host; w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(1))
        guard let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
    }
}
