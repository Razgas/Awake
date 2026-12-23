import AppKit
import IOKit.pwr_mgt
import IOKit.ps

// MARK: Settings

struct Settings: Codable, Equatable {
    var screenToo = true            // only when it stays awake by itself (Claude, apps); a time you pick always keeps the screen on
    var whileAI = true
    var aiWait = 10.0               // minutes without activity before Claude or Codex counts as finished
    var wakeByHand = true           // a real key press or touch lights up a dark screen
    var showTime = true             // time left beside the menu bar icon
    var batteryFloor = 20.0         // percent; 0 = no limit
    var onlyOnPower = false
    var apps: [WatchedApp] = []

    init() {}
    init(from d: Decoder) throws {   // settings from an older version lack newer entries
        self.init()
        let c = try d.container(keyedBy: CodingKeys.self)
        screenToo = try c.decodeIfPresent(Bool.self, forKey: .screenToo) ?? screenToo
        whileAI = try c.decodeIfPresent(Bool.self, forKey: .whileAI) ?? whileAI
        aiWait = try c.decodeIfPresent(Double.self, forKey: .aiWait) ?? aiWait
        wakeByHand = try c.decodeIfPresent(Bool.self, forKey: .wakeByHand) ?? wakeByHand
        showTime = try c.decodeIfPresent(Bool.self, forKey: .showTime) ?? showTime
        batteryFloor = try c.decodeIfPresent(Double.self, forKey: .batteryFloor) ?? batteryFloor
        onlyOnPower = try c.decodeIfPresent(Bool.self, forKey: .onlyOnPower) ?? onlyOnPower
        apps = try c.decodeIfPresent([WatchedApp].self, forKey: .apps) ?? apps
    }
}
struct WatchedApp: Codable, Equatable, Identifiable { var id: String; var name: String }

// MARK: Deciding (no side effects, so it can be tested)

enum Manual: Equatable { case off, forever, until(Date) }

struct Situation {
    var now = Date()
    var manual = Manual.off
    var lastAI: Date?
    var aiHolding = false           // the Claude app itself says it is busy
    var openApp: String?
    var onBattery = false
    var percent = 100.0
}

struct Decision: Equatable {
    var reasons: [String] = []
    var auto: [String] = []         // the reasons that come and go by themselves
    var paused: String?
    var awake: Bool { !reasons.isEmpty && paused == nil }
}

func decide(_ x: Situation, _ s: Settings) -> Decision {
    var d = Decision()
    switch x.manual {
    case .forever: d.reasons.append("Until you turn it off")
    case .until(let t) where t > x.now: d.reasons.append("Until \(t.formatted(date: .omitted, time: .shortened))")
    default: break
    }
    if s.whileAI, let last = x.lastAI {
        let quiet = x.now.timeIntervalSince(last) / 60
        // One long command can keep Claude busy without a sign of life, so its own "busy" flag stretches the wait to an hour.
        if quiet < s.aiWait || (x.aiHolding && quiet < 60) { d.auto.append("Claude or Codex is working") }
    }
    if let a = x.openApp { d.auto.append("\(a) is open") }
    d.reasons += d.auto
    if x.onBattery, !d.reasons.isEmpty {
        if s.onlyOnPower { d.paused = "Paused: not plugged in" }
        else if x.percent <= s.batteryFloor { d.paused = "Paused: battery at \(Int(x.percent))%" }
    }
    return d
}

// MARK: Talking to macOS

final class PowerHold {
    private var id = IOPMAssertionID(0)
    private(set) var screen: Bool?          // nil = not holding
    func hold(screen wanted: Bool, reason: String) {
        guard screen != wanted else { return }
        let old = screen == nil ? nil : id
        var new = IOPMAssertionID(0)
        let type = wanted ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Awake: \(reason)" as CFString, &new) == kIOReturnSuccess {
            id = new; screen = wanted
        } else { screen = nil }
        if let old { IOPMAssertionRelease(old) }
    }
    func release() { if screen != nil { IOPMAssertionRelease(id); screen = nil } }
}

enum Battery {
    static func read() -> (onBattery: Bool, percent: Double) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return (false, 100) }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Double, let max = d[kIOPSMaxCapacityKey] as? Double, max > 0 else { continue }
            return (d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue, now / max * 100)
        }
        return (false, 100)
    }
}

enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static func fn<T>(_ n: String, _ t: T.Type) -> T? {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW), let s = dlsym(h, n) else { return nil }
        return unsafeBitCast(s, to: t)
    }
    private static let get = fn("DisplayServicesGetBrightness", Get.self), set = fn("DisplayServicesSetBrightness", Set.self)
    private static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }
    static var level: Float? {
        get { guard let d = builtIn else { return nil }; var v: Float = 0; return get?(d, &v) == 0 ? v : nil }
        set { if let v = newValue, let d = builtIn { _ = set?(d, v) } }
    }
}

