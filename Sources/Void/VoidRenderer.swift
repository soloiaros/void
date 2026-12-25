import AppKit
import MetalKit
import VoidCore

/// Turns a `VoidScene` into pixels, on screen or into an image.
///
/// Drawing on screen happens on a queue of its own. Getting hold of the next picture to draw into can take up to a second when the Mac
/// is busy, and the main thread has drags to answer: a browser that waits too long for one gives up on the drop.
final class VoidRenderer: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let blank: MTLTexture
    private let line = DispatchQueue(label: "app.void.draw", qos: .userInteractive)
    private let flights = DispatchSemaphore(value: 2) // frames on their way to the screen
    private var screen: MTLTexture?   // the display, with smaller copies for the parts the lens squeezes; only used on `line`
    @MainActor var item: MTLTexture?
    @MainActor private(set) var hasScreen = false

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let blank = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false))
        else { return nil }
        do {
            var source = voidShaderSource
            #if DEBUG // lets the shader be tuned without building again
            if let file = ProcessInfo.processInfo.environment["VOID_SHADER"] { source = try String(contentsOfFile: file, encoding: .utf8) }
            #endif
            let library = try device.makeLibrary(source: Tweak.metal + source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "voidVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "voidFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("Void: the shader did not compile: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        self.blank = blank
    }

    /// Starts a new frame, unless the graphics card is still behind with earlier ones. `present` or `skip` has to follow.
    func start() -> Bool { flights.wait(timeout: .now()) == .success }
    func skip() { flights.signal() }

    @MainActor func present(on layer: CAMetalLayer, _ uniforms: VoidScene.Uniforms, _ tweaks: TweakValues, seeing frame: ScreenBehind.Frame? = nil,
                            done: (@Sendable (MTLCommandBuffer) -> Void)? = nil) {
        if frame != nil { hasScreen = true }
        nonisolated(unsafe) let layer = layer, item = item
        line.async { [self] in
            guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return skip() }
            if let frame { look(at: frame.texture, buffer) }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            draw(uniforms, tweaks, item, pass, buffer)
            buffer.addCompletedHandler { [self] in
                withExtendedLifetime(frame) {}
                skip()
                done?($0)
            }
            buffer.present(drawable)
            buffer.commit()
        }
    }

    /// Takes a new picture of the display. Copying it lets the capture buffer be reused straight away.
    private func look(at picture: MTLTexture, _ buffer: MTLCommandBuffer) {
        if screen?.width != picture.width || screen?.height != picture.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: picture.width,
                                                                     height: picture.height, mipmapped: true)
            descriptor.storageMode = .private
            descriptor.usage = [.shaderRead, .renderTarget]
            screen = device.makeTexture(descriptor: descriptor)
        }
        guard let screen, let blit = buffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: picture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: picture.width, height: picture.height, depth: 1),
                  to: screen, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.generateMipmaps(for: screen)
        blit.endEncoding()
    }

    @MainActor func lookAway() {
        hasScreen = false
        line.async { self.screen = nil }
    }

    private func draw(_ uniforms: VoidScene.Uniforms, _ tweaks: TweakValues, _ item: MTLTexture?, _ pass: MTLRenderPassDescriptor, _ buffer: MTLCommandBuffer) {
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = uniforms
        if screen == nil { values.hasScreen = 0 }
        if item == nil { values.itemShown = 0 }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&values, length: MemoryLayout<VoidScene.Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(tweaks.floats, length: MemoryLayout<Float>.stride * tweaks.floats.count, index: 1)
        encoder.setFragmentTexture(screen ?? blank, index: 0)
        encoder.setFragmentTexture(item ?? blank, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // MARK: Pictures

    /// Redraws any image as plain premultiplied BGRA, no larger than needed.
    func texture(from image: CGImage, longest: Int = 512) -> MTLTexture? {
        let ratio = min(Double(longest) / Double(max(image.width, image.height)), 1)
        let width = max(Int(Double(image.width) * ratio), 1), height = max(Int(Double(image.height) * ratio), 1)
        guard let context = Self.context(width, height), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Smaller copies as well, for the parts that are drawn out thin.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        if texture.mipmapLevelCount > 1, let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        return texture
    }

    /// One frame as an image: for the app icon, and for checking the look without a window.
    @MainActor func image(_ uniforms: VoidScene.Uniforms, _ tweaks: TweakValues) -> CGImage? {
        let width = Int(uniforms.view.x), height = Int(uniforms.view.y)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer(),
              let context = Self.context(width, height), let data = context.data else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let item = item
        line.sync { draw(uniforms, tweaks, item, pass, buffer) }
        buffer.commit()
        buffer.waitUntilCompleted()
        texture.getBytes(data, bytesPerRow: context.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return context.makeImage()
    }

    /// Uses a still picture in place of the live screen.
    @MainActor func look(at image: CGImage) {
        guard let texture = texture(from: image, longest: .max), let buffer = queue.makeCommandBuffer() else { return }
        line.sync { look(at: texture, buffer) }
        hasScreen = true
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.displayP3)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
}
