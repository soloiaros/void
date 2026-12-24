import AppKit
import Metal
import ScreenCaptureKit

/// A live picture of the display behind the void, so the void can bend it. Needs the Screen Recording permission.
/// Frames go straight to the graphics card and are never saved or sent.
final class ScreenBehind: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Holding on to the sample keeps the capture from writing over it while it is being copied.
    final class Frame: @unchecked Sendable {
        let texture: MTLTexture
        private let sample: CMSampleBuffer
        init(texture: MTLTexture, sample: CMSampleBuffer) {
            self.texture = texture
            self.sample = sample
        }
    }

    private let device: MTLDevice
    private let frames = DispatchQueue(label: "app.void.screen", qos: .userInteractive)
    private let lock = NSLock()
    private var latest: Frame?
    private var isWatching = false
    private var stream: SCStream?
    private var display: CGDirectDisplayID?
    @MainActor private var filters: [CGDirectDisplayID: SCContentFilter] = [:]

    init(device: MTLDevice) { self.device = device }

    /// The newest frame, once.
    func take() -> Frame? {
        lock.withLock {
            defer { latest = nil }
            return latest
        }
    }

    /// Looking up displays and windows takes long enough to notice, so it is done before the void is needed.
    @MainActor func prepare(without window: NSWindow) async {
        guard Self.isAllowed else { return }
        let number = CGWindowID(window.windowNumber)
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return }
        // Without the void's own window, or it would bend its own reflection.
        let own = content.windows.filter { $0.windowID == number }
        let app = content.applications.filter { $0.processID == getpid() }
        filters = Dictionary(content.displays.map { display in
            (display.displayID, own.isEmpty ? SCContentFilter(display: display, excludingApplications: app, exceptingWindows: [])
                                            : SCContentFilter(display: display, excludingWindows: own))
        }, uniquingKeysWith: { first, _ in first })
    }

    @MainActor func show(_ screen: NSScreen, without window: NSWindow) {
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard Self.isAllowed, let id, id != display else { return }
        hide()
        display = id
        lock.withLock { isWatching = true }
        let size = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
        Task { @MainActor in
            if filters[id] == nil { await prepare(without: window) }
            guard let filter = filters[id], display == id, stream == nil else { return }
            let stream = SCStream(filter: filter, configuration: Self.configuration(size), delegate: self)
            guard (try? stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)) != nil else { return }
            self.stream = stream
            do { try await stream.startCapture() } catch {
                filters[id] = nil // out of date, so look everything up again next time
                if self.stream === stream { hide() }
            }
            if self.stream !== stream { try? await stream.stopCapture() }
        }
    }

    @MainActor func hide() {
        display = nil
        lock.withLock {
            latest = nil
            isWatching = false
        }
        stream?.stopCapture { _ in }
        stream = nil
    }

    private static func configuration(_ size: CGSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.displayP3
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 5
        configuration.showsCursor = false
        return configuration
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let surface = sample.imageBuffer.flatMap({ CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }) else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: IOSurfaceGetWidth(surface),
                                                                 height: IOSurfaceGetHeight(surface), mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0) else { return }
        lock.withLock { if isWatching { latest = Frame(texture: texture, sample: sample) } }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in if self.stream === stream { self.hide() } }
    }
}
