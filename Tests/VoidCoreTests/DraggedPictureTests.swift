import CoreGraphics
import Testing
@testable import VoidCore

@Suite("The picture that is dragged")
struct DraggedPictureTests {
    /// A drag window as macOS makes it: mostly empty, with a faded picture somewhere in it, `box` from the top left in pixels.
    private func window(_ width: Int = 1023, _ height: Int = 665, picture box: CGRect?, fade: CGFloat = 0.7, shadow: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let box {
            let place = CGRect(x: box.minX, y: CGFloat(height) - box.maxY, width: box.width, height: box.height)
            if shadow {
                context.setFillColor(CGColor(gray: 0, alpha: 0.2 * fade))
                context.fill(place.insetBy(dx: -24, dy: -24))
            }
            context.clear(place)
            context.setFillColor(CGColor(red: 0.8, green: 0.6, blue: 0.4, alpha: fade))
            context.fill(place)
        }
        return context.makeImage()!
    }

    @Test("It keeps the size it has on screen, however large the window around it", arguments: [CGSize(width: 125.5, height: 86), CGSize(width: 107.5, height: 107.5), CGSize(width: 119, height: 92)])
    func size(_ size: CGSize) throws {
        let box = CGRect(x: 392, y: 240, width: size.width * 2, height: size.height * 2)
        let picture = try #require(DraggedPicture(window: window(picture: box, shadow: true), scale: 2))
        #expect(abs(picture.size.width - size.width) <= 1 && abs(picture.size.height - size.height) <= 1)
        #expect(abs(CGFloat(picture.image.width) - box.width) <= 1 && abs(CGFloat(picture.image.height) - box.height) <= 1)
        #expect(picture.size(near: size) == size)
    }

    @Test("A very faded picture is still found, in the right place")
    func faded() throws {
        let box = CGRect(x: 10, y: 500, width: 60, height: 100)
        #expect(DraggedPicture.box(of: window(picture: box, fade: 0.25)) == box)
    }

    @Test("A size that belongs to something else is not believed")
    func otherSize() throws {
        let picture = try #require(DraggedPicture(window: window(picture: CGRect(x: 100, y: 100, width: 240, height: 180)), scale: 2))
        #expect(picture.size(near: CGSize(width: 511, height: 332)) == CGSize(width: 120, height: 90))
        #expect(picture.size(near: .zero) == CGSize(width: 120, height: 90))
    }

    @Test("An empty window has no picture")
    func empty() { #expect(DraggedPicture(window: window(picture: nil), scale: 2) == nil) }
}
