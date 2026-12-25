import AppKit
import VoidCore

/// What the install window looks like, in the .dmg and when Void itself asks to be moved. scripts/dmg-layout.m puts the icons
/// at the same places.
@MainActor
enum InstallArt {
    static let size = CGSize(width: 640, height: 400)
    static let iconSide: CGFloat = 160
    static let app = CGPoint(x: 180, y: 170) // middles of the icons, from the top left
    static let void = CGPoint(x: 460, y: 170)
    /// All of the void has to fit in the icon.
    static let unit = iconSide / 2 / CGFloat(VoidScene.extent(TweakValues()))

    /// Dark and plain, with one line to read. Finder writes names in black over a picture, so there each name gets a pale patch.
    /// Its picture is also larger than the window, or making the window larger would show white around it.
    static func background(scale: CGFloat, forFinder: Bool) -> CGImage? {
        let size = forFinder ? CGSize(width: 1280, height: 800) : self.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor(displayP3Red: 0.070, green: 0.067, blue: 0.074, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        for (name, spot, width) in [("Void", app, 54.0), ("Applications", void, 104.0)] {
            let middle = CGPoint(x: spot.x, y: size.height - spot.y - iconSide / 2 - (forFinder ? 22 : 15))
            if forFinder {
                NSColor(displayP3Red: 0.80, green: 0.78, blue: 0.75, alpha: 1).setFill()
                NSBezierPath(roundedRect: NSRect(x: middle.x - width / 2, y: middle.y - 11, width: width, height: 22), xRadius: 11, yRadius: 11).fill()
            } else {
                write(name, at: middle, size: 13, white: 0.80)
            }
        }
        write("Drop Void into the void to install", at: CGPoint(x: self.size.width / 2, y: size.height - 338), size: 17, white: 0.92)
        return context.makeImage()
    }

    /// The Applications folder: one frame of the void on its own, with nothing behind it.
    static func folder(side: Int) -> CGImage? {
        var uniforms = VoidScene.Uniforms()
        uniforms.view = SIMD2(repeating: Float(side))
        uniforms.hole = uniforms.view / 2
        uniforms.shadow = Float(side) * Float(unit / iconSide)
        uniforms.rim = TweakValues()["hole"]
        uniforms.time = 47
        return VoidRenderer()?.image(uniforms, TweakValues())
    }

    private static func write(_ text: String, at middle: CGPoint, size: CGFloat, white: CGFloat) {
        let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: size > 14 ? .medium : .regular),
                                                                 .foregroundColor: NSColor(white: white, alpha: 1)])
        let box = line.size()
        line.draw(at: NSPoint(x: middle.x - box.width / 2, y: middle.y - box.height / 2))
    }
}
