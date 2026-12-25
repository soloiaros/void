import CoreGraphics

/// The picture that follows the pointer during a drag, cut out of the window macOS shows it in. That window is much larger than
/// the picture and mostly empty, so taking it whole would make the picture tiny.
public struct DraggedPicture: @unchecked Sendable {
    public let image: CGImage
    /// How large it is on screen, in points.
    public let size: CGSize

    public init(image: CGImage, size: CGSize) {
        self.image = image
        self.size = size
    }

    /// `scale` is pixels per point. Nothing when the window is empty.
    public init?(window: CGImage, scale: CGFloat) {
        guard scale > 0, let box = Self.box(of: window), let image = window.cropping(to: box) else { return nil }
        self.init(image: image, size: CGSize(width: box.width / scale, height: box.height / scale))
    }

    /// What the browser says about its size is exact, but it may be about something else, such as a larger area around it.
    public func size(near frame: CGSize) -> CGSize {
        func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool { a > 0 && b > 0 && max(a, b) / min(a, b) < 1.25 }
        return isClose(size.width, frame.width) && isClose(size.height, frame.height) ? frame : size
    }

    /// The part that can be seen. Browsers fade the picture, so what counts as empty goes by its strongest part,
    /// which also leaves out a soft shadow.
    static func box(of image: CGImage) -> CGRect? {
        let width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let isDrawn = alpha.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn, let strongest = alpha.max(), strongest > 12 else { return nil }
        let least = UInt8(max(Double(strongest) * 0.4, 8))
        var left = width, right = -1, top = height, bottom = -1
        alpha.withUnsafeBufferPointer { alpha in
            for y in 0..<height {
                let row = y * width
                guard let first = (0..<width).first(where: { alpha[row + $0] >= least }) else { continue }
                let last = (first..<width).last { alpha[row + $0] >= least } ?? first
                left = min(left, first)
                right = max(right, last)
                top = min(top, y)
                bottom = y
            }
        }
        guard right >= left, bottom >= top else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}
