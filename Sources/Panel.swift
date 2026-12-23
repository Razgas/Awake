import SwiftUI
import AppKit

/// What opens from the menu bar: how long is left on top, how long to stay awake below it, and three switches.
struct PanelView: View {
    @ObservedObject var keeper: Keeper
    var goDark: () -> Void = {}
    var openSettings: () -> Void = {}
    var quit: () -> Void = {}

    private let amber = Color(red: 0.95, green: 0.52, blue: 0.10)
    private let choices: [(String, Double?)] = [("15m", 15), ("30m", 30), ("1h", 60), ("2h", 120), ("4h", 240), ("∞", nil)]

    var body: some View {
        VStack(spacing: 14) {
            header
            HStack(spacing: 6) { ForEach(choices, id: \.0) { chip($0.0, $0.1) } }
            HStack(spacing: 8) {
                tile("Screen on", "display", on: keeper.settings.screenToo, help: "Keep the screen on too, not only the Mac") { keeper.settings.screenToo.toggle() }
                tile("With Claude", "sparkles", on: keeper.settings.whileAI, help: "Stay awake while Claude or Codex is working") { keeper.settings.whileAI.toggle() }
                tile("Go dark", "moon.fill", on: keeper.dark, help: "Black screen, but the Mac stays unlocked") { keeper.dark ? keeper.leaveDark() : goDark() }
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
        else { Text(keeper.decision.awake ? "Awake" : "Off") }
    }
    private var subtitle: String {
        if let p = keeper.decision.paused { return p.replacingOccurrences(of: "Paused: ", with: "").capitalizedFirst }
        if keeper.dark { return "Screen black, unlocked" }
        switch keeper.manual {
        case .until: return keeper.decision.auto.isEmpty ? "left, then normal sleep" : "left on your timer"
        case .forever: return "Until you stop it"
        case .off: return keeper.decision.auto.first ?? "Your Mac sleeps as usual"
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
    private func start(_ minutes: Double?) { if let minutes { keeper.keep(minutes: minutes) } else { keeper.set(.forever) } }

    private func tile(_ t: String, _ symbol: String, on: Bool, help: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? .white : .primary)
                    .frame(width: 32, height: 32).background(on ? AnyShapeStyle(amber) : AnyShapeStyle(Color.primary.opacity(0.10)), in: Circle())
                Text(t).font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(t).accessibilityValue(on ? "On" : "Off")
    }
    private func round(_ mark: some View, _ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            mark.font(.system(size: 10, weight: .bold, design: .rounded)).frame(width: 34, height: 24)
                .background(Color.primary.opacity(0.10), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
