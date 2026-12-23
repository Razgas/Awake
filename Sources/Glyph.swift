import AppKit

/// The app's mark: a MacBook with a face. Drawn in the current colour, in a square of side `s` centred on `c`.
enum Glyph {
    enum Face { case awake, asleep, dark }

    static func draw(_ face: Face, center c: NSPoint, size s: CGFloat, color: NSColor) {
        color.setStroke(); color.setFill()
        let line = s * 0.085
        let screen = NSRect(x: c.x - s * 0.37, y: c.y - s * 0.20, width: s * 0.74, height: s * 0.54)
        let lid = NSBezierPath(roundedRect: screen, xRadius: s * 0.11, yRadius: s * 0.11)
        lid.lineWidth = line
        let base = NSRect(x: c.x - s * 0.5, y: c.y - s * 0.40, width: s, height: line * 1.15)
        NSBezierPath(roundedRect: base, xRadius: base.height / 2, yRadius: base.height / 2).fill()

        let y = screen.midY, gap = s * 0.155, r = s * 0.075
        switch face {
        case .awake:
            lid.stroke()
            for x in [c.x - gap, c.x + gap] { NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r * 1.35, width: 2 * r, height: 2.7 * r)).fill() }
        case .asleep:
            lid.stroke()
            for x in [c.x - gap, c.x + gap] {
                let e = NSBezierPath()
                e.appendArc(withCenter: NSPoint(x: x, y: y + r * 0.5), radius: r * 1.15, startAngle: 200, endAngle: 340)
                e.lineWidth = line * 0.8; e.lineCapStyle = .round; e.stroke()
            }
        case .dark:     // a black screen, eyes still open
            let solid = NSBezierPath(roundedRect: screen.insetBy(dx: -line / 2, dy: -line / 2), xRadius: s * 0.15, yRadius: s * 0.15)
            for x in [c.x - gap, c.x + gap] { solid.append(NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r * 1.35, width: 2 * r, height: 2.7 * r)).reversed) }
            solid.fill()
        }
    }

    static func image(_ face: Face, size: CGFloat) -> NSImage {
        let i = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            draw(face, center: NSPoint(x: r.midX, y: r.midY + size * 0.03), size: size * 0.92, color: .black); return true
        }
        i.isTemplate = true
        return i
    }

    static func menuImage(_ face: Face) -> NSImage {
        let i = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { r in
            draw(face, center: NSPoint(x: r.midX, y: r.midY + 0.5), size: 18, color: .black); return true
        }
        i.isTemplate = true
        return i
    }
}