/// Notices when Claude Code or Codex writes to its session files. Only the time of the change is used; the files are never opened.
final class AIWatcher {
    static let folders = [".claude/projects", ".codex/sessions"].map { NSHomeDirectory() + "/" + $0 }
    private(set) var last: Date?
    var changed: () -> Void = {}
    private var stream: FSEventStreamRef?

    static func latest(in folders: [String]) -> Date? {
        var newest: Date?
        for f in folders {
            let e = FileManager.default.enumerator(at: URL(fileURLWithPath: f), includingPropertiesForKeys: [.contentModificationDateKey])
            while let u = e?.nextObject() as? URL {
                guard u.pathExtension == "jsonl", let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if d > newest ?? .distantPast { newest = d }
            }
        }
        return newest
    }
    func start(_ folders: [String] = AIWatcher.folders) {
        stop()
        let here = folders.filter { FileManager.default.fileExists(atPath: $0) }
        guard !here.isEmpty else { return }
        last = Self.latest(in: here)
        var c = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String],
                  list.contains(where: { $0.hasSuffix(".jsonl") }) else { return }
            let me = Unmanaged<AIWatcher>.fromOpaque(info).takeUnretainedValue()
            me.last = Date(); me.changed()
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        guard let s = FSEventStreamCreate(nil, cb, &c, here as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5, FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(s, .main); FSEventStreamStart(s); stream = s
    }
    func stop() { if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }; stream = nil }

    /// True while the Claude app is holding the Mac awake itself, which it does while it works.
    static var claudeHolding: Bool {
        var out: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&out) == kIOReturnSuccess, let all = out?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return all.contains { pid, held in
            !held.isEmpty && NSRunningApplication(processIdentifier: pid.int32Value)?.bundleIdentifier?.hasPrefix("com.anthropic.claude") == true
        }
    }
}

// MARK: The running app's state

final class Keeper: ObservableObject {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Awake")
    @Published var settings: Settings { didSet { if settings != oldValue { if !testing { save() }; update() } } }
    @Published private(set) var manual = Manual.off
    @Published private(set) var decision = Decision()
    @Published private(set) var dark = false
    @Published private(set) var chosen: Double?      // the length picked, while it runs unchanged
    var ticked: () -> Void = {}
    /// A time you picked always means the screen stays on and does not lock.
    var keepsScreen: Bool { manual != .off || dark || darkAgainUntil != nil || settings.screenToo }
    var holdsScreen: Bool { hold.screen == true }
    private let hold = PowerHold(), ai = AIWatcher()
    private var before: Float?
    private var previous = Manual.off       // what was on before going dark
    private var darkAgainUntil: Date?
    private var endTimer: Timer?, screenTimer: Timer?
    // Replaced in tests, so they never touch the real screen, battery or files.
    var readScreen: () -> Float? = { Brightness.level }
    var writeScreen: (Float) -> Void = { Brightness.level = $0 }
    var readBattery = Battery.read
    var readHands = Hands.marks
    private var marks: [UInt64: UInt64] = [:], darkSince = Date(), armed = false, sawBlack = false
    private var usual: Float = 0.5, activity: NSObjectProtocol?
    var testing = false
    var reallyWatch = false         // for a test with real hands and a pretend screen
    /// How long the Mac stays awake after you brighten a dark screen.
    static let grace: TimeInterval = 10 * 60

