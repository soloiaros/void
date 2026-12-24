import AppKit

/// The app icon: the void, wide open, bending the lines of a pale tile.
enum AppIcon {
    @MainActor static func write(to file: URL) -> Bool {
        let side = 1024
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil))
        context.clip()
        let colors = [CGColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 1), CGColor(red: 0.72, green: 0.77, blue: 0.83, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
        // Fine level lines, which the void then bends.
        context.setStrokeColor(CGColor(red: 0.10, green: 0.30, blue: 0.34, alpha: 0.34))
        context.setLineWidth(5)
        for y in stride(from: 126.0, through: 910.0, by: 28) {
            context.move(to: CGPoint(x: 100, y: y))
            context.addLine(to: CGPoint(x: 924, y: y))
        }
        context.strokePath()
        let hole = CGRect(x: 152, y: 152, width: 720, height: 720)
        guard let behind = context.makeImage()?.cropping(to: hole),
              let whirl = VoidMetalView.still(pixels: 1440, pull: 0.35, radius: 1, over: behind) else { return false }
        context.interpolationQuality = .high
        context.draw(whirl, in: hole)
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: file)) != nil
    }
}
