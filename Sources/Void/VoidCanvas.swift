import AppKit
import SwiftUI
import VoidCore

/// The void's surface: takes drops, moves when placing, cancels on click while working.
final class VoidCanvas: NSView {
    /// What is being dragged: its picture, how large that is, and where its middle is from the pointer, in points with y down.
    struct Dragged {
        var image: CGImage
        var size: CGSize
        var offset: SIMD2<Float>
        var isStandIn = false // a card, until the real picture turns up
    }

    /// Room around the void for the whole of what is being pulled in.
    static let margin: CGFloat = 120
    /// The longest side of something the void has hold of, or it would not fit in this view. Larger things shrink to it on the way.
    private static let longest: CGFloat = 170

    weak var controller: VoidController?
    private let model: VoidModel
    private let hole = VoidMetalView(size: 400)
    private var grab: NSPoint?
    private var dragged: Dragged?   // known once the drag has come over this view
    private var original: [NSDraggingImageComponent] = []
    private var isNear = false      // the drag has come in reach and not left again
    private var heldSince = 0.0
    private var isHolding = false   // the void draws it, and the system's own picture of it is hidden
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
        hole.scene.unit = VoidScene.unit(diameter: diameter)
        model.holeRadius = CGFloat(hole.scene.holeRadius)
    }

    /// Only the open void bends the screen; the small progress ring doesn't need to.
    func look(on screen: NSScreen?) {
        switch model.mode {
        case .placing, .inviting, .swallowing: hole.bends(true, on: screen)
        default: break
        }
    }

    func leaveOutWhatIsDragged() { hole.leaveOutWhatIsDragged() }

    var sound: VoidSound? {
        get { hole.sound }
        set { hole.sound = newValue }
    }

    var fallTime: Double { Double(hole.scene.fallTime) }

    func rest() { hole.stop() }
    func prepare() { hole.prepare() }

    // MARK: Following the pointer

    /// From the middle of the view, in points with y down.
    private var pointer: SIMD2<Float> { offset(of: NSEvent.mouseLocation) }

    private func offset(of mouse: NSPoint) -> SIMD2<Float> {
        guard let frame = window?.frame else { return SIMD2(repeating: .infinity) }
        return SIMD2(Float(mouse.x - frame.midX), Float(frame.midY - mouse.y))
    }

    /// A little past the edge of the bending, so whatever is let go where the screen looks bent falls in.
    private var reach: Float { hole.scene.unit * VoidScene.extent(hole.scene.tweaks) * 1.36 }

    /// Close enough for the void to take hold of what is let go.
    func isInReach(_ place: NSPoint) -> Bool { length(offset(of: place)) < reach }
    private var isPointerInReach: Bool { length(pointer) < reach }

    private func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

    private func followPointer() {
        hole.scene.pointer = pointer
        let isOver: Bool
        switch model.mode {
        case .inviting:
            if isHolding, let dragged { hole.scene.held = item(dragged) }
            isOver = isPointerInReach // further out, a drop belongs to whatever is underneath
        case .working: isOver = length(pointer - hole.scene.offset) < hole.scene.tweaks["progressSize"] * 1.4
        case .placing: isOver = grab != nil || length(pointer) < max(hole.scene.unit * hole.scene.tweaks["bendRadius"] * 1.07, hole.scene.holeRadius)
        default: return
        }
        if model.isPointerOver != isOver { model.isPointerOver = isOver }
        if let window, window.ignoresMouseEvents == isOver { window.ignoresMouseEvents = !isOver }
    }

    // MARK: Drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragged = nil
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isPointerInReach else {
            wentAway()
            letGo(sender)
            return []
        }
        if dragged == nil {
            dragged = look(at: sender)
            isNear = true
            VoidLog.drag("came in reach, allows \(sender.draggingSourceOperationMask.rawValue)")
            controller?.cameInReach(sender.draggingPasteboard)
        }
        if dragged?.isStandIn == true, hole.carried != nil {
            let thing = look(at: sender)
            dragged = thing
            if isHolding { hole.hold(thing.image) }
        }
        if let dragged, model.mode == .inviting {
            if hole.scene.grip(on: item(dragged)) > 0 { hold(dragged, sender) } else { letGo(sender) }
        }
        // Answering with something the browser doesn't allow would refuse the drop.
        let allowed = sender.draggingSourceOperationMask
        return [.copy, .link, .generic].first { allowed.contains($0) } ?? .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        wentAway()
        letGo(sender)
    }

    private func wentAway() {
        guard isNear else { return }
        isNear = false
        VoidLog.drag("went out of reach")
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        letGo(nil)
        dragged = nil
        isNear = false
        controller?.dropSessionEnded(at: window?.convertPoint(toScreen: sender.draggingLocation) ?? NSEvent.mouseLocation)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { controller?.accept(sender) ?? false }

    private func item(_ thing: Dragged) -> VoidScene.Item {
        // From its own size to one that fits, in a quarter of a second, so nothing changes size all of a sudden.
        let fits = min(Self.longest / max(thing.size.width, thing.size.height, 1), 1)
        let way = isHolding ? min((CACurrentMediaTime() - heldSince) / 0.25, 1) : 0, scale = Float(1 + (fits - 1) * way * way * (3 - 2 * way))
        return VoidScene.Item(middle: pointer + thing.offset * scale, half: SIMD2(Float(thing.size.width), Float(thing.size.height)) / 2 * scale)
    }

    /// Takes over drawing what is dragged, so it can be pulled out of shape. The system's own picture lies on top of everything
    /// and never bends, so it is swapped for an empty one meanwhile.
    private func hold(_ thing: Dragged, _ info: NSDraggingInfo) {
        guard !isHolding else { return }
        isHolding = true
        heldSince = CACurrentMediaTime()
        hole.hold(thing.image)
        hole.scene.held = item(thing)
        firstItem(info) { item in
            self.original = item.imageComponents ?? []
            item.setDraggingFrame(item.draggingFrame, contents: NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true })
        }
    }

    /// Hands the drawing back to the system when the drag moves away again.
    private func letGo(_ info: NSDraggingInfo?) {
        guard isHolding else { return }
        isHolding = false
        hole.scene.held = nil
        let original = original
        if let info, !original.isEmpty { firstItem(info) { $0.imageComponentsProvider = { original } } }
        self.original = []
    }

    private func firstItem(_ info: NSDraggingInfo, _ body: @escaping (NSDraggingItem) -> Void) {
        info.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, stop in
            body(item)
            stop.pointee = true
        }
    }

    /// Finds the picture under the pointer. Links often have none worth showing, so they get a card.
    private func look(at info: NSDraggingInfo) -> Dragged {
        var image: CGImage?, carried: DraggedPicture?
        var frame = NSRect.null
        firstItem(info) { item in
            frame = item.draggingFrame
            for component in item.imageComponents ?? [] {
                if let picture = component.contents as? NSImage { image = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                if let contents = component.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID { image = (contents as! CGImage) }
            }
        }
        var source = "the drag"
        // Browsers show a link as one line of small text, which would only be a smudge once it bends.
        let isLine = !frame.isNull && frame.height < 28
        if image == nil, !isLine {
            source = "the screen"
            carried = hole.carried
            image = carried?.image
            if image == nil, info.draggingPasteboard.availableType(from: [.tiff, .png]) != nil {
                source = "the browser" // which can take a tenth of a second
                image = NSImage(pasteboard: info.draggingPasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
        }
        let found = image.map { "\($0.width) x \($0.height) from \(source)" } ?? (isLine ? "a card, for a link" : "none")
        VoidLog.drag("picture: \(found), shown at \(frame.width) x \(frame.height)")
        guard let image else { return Dragged(image: Self.linkCard, size: CGSize(width: 132, height: 34), offset: SIMD2(0, 0), isStandIn: !isLine) }
        // The browser's own drag picture can be padded or missing; keep the picture's shape.
        let ratio = CGFloat(image.width) / CGFloat(max(image.height, 1))
        let longest = max(frame.isNull ? 120 : max(frame.width, frame.height), 16)
        let size = carried?.size(near: frame.isNull ? .zero : frame.size)
            ?? (ratio > 1 ? CGSize(width: longest, height: longest / ratio) : CGSize(width: longest * ratio, height: longest))
        VoidLog.drag("drawn at \(Int(size.width)) x \(Int(size.height))")
        let mouse = convert(info.draggingLocation, from: nil)
        let offset = frame.contains(mouse) ? SIMD2(Float(frame.midX - mouse.x), Float(mouse.y - frame.midY)) : SIMD2(0, 0)
        return Dragged(image: image, size: size, offset: offset)
    }

    /// Lets what was dropped fall in. A link that came another way falls in as a card.
    func swallow() {
        if let dragged {
            let last = hole.scene.held ?? item(dragged)
            hole.swallow(isHolding ? nil : dragged.image, from: last.middle, size: CGSize(width: Double(last.half.x) * 2, height: Double(last.half.y) * 2))
        } else {
            hole.swallow(Self.linkCard, from: SIMD2(0, -Float(bounds.height) / 2 + 20), size: CGSize(width: 132, height: 34))
        }
        isHolding = false
        dragged = nil
    }

    /// Stands in for links, which browsers drag as plain text.
    private static let linkCard: CGImage = {
        let image = NSImage(size: NSSize(width: 264, height: 68), flipped: false) { rect in
            NSColor(white: 0.96, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 34, yRadius: 34).fill()
            NSColor(white: 0.45, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 22, y: 20, width: 28, height: 28)).fill()
            NSBezierPath(roundedRect: NSRect(x: 68, y: 28, width: 150, height: 12), xRadius: 6, yRadius: 6).fill()
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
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
