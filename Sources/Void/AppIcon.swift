import AppKit

/// The app icon: the void, wide open, on a pale tile.
enum AppIcon {
    @MainActor static func write(to file: URL) -> Bool {
        let side = 1024
        guard let whirl = VoidMetalView.still(pixels: 1400, pull: 0.5, radius: 0.98),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil))
        context.clip()
        let colors = [CGColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 1), CGColor(red: 0.72, green: 0.77, blue: 0.83, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
        context.interpolationQuality = .high
        context.draw(whirl, in: tile.insetBy(dx: 40, dy: 40))
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: file)) != nil
    }
}
