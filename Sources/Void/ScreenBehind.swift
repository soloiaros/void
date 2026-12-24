import AppKit
import Metal
import ScreenCaptureKit

/// A live picture of the patch of screen behind the void, so the void can bend it.
/// Optional: it needs the Screen Recording permission. Frames go straight to the graphics card and are never saved or sent.
final class ScreenBehind: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    private let device: MTLDevice
    private let frames = DispatchQueue(label: "app.void.screen")
    private let lock = NSLock()
    private var latest: MTLTexture?
    private var stream: SCStream?
    private var wanted: NSRect?
    private var generation = 0

    init(device: MTLDevice) { self.device = device }

    var texture: MTLTexture? { lock.withLock { latest } }

    /// Starts, moves or resizes the picture. `frame` is in AppKit screen coordinates.
    @MainActor func show(_ frame: NSRect, on screen: NSScreen) {
        guard Self.isAllowed, frame != wanted else { return }
        wanted = frame
        generation += 1
        let current = generation
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let configuration = Self.configuration(frame, screen)
        if let stream {
            stream.updateConfiguration(configuration) { _ in }
            return
        }
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let display = content.displays.first(where: { $0.displayID == id }), current == generation else { return }
            // Leaving Void itself out keeps the void from bending its own reflection.
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            guard (try? stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)) != nil else { return }
            self.stream = stream
            do { try await stream.startCapture() } catch { hide() }
            if current != generation, wanted == nil { try? await stream.stopCapture() }
        }
    }

    @MainActor func hide() {
        generation += 1
        wanted = nil
        lock.withLock { latest = nil }
        if let stream { stream.stopCapture { _ in } }
        stream = nil
    }

    private static func configuration(_ frame: NSRect, _ screen: NSScreen) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: frame.minX - screen.frame.minX, y: screen.frame.maxY - frame.maxY,
                                          width: frame.width, height: frame.height)
        configuration.width = Int(frame.width * screen.backingScaleFactor)
        configuration.height = Int(frame.height * screen.backingScaleFactor)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 40)
        configuration.queueDepth = 4
        configuration.showsCursor = false
        return configuration
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let surface = sample.imageBuffer.flatMap({ CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }) else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: IOSurfaceGetWidth(surface),
                                                                 height: IOSurfaceGetHeight(surface), mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0)
        lock.withLock { latest = texture }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { Task { @MainActor in self.hide() } }
}
