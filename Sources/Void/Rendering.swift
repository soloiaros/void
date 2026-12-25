import AppKit
import VoidCore

/// Pictures made without opening a window: the app icon, and a frame-by-frame preview for checking the look.
@MainActor
enum Rendering {
    static func icon(to file: URL) -> Bool {
        let side = 1024
        guard let context = canvas(side, side), let renderer = VoidRenderer() else { return false }
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil))
        context.clip()
        context.setFillColor(CGColor(red: 0.115, green: 0.112, blue: 0.118, alpha: 1))
        context.fill(tile)
        // Fine ruled lines, which the void then bends.
        context.setStrokeColor(CGColor(red: 0.80, green: 0.77, blue: 0.74, alpha: 0.62))
        context.setLineWidth(5)
        for y in stride(from: 100.0 + 21, through: 924, by: 42) {
            context.move(to: CGPoint(x: 100, y: y))
            context.addLine(to: CGPoint(x: 924, y: y))
        }
        context.strokePath()
        guard let behind = context.makeImage()?.cropping(to: tile) else { return false }
        renderer.look(at: behind)
        var uniforms = VoidScene.Uniforms()
        uniforms.view = SIMD2(repeating: 824)
        uniforms.hole = uniforms.view / 2
        uniforms.shadow = 412 * 0.94 / VoidScene.extent(TweakValues())
        uniforms.rim = TweakValues()["hole"]
        uniforms.time = 47
        uniforms.lens = 1
        uniforms.hasScreen = 1
        guard let hole = renderer.image(uniforms, TweakValues()) else { return false }
        context.draw(hole, in: tile)
        return write(context, to: file)
    }

    /// The pictures for the .dmg window, made from the shader and settings of this very build.
    static func install(into folder: URL) -> Bool {
        let pictures = [("background.png", InstallArt.background(scale: 1, forFinder: true), 72.0),
                        ("background@2x.png", InstallArt.background(scale: 2, forFinder: true), 144.0),
                        ("void.png", InstallArt.folder(side: 1024), 144.0)]
        return pictures.allSatisfy { name, image, dpi in
            guard let image else { return false }
            let picture = NSBitmapImageRep(cgImage: image)
            picture.size = NSSize(width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
            return (try? picture.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))) != nil
        }
    }

    /// Plays the whole visit over a picture of a screen: opening, something coming near, falling in, progress, closing.
    static func preview(over picture: URL, into folder: URL, rate: Double = 30, scale: CGFloat = 2) -> Bool {
        guard let screen = NSImage(contentsOf: picture)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let renderer = VoidRenderer(), let card = DemoPage.item(.photo) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        renderer.look(at: screen)
        renderer.item = renderer.texture(from: card)
        var scene = VoidScene()
        let size = CGSize(width: screen.width, height: screen.height)
        let side = (VoidScene.viewSide(diameter: 150, scene.tweaks) + 240) * scale, middle = CGPoint(x: size.width * 0.6, y: size.height * 0.5)
        let frame = CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
        let place = SIMD4(Float(frame.minX / size.width), Float(frame.minY / size.height), Float(side / size.width), Float(side / size.height))
        scene.hasScreen = true
        var script = DemoScript(start: SIMD2(-290, 110), half: SIMD2(72, 49.5))
        for index in 0..<Int(DemoScript.length * rate) {
            let held = script.play(&scene, at: Double(index) / rate, step: Float(1 / rate))
            guard let context = canvas(screen.width, screen.height),
                  let hole = renderer.image(scene.uniforms(view: SIMD2(repeating: Float(side)), scale: Float(scale), screen: place), scene.tweaks) else { return false }
            context.draw(screen, in: CGRect(origin: .zero, size: size))
            context.draw(hole, in: CGRect(x: frame.minX, y: size.height - frame.maxY, width: side, height: side))
            if let held {
                let center = CGPoint(x: middle.x + CGFloat(held.x) * scale, y: size.height - middle.y - CGFloat(held.y) * scale)
                context.setAlpha(0.85)
                context.draw(card, in: CGRect(x: center.x - 72 * scale, y: center.y - 49.5 * scale, width: 144 * scale, height: 99 * scale))
            }
            guard write(context, to: folder.appendingPathComponent(String(format: "%04d.png", index))) else { return false }
        }
        return true
    }

    /// One frame with the hole at a chosen size and place, all in pixels, for comparing with a reference.
    static func still(over picture: URL, to file: URL, x: Float, y: Float, shadow: Float, time: Float, tweaks: TweakValues) -> Bool {
        guard let screen = NSImage(contentsOf: picture)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let renderer = VoidRenderer(), let context = canvas(screen.width, screen.height) else { return false }
        renderer.look(at: screen)
        var uniforms = VoidScene.Uniforms()
        uniforms.view = SIMD2(Float(screen.width), Float(screen.height))
        uniforms.hole = SIMD2(x, y)
        uniforms.shadow = shadow
        uniforms.rim = tweaks["hole"]
        uniforms.time = time
        uniforms.lens = 1
        uniforms.hasScreen = 1
        guard let hole = renderer.image(uniforms, tweaks) else { return false }
        let all = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
        context.draw(screen, in: all)
        context.draw(hole, in: all)
        return write(context, to: file)
    }

    private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func write(_ context: CGContext, to file: URL) -> Bool {
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: file)) != nil
    }
}
