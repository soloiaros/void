import AppKit
import SwiftUI
import VoidCore

/// The void's surface: takes drops, moves when placing, cancels on click while working.
final class VoidCanvas: NSView {
    /// What was being dragged when it was let go: its picture, and where it was in this view.
    struct Dragged {
        let image: CGImage?
        let frame: NSRect
    }

    weak var controller: VoidController?
    private let model: VoidModel
    private let hole = VoidMetalView(size: 400)
    private var grab: NSPoint?
    var isMoving: Bool { grab != nil }

    init(model: VoidModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        wantsLayer = true
        let overlay = PassthroughHost(rootView: VoidOverlay(model: model))
        for view in [hole, overlay] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        hole.onFrame = { [weak self] in self?.followPointer() }
        registerForDraggedTypes([.URL, .html, .fileURL, .png, .tiff, DropReader.archiveType]
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Void drop zone")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func apply(_ mode: VoidModel.Mode, diameter: CGFloat, tweaks: TweakValues) {
        apply(tweaks, diameter: diameter)
        switch mode {
        case .hidden, .failed: hole.scene.stage = .hidden
        case .placing: hole.scene.stage = .resting
        case .inviting, .swallowing: hole.scene.stage = .inviting
        case .working(let value):
            hole.scene.stage = .working
            hole.scene.progress = value
        case .succeeded:
            hole.scene.stage = .working
            hole.scene.progress = 1
        }
        if mode != .hidden { hole.start() }
    }

    func apply(_ tweaks: TweakValues, diameter: CGFloat) {
        hole.scene.tweaks = tweaks
        hole.scene.baseShadow = VoidScene.shadowRadius(diameter: diameter)
    }

    /// Only the open void bends the screen; the small progress ring doesn't need to.
    func look(on screen: NSScreen?) {
        switch model.mode {
        case .placing, .inviting, .swallowing: hole.bends(true, on: screen)
        default: break
        }
    }

    var fallTime: Double { Double(hole.scene.fallTime) }

    func rest() { hole.stop() }
    func prepare() { hole.prepare() }

    // MARK: Following the pointer

    /// From the middle of the view, in points with y down.
    private var pointer: SIMD2<Float> {
        guard let frame = window?.frame else { return SIMD2(repeating: .infinity) }
        let mouse = NSEvent.mouseLocation
        return SIMD2(Float(mouse.x - frame.midX), Float(frame.midY - mouse.y))
    }

    /// A little past the edge of the bending, so whatever is let go where the screen looks bent falls in.
    private var reach: Float { hole.scene.baseShadow * VoidScene.extent(hole.scene.tweaks) * 1.36 }

    /// Close enough for the void to take hold of what is let go.
    var isPointerInReach: Bool { length(pointer) < reach }

    private func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

    private func followPointer() {
        hole.scene.pointer = pointer
        let isOver: Bool
        switch model.mode {
        case .working: isOver = length(pointer - hole.scene.offset) < hole.scene.tweaks["progressSize"] * 1.4
        case .placing: isOver = grab != nil || length(pointer) < hole.scene.baseShadow * hole.scene.tweaks["bendRadius"] * 1.07
        default: return
        }
        if model.isPointerOver != isOver { model.isPointerOver = isOver }
        if let window, window.ignoresMouseEvents == isOver { window.ignoresMouseEvents = !isOver }
    }

    // MARK: Drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { isPointerInReach ? .copy : [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { isPointerInReach ? .copy : [] }
    override func draggingEnded(_ sender: NSDraggingInfo) { controller?.dropSessionEnded() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { controller?.accept(sender) ?? false }

    /// The picture under the pointer, so it can be seen falling in.
    func dragged(_ info: NSDraggingInfo, isPhoto: Bool) -> Dragged {
        var image: CGImage?
        var frame = NSRect.null
        info.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, stop in
            frame = item.draggingFrame
            for component in item.imageComponents ?? [] {
                if let picture = component.contents as? NSImage { image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                if let contents = component.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID { image = (contents as! CGImage) }
            }
            stop.pointee = true
        }
        if image == nil, isPhoto {
            image = NSImage(pasteboard: info.draggingPasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        let middle = convert(info.draggingLocation, from: nil)
        if frame.isNull || frame.width < 8 || frame.height < 8 { frame = NSRect(x: middle.x - 60, y: middle.y - 40, width: 120, height: 80) }
        if let image { // the browser's own drag picture can be padded or missing; keep the picture's shape
            let ratio = CGFloat(image.width) / CGFloat(max(image.height, 1))
            let longest = min(max(frame.width, frame.height), 170)
            let size = ratio > 1 ? CGSize(width: longest, height: longest / ratio) : CGSize(width: longest * ratio, height: longest)
            let center = frame.contains(middle) ? NSPoint(x: frame.midX, y: frame.midY) : middle
            frame = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        }
        return Dragged(image: image, frame: frame)
    }

    func swallow(_ thing: Dragged?) {
        let card = thing?.image ?? Self.linkCard
        let frame = thing?.image != nil ? thing!.frame : {
            let center = thing.map { NSPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? NSPoint(x: bounds.midX, y: bounds.maxY - 20)
            return NSRect(x: center.x - 66, y: center.y - 17, width: 132, height: 34)
        }()
        hole.swallow(card, from: SIMD2(Float(frame.midX - bounds.midX), Float(bounds.midY - frame.midY)), size: frame.size)
    }

    /// Stands in for links, which browsers drag as plain text.
    private static let linkCard: CGImage? = {
        let image = NSImage(size: NSSize(width: 264, height: 68), flipped: false) { rect in
            NSColor(white: 0.96, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 34, yRadius: 34).fill()
            NSColor(white: 0.45, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 22, y: 20, width: 28, height: 28)).fill()
            NSBezierPath(roundedRect: NSRect(x: 68, y: 28, width: 150, height: 12), xRadius: 6, yRadius: 6).fill()
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func mouseDown(with event: NSEvent) {
        if controller?.canMove == true { grab = event.locationInWindow } else { controller?.cancelTracked() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab, let window else { return }
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
        look(on: window.screen)
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil, let window else { return }
        grab = nil
        controller?.dropped(at: NSPoint(x: window.frame.midX, y: window.frame.midY))
    }
}

private final class PassthroughHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
