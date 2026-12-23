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

        print("Time left")
        check(Keeper.short(29.2 * 60) == "30m" && Keeper.short(65 * 60) == "1h 05m" && Keeper.short(20) == "1m", "short times read well")
        let t = Keeper(); t.testing = true; t.readBattery = { (false, 100) }
        t.keep(minutes: 30); check(t.chosen == 30 && t.timeLeft == "30m", "30 minutes is marked and counted")
        t.extend(minutes: 15); check(t.chosen == nil && t.timeLeft == "45m", "adding 15 minutes makes it 45")
        t.set(.forever); check(t.chosen == nil && t.timeLeft == nil, "no countdown without an end")
        t.set(.off); check(t.manual == .off, "stop")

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
            k.settings = Settings(); k.readHands = { [1: 0] }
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
        k.set(.forever); k.goDark(); k.checkScreen(); turn(0.4); k.checkScreen()
        check(!k.dark && k.manual == .forever, "Keep Awake stays on if it was on before")
        (k, level, turn) = keeper()
        k.settings.screenToo = false; k.set(.forever); check(k.holdsScreen, "a time you pick always keeps the screen on")
        k.set(.off); k.goDark(); check(k.holdsScreen, "so does dark mode, or the Mac would lock")
        turn(0.4); k.checkScreen(); check(k.holdsScreen, "nor in the 10 minutes after")
        k.checkScreen(now: Date().addingTimeInterval(Keeper.grace + 1)); k.set(.off); check(!k.holdsScreen, "then it lets go")
        k.set(.off)
        (k, level, turn) = keeper()
        k.goDark(); k.leaveDark()
        check(!k.dark && level() == 0.6 && k.manual == .off, "turning it off in the menu brings the brightness back")
        (k, level, turn) = keeper(); k.readBattery = { (true, 10) }
        k.goDark()
        check(!k.dark && level() == 0.6, "does not go black on a low battery")
        k.set(.off)

        print("Your hand or software")
        check(!Hands.marks().isEmpty, "keyboard and trackpad found: \(Hands.marks().count)")
        Contacts.shared.start(); check(Contacts.shared.deviceCount > 0, "touch surfaces found: \(Contacts.shared.deviceCount)")
        let m0 = Hands.marks(), at0 = CGEvent(source: nil)?.location ?? .zero
        for _ in 0..<5 { CGWarpMouseCursorPosition(at0) }
        let keys = m0.keys.sorted(), m1 = Hands.marks()
        check(keys == m1.keys.sorted(), "same devices both times")
        Contacts.shared.stop()
        check(!Hands.touched([1: 5], [1: 5, 2: 9]) && !Hands.touched([1: 5, 2: 1], [1: 5]) && Hands.touched([1: 5], [1: 6]), "only a change on a known device counts")
        var mark: UInt64 = 1
        (k, level, turn) = keeper(); k.readHands = { [1: mark] }
        let s0 = Date()
        k.goDark(); mark = 2; k.checkScreen(now: s0.addingTimeInterval(0.5))
        check(k.dark, "the hand that chose Go dark does not end it")
        /// Plays 12 seconds with a pretend hand and a screen that reports late; returns when it lit up.
        func play(lag: Double, _ hand: @escaping (Double) -> UInt64) -> (at: Double?, level: Float) {
            var goal: Float = 0.6, shown: Float = 0.6, setAt = -10.0, t = 0.0, at: Double?
            let q = Keeper(), t0 = Date(); q.testing = true; q.settings = Settings(); q.readBattery = { (false, 100) }
            q.writeScreen = { goal = $0; setAt = t }; q.readScreen = { if t - setAt >= lag { shown = goal }; return shown }; q.readHands = { [1: hand(t)] }
            q.goDark()
            while t < 12 { t += 0.4; q.checkScreen(now: t0.addingTimeInterval(t)); if !q.dark, at == nil { at = t } }
            let end = goal          // before cleaning up, which lights the screen again
            q.set(.off); return (at, end)
        }
        for lag in [0, 0.6, 1.8] {
            let moving = play(lag: lag) { UInt64($0 / 0.1) }, later = play(lag: lag) { $0 < 5 ? 0 : UInt64($0 / 0.1) }, never = play(lag: lag) { _ in 0 }
            check((moving.at ?? 99) <= 3.7 && moving.level == 0.6, "a hand that never stops moving lights it up (screen \(lag) s late)")
            check((later.at ?? 99) <= 5.7 && (later.at ?? 0) >= 5 && later.level == 0.6, "a touch after 5 seconds lights it up")
            check(never.at == nil && never.level == 0, "no touch: stays black")
        }
        k.checkScreen(now: s0.addingTimeInterval(3)); k.checkScreen(now: s0.addingTimeInterval(60))
        check(k.dark && level() == 0, "stays dark while only software is active")
        mark = 3; k.checkScreen(now: s0.addingTimeInterval(61))
        check(!k.dark && level() == 0.6 && k.manual == .off, "a real touch brings back your brightness and settings")
        (k, level, turn) = keeper(); k.readHands = { [1: mark] }; k.settings.wakeByHand = false
        k.goDark(); k.checkScreen(now: s0.addingTimeInterval(3)); mark = 9; k.checkScreen(now: s0.addingTimeInterval(4))
        check(k.dark, "can be switched off in Settings"); k.set(.off)
        (k, level, turn) = keeper(); k.readHands = { [1: mark] }
        k.goDark(); k.checkScreen(now: s0.addingTimeInterval(3)); turn(0.4); k.checkScreen(now: s0.addingTimeInterval(4))
        mark = 10; k.checkScreen(now: s0.addingTimeInterval(5)); turn(0); k.checkScreen(now: s0.addingTimeInterval(6))
        check(!k.dark && k.manual == .off, "a touch while Claude is looking also means you are back")

        print("Your own time")
        for (text, want) in [("48", 48.0), ("90m", 90), ("2h", 120), ("1h 30m", 90), ("1h30", 90), ("1:30", 90), ("0:45", 45)] { check(minutes(from: text) == want, "\(text) is \(Int(want)) minutes") }
        for bad in ["", "0", "-5", "abc", "1:2:3", "99999", "h", "nan"] { check(minutes(from: bad) == nil, "“\(bad)” is refused") }

        print("Panel")
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            let p = Popup(); p.watch(); check(p.isWatching, "it can watch for clicks elsewhere without a permission")
            p.popoverDidClose(Notification(name: NSPopover.didCloseNotification)); check(!p.isWatching, "and stops when the panel is closed")
        }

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
    /// The real timer and the real keyboard and trackpad, with a pretend screen: your screen never changes.
    static func hands(_ rounds: Int) {
        for i in 1...rounds {
            var level: Float = 0.6
            let k = Keeper(); k.testing = true; k.reallyWatch = true; k.settings = Settings(); k.readBattery = { (false, 100) }
            k.readScreen = { level }; k.writeScreen = { level = $0 }
            k.goDark(); let t0 = Date()
            while k.dark, Date().timeIntervalSince(t0) < 14 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            print("round \(i):", k.dark ? "no touch in 14 s, stayed black" : String(format: "touched, lit up after %.1f s, brightness back to %.1f", Date().timeIntervalSince(t0), level))
            k.leaveDark(); k.set(.off); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); fflush(stdout)
        }
    }
    /// Draws the panel in each state, light and dark, into one picture.
    static func panels(_ file: String) {
        _ = NSApplication.shared
        func k(_ f: (Keeper) -> Void) -> Keeper { let k = Keeper(); k.testing = true; k.settings = Settings(); k.readBattery = { (false, 100) }; k.readScreen = { 0.5 }; k.writeScreen = { _ in }; f(k); return k }
        let states = [k { _ in }, k { $0.keep(minutes: 30) }, k { $0.keep(minutes: 48) }, k { $0.settings.screenToo = false; $0.set(.forever) }, k { $0.goDark() },
                      k { $0.readBattery = { (true, 18) }; $0.set(.forever) }]
        func grid(_ s: ColorScheme) -> some View {
            HStack(alignment: .top, spacing: 14) { ForEach(states.indices, id: \.self) { i in
                PanelView(keeper: states[i], typing: i == 0).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14)) } }
                .padding(14).background(s == .dark ? Color.black : Color.gray.opacity(0.4)).environment(\.colorScheme, s)
        }
        for (s, look) in [(ColorScheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let host = NSHostingView(rootView: grid(s)); host.appearance = NSAppearance(named: look)
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = host.appearance; w.contentView = host; w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(1))
            guard let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file + (s == .dark ? "-dark.png" : "-light.png")))
        }
        states.forEach { $0.set(.off) }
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
