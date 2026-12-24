import AppKit

/// The menu bar glyph: a small whirl around a hole, with a progress arc while downloads run.
enum StatusIcon {
    static func image(progress: Double?) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.set()
            NSBezierPath(ovalIn: NSRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2)).fill()
            if let progress {
                let track = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
                track.lineWidth = 1.6
                NSColor.black.withAlphaComponent(0.25).setStroke()
                track.stroke()
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: 7, startAngle: 90, endAngle: 90 - 360 * max(progress, 0.04), clockwise: true)
                arc.lineWidth = 1.8
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            } else {
                for arm in 0..<3 {
                    let path = NSBezierPath()
                    for step in 0...16 {
                        let t = Double(step) / 16
                        let angle = Double(arm) * 2 * .pi / 3 + t * 2.0
                        let radius = 4.4 + t * 3.6
                        let point = NSPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                        if step == 0 { path.move(to: point) } else { path.line(to: point) }
                    }
                    path.lineWidth = 1.5
                    path.lineCapStyle = .round
                    path.stroke()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
