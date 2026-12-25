import AppKit
import MetalKit

/// The real void inside a window, over a picture instead of the screen, with one thing that can fall into it.
class VoidStage: NSView, MTKViewDelegate {
    let page = CALayer()
    let item = CALayer()
    var scene = VoidScene()
    /// Where the void is, in this view.
    private(set) var hole = CGPoint.zero

    private let renderer = VoidRenderer()
    private let metal: MTKView
    private var last = CACurrentMediaTime()

    init() {
        metal = MTKView(frame: .zero, device: renderer?.device)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(page)
        layer?.addSublayer(item)
        metal.layer?.isOpaque = false
        (metal.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        metal.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        metal.delegate = self
        addSubview(metal)
        scene.isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Sets out the picture, the thing to drop and the void. Call it when the size is known.
    func set(_ picture: CGImage?, item card: CGImage?, size: CGSize, hole: CGPoint) {
        page.frame = bounds
        page.contents = picture
        if let picture { renderer?.look(at: picture) }
        if let card { renderer?.item = renderer?.texture(from: card) }
        item.contents = card
        item.bounds = CGRect(origin: .zero, size: size)
        self.hole = hole
        let side = VoidScene.viewSide(diameter: CGFloat(scene.baseShadow) * 5.4, scene.tweaks) + max(size.width, size.height) * 2
        metal.frame = NSRect(x: hole.x - side / 2, y: hole.y - side / 2, width: side, height: side)
    }

    /// Moves the scene on, and says where the item is while it is still out: in points from the void with y down.
    func play(_ step: Float) -> SIMD2<Float>? { nil }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let step = Float(min(now - last, 0.05))
        last = now
        scene.hasScreen = true
        let held = play(step)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        item.isHidden = held == nil
        if let held { item.position = CGPoint(x: hole.x + CGFloat(held.x), y: hole.y - CGFloat(held.y)) }
        CATransaction.commit()
        guard let renderer, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = renderer.queue.makeCommandBuffer() else { return }
        let pixels = SIMD2(Float(drawable.texture.width), Float(drawable.texture.height))
        let frame = metal.frame
        let place = SIMD4(Float(frame.minX / bounds.width), Float((bounds.height - frame.maxY) / bounds.height),
                          Float(frame.width / bounds.width), Float(frame.height / bounds.height))
        renderer.draw(scene.uniforms(view: pixels, scale: pixels.x / Float(max(frame.width, 1)), screen: place), scene.tweaks, pass, buffer)
        buffer.present(drawable)
        buffer.commit()
    }
}
