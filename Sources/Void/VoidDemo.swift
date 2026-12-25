import AppKit
import SwiftUI

/// A small loop for the welcome window: something is dragged from a page and falls into the real void.
struct VoidDemo: NSViewRepresentable {
    enum Asset { case photo, address }
    let asset: Asset

    func makeNSView(context: Context) -> DemoStage { DemoStage(asset: asset) }
    func updateNSView(_ view: DemoStage, context: Context) {}
}

/// What happens when, shared by the welcome window and the offline preview.
struct DemoScript {
    static let length: Double = 5.4
    let start: SIMD2<Float> // where the item is picked up, in points from the hole with y down
    let half: SIMD2<Float>
    private var isDropped = false

    init(start: SIMD2<Float>, half: SIMD2<Float>) {
        self.start = start
        self.half = half
    }

    /// Moves the scene on, and says where the item is until the void takes hold of it.
    mutating func play(_ scene: inout VoidScene, at time: Double, step: Float) -> SIMD2<Float>? {
        let release = 2.0
        var held: SIMD2<Float>?
        if time < release {
            isDropped = false
            let t = Float(min(max((time - 0.7) / 1.15, 0), 1)), eased = t * t * (3 - 2 * t)
            let end = start / max((start * start).sum().squareRoot(), 1) * (scene.holeRadius + scene.unit)
            let at = start + (end - start) * eased
            scene.stage = time < 0.35 ? .hidden : .inviting
            scene.pointer = at
            let item = VoidScene.Item(middle: at, half: half)
            scene.held = scene.grip(on: item) > 0 ? item : nil
            held = scene.held == nil ? at : nil
        } else if !isDropped {
            isDropped = true
            scene.swallow(from: scene.pointer ?? start, half: half)
        } else if time > 4.5 {
            scene.stage = .hidden
        } else if time > release + Double(scene.fallTime) {
            scene.stage = .working
            scene.progress = time < 3.4 ? nil : min((time - 3.4) / 0.8, 1)
        }
        scene.step(step)
        return held
    }
}

/// The welcome window's stage: a pretend web page, and something being dragged off it.
final class DemoStage: VoidStage {
    private let asset: VoidDemo.Asset
    private var script: DemoScript?
    private var began = CACurrentMediaTime()

    init(asset: VoidDemo.Asset) {
        self.asset = asset
        super.init()
        layer?.cornerRadius = 12
        scene.unit = 19
        setAccessibilityElement(false)
    }

    override func layout() {
        super.layout()
        guard bounds.width > 10, page.frame != bounds else { return }
        let size = DemoPage.itemSize(asset), start = DemoPage.itemStart(asset, in: bounds.size)
        let hole = CGPoint(x: bounds.width * 0.76, y: bounds.height * 0.46)
        set(DemoPage.picture(size: bounds.size, asset: asset), item: DemoPage.item(asset), size: size, hole: hole)
        script = DemoScript(start: SIMD2(Float(start.x - hole.x), Float(hole.y - start.y)),
                            half: SIMD2(Float(size.width), Float(size.height)) / 2)
    }

    override func play(_ step: Float) -> SIMD2<Float>? {
        let now = CACurrentMediaTime()
        if now - began > DemoScript.length { began = now }
        return script?.play(&scene, at: now - began, step: step)
    }
}

/// The pretend web page behind the demo.
@MainActor
enum DemoPage {
    static func itemSize(_ asset: VoidDemo.Asset) -> CGSize {
        asset == .photo ? CGSize(width: 96, height: 66) : CGSize(width: 150, height: 26)
    }

    static func itemStart(_ asset: VoidDemo.Asset, in size: CGSize) -> CGPoint {
        asset == .photo ? CGPoint(x: size.width * 0.2, y: size.height * 0.5) : CGPoint(x: size.width * 0.27, y: size.height - 17)
    }

    static func item(_ asset: VoidDemo.Asset) -> CGImage? {
        let size = itemSize(asset)
        return draw(size) {
            if asset == .photo {
                let rect = NSRect(origin: .zero, size: size)
                NSGradient(colors: [NSColor(red: 0.98, green: 0.72, blue: 0.42, alpha: 1), NSColor(red: 0.80, green: 0.36, blue: 0.34, alpha: 1)])?.draw(in: rect, angle: -90)
                NSColor(red: 1, green: 0.93, blue: 0.78, alpha: 1).setFill()
                NSBezierPath(ovalIn: NSRect(x: 60, y: 34, width: 17, height: 17)).fill()
                let hill = NSBezierPath()
                hill.move(to: NSPoint(x: 0, y: 0))
                hill.line(to: NSPoint(x: 0, y: 20))
                hill.curve(to: NSPoint(x: 96, y: 15), controlPoint1: NSPoint(x: 34, y: 44), controlPoint2: NSPoint(x: 56, y: 2))
                hill.line(to: NSPoint(x: 96, y: 0))
                NSColor(red: 0.30, green: 0.18, blue: 0.27, alpha: 1).setFill()
                hill.fill()
            } else {
                NSColor.white.setFill()
                NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 13, yRadius: 13).fill()
                text("example.com/video", at: NSPoint(x: 26, y: 6), size: 11, white: 0.2)
                NSColor(white: 0.45, alpha: 1).setStroke()
                NSBezierPath(ovalIn: NSRect(x: 9, y: 8, width: 10, height: 10)).stroke()
            }
        }
    }

    static func picture(size: CGSize, asset: VoidDemo.Asset) -> CGImage? {
        let lines = ["The dunes shift a little every night, and", "by morning the path you walked is gone.", "We set out before sunrise with two cameras,",
                     "one long lens, and far too little water.", "What follows is a week of light and sand,", "sorted by the hour it was taken rather", "than by the day.",
                     "Wind from the east. Clear until noon.", "Second camp, forty metres lower down."]
        return draw(size) {
            NSColor(white: 0.13, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            NSColor(white: 0.21, alpha: 1).setFill()
            NSRect(x: 0, y: size.height - 34, width: size.width, height: 34).fill()
            NSColor(white: 0.30, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 12, y: size.height - 28, width: size.width - 24, height: 22), xRadius: 11, yRadius: 11).fill()
            let left = size.width * 0.42
            for (index, line) in lines.enumerated() { text(line, at: NSPoint(x: left, y: size.height - 58 - CGFloat(index) * 17), size: 11.5, white: 0.78) }
        }
    }

    static func text(_ string: String, at point: NSPoint, size: CGFloat, white: CGFloat) {
        (string as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(white: white, alpha: 1)])
    }

    private static func draw(_ size: CGSize, _ body: () -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