    init() {
        settings = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: Self.folder.appendingPathComponent("settings.json")))) ?? Settings()
    }
    func start() {
        ai.changed = { [weak self] in self?.update() }
        ai.start()
        let t = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.update() }
        t.tolerance = 5
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.update() }
        }
        update()
    }

    func set(_ m: Manual) {
        manual = m; chosen = nil
        darkAgainUntil = nil
        endTimer?.invalidate(); endTimer = nil
        if case .until(let t) = m {
            let e = Timer(fire: t, interval: 0, repeats: false) { [weak self] _ in self?.set(.off) }
            RunLoop.main.add(e, forMode: .common); endTimer = e
        }
        update()
    }
    func keep(minutes: Double) { set(.until(Date().addingTimeInterval(minutes * 60))); chosen = minutes }
    func extend(minutes: Double) { if case .until(let t) = manual { set(.until(t.addingTimeInterval(minutes * 60))) } }
    var face: Glyph.Face { dark ? .dark : decision.awake ? .awake : .asleep }
    /// Time left for the menu bar, such as "29m" or "1h 05m".
    static func short(_ seconds: TimeInterval) -> String {
        let m = Int((max(0, seconds) / 60).rounded(.up))
        return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }
    var timeLeft: String? { if case .until(let t) = manual, decision.awake, t > Date() { return Self.short(t.timeIntervalSinceNow) }; return nil }
    func toggle() { if dark { leaveDark() } else { set(manual == .off ? .forever : .off) } }

    /// Screen black but on, so the Mac stays unlocked for remote work.
    func goDark() {
        guard !dark, let b = readScreen() else { return }
        previous = darkAgainUntil == nil ? manual : previous
        before = b; usual = b; dark = true; darkAgainUntil = nil
        set(.forever)
        guard decision.awake else { dark = false; before = nil; set(previous); return }      // e.g. battery too low: don't black out for nothing
        writeScreen(0)
        arm()
        watchScreen()
    }
    func leaveDark() {
        guard dark else { return }
        dark = false
        lightUp()
        set(previous)
    }
    private func lightUp() { if let b = before, (readScreen() ?? 1) < 0.03 { writeScreen(max(b, 0.3)) }; before = nil }

    private func watchScreen() {
        screenTimer?.invalidate()
        guard !testing || reallyWatch else { return }
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.checkScreen() }
        RunLoop.main.add(t, forMode: .common); screenTimer = t
    }
    /// Someone brightened the screen, so dark mode is over. If it was Claude taking a look, the screen goes black again
    /// soon after and dark mode picks up where it left off; until then the Mac stays awake for a few minutes.
    func checkScreen(now: Date = Date()) {
        if settings.wakeByHand, dark || darkAgainUntil != nil {
            let new = readHands(), touched = Hands.touched(marks, new)
            marks = new
            let passed = now.timeIntervalSince(darkSince)
            // The hand that chose "Go dark" gets a moment to let go. After 3 seconds any touch counts, even one that never stopped.
            if !armed { armed = passed >= 1.5 && (!touched || passed >= 3) }
            if armed && touched { backInPerson(); return }
        }
        guard let level = readScreen() else { return }
        if dark {
            // The screen can take a moment to report that it is black; that is not someone brightening it.
            guard level >= 0.03 else { sawBlack = true; return }
            guard sawBlack || now.timeIntervalSince(darkSince) >= 3 else { return }
            dark = false; before = nil
            set(previous == .forever ? .forever : .until(now.addingTimeInterval(Self.grace)))
            darkAgainUntil = now.addingTimeInterval(Self.grace)     // set() cleared it
            update()
        } else if let limit = darkAgainUntil, now < limit {
            if level < 0.03 { goDarkAgain() }
        } else { darkAgainUntil = nil; endWatch(); update() }
    }
    private func endWatch() { screenTimer?.invalidate(); screenTimer = nil; Contacts.shared.stop(); if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil } }
    private func arm() { if settings.wakeByHand && (!testing || reallyWatch) { Contacts.shared.start() }; marks = readHands(); darkSince = Date(); armed = false; sawBlack = false
        // Without this, macOS may slow a background app down so much that it misses the touch.
        if activity == nil && !testing { activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Watching for a touch") }
    }
    /// You are at the Mac: light up and return to how things were before.
    private func backInPerson() {
        if dark { dark = false; lightUp() }
        endWatch()
        set(previous)
    }
    private func goDarkAgain() {
        dark = true; darkAgainUntil = nil; before = usual
        set(.forever)
    }

    func update() {
        let b = readBattery()
        var x = Situation(manual: manual, lastAI: ai.last, onBattery: b.onBattery, percent: b.percent)
        if settings.whileAI, let l = ai.last, Date().timeIntervalSince(l) < 3600 { x.aiHolding = AIWatcher.claudeHolding }
        x.openApp = settings.apps.first { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.id).isEmpty }?.name
        let d = decide(x, settings)
        if d.awake { hold.hold(screen: keepsScreen, reason: d.reasons.joined(separator: ", ")) } else { hold.release() }
        if d != decision { decision = d }
        if dark && !d.awake { dark = false; lightUp(); manual = .off }     // never leave a black screen behind
        writeStatus()
        ticked()
    }
    func quit() { if dark { leaveDark() }; hold.release(); try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("status.txt")) }

    var summary: String {
        if let p = decision.paused { return p }
        if !decision.awake { return "Off: normal sleep" }
        return (dark ? "Dark and unlocked" : keepsScreen ? "Awake, screen stays on" : "Awake, but the screen may turn off and lock")
    }
    private var lastStatus = ""
    private func writeStatus() {
        let t = ([summary] + (decision.awake ? decision.reasons : [])).joined(separator: "\n") + "\n"
        guard !testing, t != lastStatus else { return }
        lastStatus = t
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? t.write(to: Self.folder.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }
    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try e.encode(settings).write(to: Self.folder.appendingPathComponent("settings.json"), options: .atomic) } catch { NSLog("Awake: could not save settings: %@", "\(error)") }
    }
}
