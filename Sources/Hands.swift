import Foundation
import IOKit

/// Tells a real hand on the keyboard, trackpad or mouse from clicks and keys made by software, such as Claude's.
/// Software events are added to macOS above the hardware drivers, so this looks only at the hardware side:
/// how many events each keyboard or mouse has sent, and raw finger contacts on the trackpad (and Touch Bar).
/// It learns that something was touched, never what was typed. No permission is needed.
enum Hands {
    static func marks() -> [UInt64: UInt64] {
        var it: io_iterator_t = 0, out: [UInt64: UInt64] = [0: Contacts.shared.count]
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDEventService"), &it) == KERN_SUCCESS else { return out }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func number(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int }
            // Keyboards, keypads, mice and buttons. Everything else here is a sensor.
            guard let page = number("PrimaryUsagePage"), let use = number("PrimaryUsage"), (page == 1 && [1, 2, 6, 7].contains(use)) || (page == 12 && use == 1) else { continue }
            var id: UInt64 = 0, child: io_iterator_t = 0, events: UInt64?
            IORegistryEntryGetRegistryEntryID(s, &id)
            IORegistryEntryGetChildIterator(s, kIOServicePlane, &child)
            while case let c = IOIteratorNext(child), c != 0 {
                let d = IORegistryEntryCreateCFProperty(c, "DebugState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
                if let n = d?["EnqueueEventCount"] as? NSNumber { events = (events ?? 0) + n.uint64Value }
                IOObjectRelease(c)
            }
            IOObjectRelease(child)
            if let events { out[id] = events }
        }
        return out
    }
    /// Devices that come or go do not count, only ones seen both times.
    static func touched(_ a: [UInt64: UInt64], _ b: [UInt64: UInt64]) -> Bool { a.contains { b[$0.key] != nil && b[$0.key] != $0.value } }
}

/// Counts raw finger contacts through Apple's private MultitouchSupport framework, only while a dark screen is being watched.
final class Contacts {
    static let shared = Contacts()
    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (Device?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private let lock = NSLock()
    private var total: UInt64 = 0, list: CFArray?, devices: [Device] = []
    var count: UInt64 { lock.lock(); defer { lock.unlock() }; return total }
    var deviceCount: Int { devices.count }

    private static func fn<T>(_ n: String, _ t: T.Type) -> T? {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW), let s = dlsym(h, n) else { return nil }
        return unsafeBitCast(s, to: t)
    }
    private let create = fn("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self)
    private let register = fn("MTRegisterContactFrameCallback", (@convention(c) (Device, Callback) -> Void).self)
    private let unregister = fn("MTUnregisterContactFrameCallback", (@convention(c) (Device, Callback) -> Void).self)
    private let begin = fn("MTDeviceStart", (@convention(c) (Device, Int32) -> Int32).self)
    private let end = fn("MTDeviceStop", (@convention(c) (Device) -> Int32).self)
    private static let callback: Callback = { _, _, fingers, _, _ in
        if fingers > 0 { let c = Contacts.shared; c.lock.lock(); c.total += 1; c.lock.unlock() }
        return 0
    }
    func start() {
        guard devices.isEmpty, let l = create?()?.takeRetainedValue() else { return }
        list = l
        for i in 0..<CFArrayGetCount(l) {
            guard let raw = CFArrayGetValueAtIndex(l, i) else { continue }
            let d = UnsafeMutableRawPointer(mutating: raw)
            devices.append(d); register?(d, Self.callback); _ = begin?(d, 0)
        }
    }
    func stop() {
        for d in devices { unregister?(d, Self.callback); _ = end?(d) }
        devices = []; list = nil
    }
}

/// Reads "48", "90m", "2h", "1h 30m", "1h30" or "1:30" as minutes.
func minutes(from text: String) -> Double? {
    let t = text.lowercased().replacingOccurrences(of: " ", with: "")
    var total: Double?
    if let m = Double(t.hasSuffix("m") ? String(t.dropLast()) : t) { total = m }
    else {
        let p = t.split(whereSeparator: { $0 == ":" || $0 == "h" }).map { $0.hasSuffix("m") ? String($0.dropLast()) : String($0) }
        if t.contains("h") || t.contains(":"), let h = p.first.flatMap({ Double($0) }), p.count <= 2 {
            if p.count == 1 { total = h * 60 } else if let m = Double(p[1]) { total = h * 60 + m }
        }
    }
    guard let m = total, m.isFinite, m >= 1, m <= 60 * 24 * 7 else { return nil }
    return m.rounded()
}
