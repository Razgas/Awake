import SwiftUI
import AppKit

/// What opens from the menu bar: what is happening now, how long to keep the screen on, and two extras.
struct PanelView: View {
    @ObservedObject var keeper: Keeper
    var goDark: () -> Void = {}
    var openSettings: () -> Void = {}
    var quit: () -> Void = {}

    private let amber = Color(red: 0.95, green: 0.52, blue: 0.10)
    private let choices: [(String, Double?)] = [("15m", 15), ("30m", 30), ("1h", 60), ("2h", 120), ("∞", nil)]
    @State var typing = false
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            header
            VStack(alignment: .leading, spacing: 7) {
                caption("Keep the screen on for")
                HStack(spacing: 6) { ForEach(choices, id: \.0) { chip($0.0, $0.1) }; other }
                if typing { entry }
            }
            HStack(spacing: 8) {
                tile("Go dark", "moon.fill", on: keeper.dark, state: "Stays unlocked", help: "The screen looks off but the Mac stays unlocked. Touch it to light up again.") { keeper.dark ? keeper.leaveDark() : goDark() }
                tile("Claude", "sparkles", on: keeper.settings.whileAI, state: keeper.settings.whileAI ? "No sleep if busy" : "Off", help: "The Mac stays awake by itself while Claude or Codex is working. Being open does not count.") { keeper.settings.whileAI.toggle() }
            }
            HStack {
                Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
                Spacer()
                Button("Quit", action: quit)
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 300)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: Glyph.image(keeper.face, size: 40)).foregroundStyle(keeper.decision.awake ? .white : .secondary)
                .frame(width: 54, height: 54)
                .background(keeper.decision.awake ? AnyShapeStyle(amber.gradient) : AnyShapeStyle(Color.primary.opacity(0.08)), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 24, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if keeper.manual != .off {
                VStack(spacing: 6) {
                    round(Image(systemName: "stop.fill"), "Stop") { keeper.dark ? keeper.leaveDark() : keeper.set(.off) }
                    if case .until = keeper.manual { round(Text("+15"), "Add 15 minutes") { keeper.extend(minutes: 15) } }
                }
            }
        }
        .frame(minHeight: 58)
    }

    @ViewBuilder private var title: some View {
        if keeper.decision.paused != nil { Text("Paused") }
        else if keeper.dark { Text("Dark") }
        else if case .until(let end) = keeper.manual, end > Date() { Text(timerInterval: Date()...end, countsDown: true).monospacedDigit() }
        else { Text(keeper.manual == .forever ? "On" : keeper.decision.awake ? "Awake" : "Off") }
    }
    private var subtitle: String {
        if let p = keeper.decision.paused { return p.replacingOccurrences(of: "Paused: ", with: "").capitalizedFirst }
        if keeper.dark { return "Touch to light up" }
        switch keeper.manual {
        case .until: return "Screen stays on"
        case .forever: return "Until you turn it off"
        case .off: return keeper.decision.auto.first ?? "Screen locks as usual"
        }
    }

    // MARK: Pieces

    private func chip(_ t: String, _ minutes: Double?) -> some View {
        let on = !keeper.dark && (minutes == nil ? keeper.manual == .forever : keeper.chosen == minutes && keeper.manual != .off)
        return Button {
            if on { keeper.set(.off) } else if keeper.dark { keeper.leaveDark(); start(minutes) } else { start(minutes) }
        } label: {
            Text(t).font(.system(size: minutes == nil ? 17 : 12, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity).frame(height: 30)
                .foregroundStyle(on ? .white : .primary)
                .background(on ? AnyShapeStyle(amber) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).help(minutes == nil ? "Until you stop it" : "Stay awake for \(t)")
        .accessibilityLabel(minutes == nil ? "Until you stop it" : "\(Int(minutes!)) minutes").accessibilityAddTraits(on ? .isSelected : [])
    }
    private func caption(_ t: String) -> some View { Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }

    /// The last button: type any length.
    private var other: some View {
        let mine = keeper.chosen.flatMap { c in keeper.manual != .off && !choices.contains { $0.1 == c } ? c : nil }
        return Button { typing.toggle(); focused = typing } label: {
            Group {
                if let mine { Text(mine < 60 ? "\(Int(mine))m" : "\(Int(mine) / 60):\(String(format: "%02d", Int(mine) % 60))").font(.system(size: 12, weight: .medium, design: .rounded)) }
                else { Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)) }
            }
            .frame(maxWidth: .infinity).frame(height: 30).foregroundStyle(mine != nil ? .white : .primary)
            .background(mine != nil ? AnyShapeStyle(amber) : AnyShapeStyle(Color.primary.opacity(typing ? 0.18 : 0.08)), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help("Type your own time").accessibilityLabel("Your own time")
    }
    private var entry: some View {
        HStack(spacing: 8) {
            TextField("48 or 1:30", text: $typed).textFieldStyle(.roundedBorder).focused($focused).onSubmit(go).frame(width: 100)
            Text("min, or h:mm").lineLimit(1).fixedSize().font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Button("Start", action: go).disabled(minutes(from: typed) == nil)
        }
        .onAppear { focused = true }
    }
    private func go() {
        guard let m = minutes(from: typed) else { return }
        if keeper.dark { keeper.leaveDark() }
        keeper.keep(minutes: m); typing = false; typed = ""
    }
    private func start(_ minutes: Double?) { if let minutes { keeper.keep(minutes: minutes) } else { keeper.set(.forever) } }

    private func tile(_ t: String, _ symbol: String, on: Bool, state: String, help: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .white : .primary)
                    .frame(width: 30, height: 30).background(on ? AnyShapeStyle(amber) : AnyShapeStyle(Color.primary.opacity(0.10)), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(t).font(.system(size: 12, weight: .medium))
                    Text(state).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(t).accessibilityValue(on ? "On" : "Off").accessibilityHint(help)
    }
    private func round(_ mark: some View, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            mark.font(.system(size: 10, weight: .bold, design: .rounded)).frame(width: 34, height: 24)
                .background(Color.primary.opacity(0.10), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
