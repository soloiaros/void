import AppKit
import MetalKit

/// Draws the whirlpool. Values ease towards their targets, so state changes never jump.
final class VoidMetalView: MTKView, MTKViewDelegate {
    struct Uniforms { var time: Float = 0; var pull: Float = 0; var radius: Float = 0; var flash: Float = 0; var lens: Float = 0 }

    /// How far open the void is (0 hidden, 1 fills the view) and how hard it pulls.
    var targetRadius: Float = 0
    var targetPull: Float = 0

    /// The screen behind the void, when the user has allowed it.
    private(set) var behind: ScreenBehind?

    private var uniforms = Uniforms()
    private lazy var blank: MTLTexture? = device.flatMap {
        $0.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false))
    }
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var lastFrame = CACurrentMediaTime()
    private var swallowStart: CFTimeInterval?
    private let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init(size: CGFloat) {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size), device: device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
        autoResizeDrawable = true
        isPaused = true
        delegate = self
        queue = device?.makeCommandQueue()
        if let device {
            pipeline = Self.makePipeline(device)
            behind = ScreenBehind(device: device)
        }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private static func makePipeline(_ device: MTLDevice) -> MTLRenderPipelineState? {
        do {
            let library = try device.makeLibrary(source: voidShaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "voidVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "voidFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Void: the shader did not compile: \(error)")
            return nil
        }
    }

    func start() {
        lastFrame = CACurrentMediaTime()
        isPaused = false
    }

    func stop() {
        isPaused = true
        uniforms.radius = 0
        uniforms.pull = 0
        uniforms.lens = 0
        swallowStart = nil
        behind?.hide()
    }

    /// The gulp: the void clenches, then springs back open.
    func swallow() { swallowStart = CACurrentMediaTime() }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let step = Float(min(now - lastFrame, 0.05))
        lastFrame = now
        uniforms.time += step * (calm ? 0.25 : 1) * (1 + 1.6 * uniforms.pull)
        uniforms.pull += (targetPull - uniforms.pull) * min(step * 9, 1)
        uniforms.radius += (targetRadius - uniforms.radius) * min(step * 11, 1)
        let picture = behind?.texture
        uniforms.lens = picture == nil ? 0 : min(uniforms.lens + step * 6, 1)
        var shown = uniforms
        if let start = swallowStart {
            let t = Float((now - start) / 0.5)
            if t >= 1 { swallowStart = nil } else {
                shown.radius *= 1 - 0.45 * sin(t * .pi)
                shown.pull = 1
                shown.flash = sin(t * .pi)
            }
        }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = queue?.makeCommandBuffer() else { return }
        encode(shown, picture, pass, buffer)
        buffer.present(drawable)
        buffer.commit()
    }

    private func encode(_ values: Uniforms, _ screen: MTLTexture?, _ pass: MTLRenderPassDescriptor, _ buffer: MTLCommandBuffer) {
        guard let pipeline, let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = values
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&values, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(screen ?? blank, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// One still frame, for the app icon and for checking the look without a window.
    static func still(pixels: Int, pull: Float, radius: Float, time: Float = 21, over picture: CGImage? = nil) -> CGImage? {
        let view = VoidMetalView(size: 8)
        let screen = picture.flatMap { image in
            view.device.flatMap { try? MTKTextureLoader(device: $0).newTexture(cgImage: image, options: [.SRGB: false]) }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixels, height: pixels, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = view.device?.makeTexture(descriptor: descriptor), let buffer = view.queue?.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.encode(Uniforms(time: time, pull: pull, radius: radius, lens: screen == nil ? 0 : 1), screen, pass, buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        texture.getBytes(&bytes, bytesPerRow: pixels * 4, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}
