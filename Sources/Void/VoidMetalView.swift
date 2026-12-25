import AppKit
import MetalKit
import VoidCore

/// Shows the void over the live screen and keeps its scene moving.
final class VoidMetalView: MTKView, MTKViewDelegate {
    var scene = VoidScene()
    /// Called before every frame, for things that follow the mouse.
    var onFrame: (() -> Void)?
    /// Hears what the scene does.
    var sound: VoidSound?

    private let renderer = VoidRenderer()
    private let behind: ScreenBehind?
    private var lastFrame = CACurrentMediaTime()

    init(size: CGFloat) {
        behind = renderer.map { ScreenBehind(device: $0.device) }
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size), device: renderer?.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
        // The same colours the screen is captured in, or the bent part would look tinted.
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        autoResizeDrawable = true
        isPaused = true
        delegate = self
        scene.isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func start() {
        guard isPaused else { return }
        preferredFramesPerSecond = window?.screen?.maximumFramesPerSecond ?? 60
        lastFrame = CACurrentMediaTime()
        isPaused = false
    }

    func stop() {
        isPaused = true
        sound?.hush()
        scene.reset()
        renderer?.item = nil
        renderer?.lookAway()
        behind?.hide()
    }

    /// Gets ready to bend the screen, so it starts as soon as the void opens.
    func prepare() {
        guard let window, let behind else { return }
        Task { await behind.prepare(without: window) }
    }

    /// Whether to watch the screen. Only an open void bends it; a long download shouldn't keep recording.
    func bends(_ wanted: Bool, on screen: NSScreen? = nil) {
        if wanted {
            if let window, let screen { behind?.show(screen, without: window) }
        } else {
            behind?.hide()
            renderer?.lookAway()
        }
    }

    func leaveOutWhatIsDragged() {
        guard let window, let behind else { return }
        Task { await behind.leaveOutWhatIsDragged(without: window) }
    }

    /// What the pointer carries, once macOS has shown it.
    var carried: DraggedPicture? { behind?.carried }

    /// Draws what is being dragged from now on. Where it is comes from `scene.held`.
    func hold(_ image: CGImage) { renderer?.item = renderer?.texture(from: image) }

    /// Pulls a picture in from `point`, in points from the middle with y down.
    func swallow(_ image: CGImage?, from point: SIMD2<Float>, size: CGSize) {
        if let image { hold(image) }
        scene.swallow(from: point, half: SIMD2(Float(size.width), Float(size.height)) / 2)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        onFrame?()
        guard let renderer, let layer = layer as? CAMetalLayer, renderer.start() else { return }
        let now = CACurrentMediaTime()
        let step = Float(min(now - lastFrame, 0.05))
        lastFrame = now
        let frame = behind?.take()
        scene.hasScreen = renderer.hasScreen || frame != nil
        scene.step(step)
        listen()
        let pixels = SIMD2(Float(drawableSize.width), Float(drawableSize.height))
        guard pixels.x > 1, pixels.y > 1 else { return renderer.skip() }
        let uniforms = scene.uniforms(view: pixels, scale: pixels.x / Float(max(bounds.width, 1)), screen: place)
        var done: (@Sendable (MTLCommandBuffer) -> Void)?
        #if DEBUG
        if ProcessInfo.processInfo.environment["VOID_TIMING"] != nil {
            let shadow = scene.shadow, lens = scene.hasScreen
            done = { print(String(format: "%.3f %.2f %.1f %d", CACurrentMediaTime(), ($0.gpuEndTime - $0.gpuStartTime) * 1000, shadow, lens ? 1 : 0)) }
        }
        #endif
        renderer.present(on: layer, uniforms, scene.tweaks, seeing: frame, done: done)
        if scene.hasScreen, scene.isDoneBending { bends(false) }
    }

    private func listen() {
        guard let sound else { return }
        var voice = scene.voice
        let place = place
        voice.side = (place.x + place.z / 2) * 2 - 1
        sound.follow(voice)
    }

    /// Where this view sits on its display, as fractions from the top left.
    private var place: SIMD4<Float> {
        guard let window, let screen = window.screen?.frame else { return SIMD4(0, 0, 1, 1) }
        let frame = window.frame
        return SIMD4(Float((frame.minX - screen.minX) / screen.width), Float((screen.maxY - frame.maxY) / screen.height),
                     Float(frame.width / screen.width), Float(frame.height / screen.height))
    }
}
