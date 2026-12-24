import AppKit

/// The menu bar glyph: two lines bowing around a hole, with a progress arc while downloads run.
enum StatusIcon {
    static func image(progress: Double?) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.set()
            NSBezierPath(ovalIn: NSRect(x: center.x - 3.1, y: center.y - 3.1, width: 6.2, height: 6.2)).fill()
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
                for side in [1.0, -1.0] {
                    let path = NSBezierPath()
                    path.move(to: NSPoint(x: 0.9, y: center.y + 1.9 * side))
                    path.curve(to: NSPoint(x: center.x, y: center.y + 6.2 * side), controlPoint1: NSPoint(x: 4.6, y: center.y + 2.1 * side),
                               controlPoint2: NSPoint(x: 5.0, y: center.y + 6.2 * side))
                    path.curve(to: NSPoint(x: 17.1, y: center.y + 1.9 * side), controlPoint1: NSPoint(x: 13.0, y: center.y + 6.2 * side),
                               controlPoint2: NSPoint(x: 13.4, y: center.y + 2.1 * side))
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
