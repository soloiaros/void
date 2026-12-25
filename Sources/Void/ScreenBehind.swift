import AppKit
import Metal
import ScreenCaptureKit
import VoidCore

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
    private var hasFrames = false
    private var stream: SCStream?
    private var hasStarted = false // until then, a new filter is lost
    private var display: CGDirectDisplayID?
    @MainActor private var filters: [CGDirectDisplayID: SCContentFilter] = [:]
    /// What the pointer carries, as macOS shows it. Browsers rarely hand that picture over, or take a while to.
    @MainActor private(set) var carried: DraggedPicture?
    @MainActor private var search = 0 // the latest look for it; an earlier one stops

    /// Now and then macOS never answers a question about the screen. This stops waiting, so it can be asked again.
    @MainActor private final class Answer<Value> {
        private var waiting: CheckedContinuation<Value?, Never>?

        static func to(_ question: @escaping @MainActor () async -> Value?, within limit: Duration) async -> Value? {
            let answer = Answer()
            return await withCheckedContinuation { waiting in
                answer.waiting = waiting
                Task { answer.settle(await question()) }
                Task {
                    try? await Task.sleep(for: limit)
                    answer.settle(nil)
                }
            }
        }

        private func settle(_ value: Value?) {
            waiting?.resume(returning: value)
            waiting = nil
        }
    }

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
        lock.withLock {
            isWatching = true
            hasFrames = false
        }
        let size = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
        Task { @MainActor in
            if filters[id] == nil { await prepare(without: window) }
            guard let filter = filters[id], display == id, stream == nil else { return }
            let stream = SCStream(filter: filter, configuration: Self.configuration(size), delegate: self)
            guard (try? stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames)) != nil else { return }
            self.stream = stream
            do {
                try await stream.startCapture()
                if self.stream === stream { hasStarted = true }
            } catch {
                filters[id] = nil // out of date, so look everything up again next time
                if self.stream === stream { hide() }
            }
            if self.stream !== stream { try? await stream.stopCapture() }
        }
    }

    /// Leaves out the picture that follows the pointer during a drag. Otherwise the void bends that as well,
    /// and a ghost trails behind the real thing. macOS puts the picture up shortly after the drag begins, and the capture
    /// can take more than a second to start, so this keeps looking for as long as the void is open.
    @MainActor func leaveOutWhatIsDragged(without window: NSWindow) async {
        search += 1
        carried = nil
        let mine = search, own = CGWindowID(window.windowNumber), began = ContinuousClock.now
        var content: SCShareableContent?, isLeftOut = false, patience = Duration.milliseconds(400)
        while search == mine, let id = display {
            let dragged = Self.draggedWindows()
            if !dragged.isEmpty, content?.windows.contains(where: { dragged.contains($0.windowID) }) != true {
                content = await Answer.to({ try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }, within: patience)
                if content == nil { patience *= 2 } // a busy Mac may just need longer
                let pictures = content?.windows.filter { dragged.contains($0.windowID) } ?? []
                if let largest = pictures.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                    Task { // on its own, as leaving it out is more urgent
                        if let picture = await Self.picture(of: largest), search == mine { carried = picture }
                    }
                }
            }
            // Frames prove the capture is running, even when macOS hasn't said so yet.
            let isSure = hasStarted
            if let stream, isSure || lock.withLock({ hasFrames }), let content, let screen = content.displays.first(where: { $0.displayID == id }) {
                let hidden = content.windows.filter { $0.windowID == own || dragged.contains($0.windowID) }
                let found = hidden.count { $0.windowID != own }
                let filter = SCContentFilter(display: screen, excludingWindows: hidden)
                if found > 0, await Answer.to({ (try? await stream.updateContentFilter(filter)) != nil }, within: .seconds(1)) == true {
                    if !isLeftOut { VoidLog.drag("left \(found) of \(dragged.count) dragged pictures out of the screen behind") }
                    isLeftOut = true
                    if isSure { return } // or else once more, as a filter that comes too early is lost
                }
            }
            // Often at first, then only now and then: some drags have no picture at all.
            try? await Task.sleep(for: .milliseconds(!isLeftOut && ContinuousClock.now - began < .seconds(2) ? 60 : 300))
        }
        if search == mine, !isLeftOut { VoidLog.drag("found no dragged picture to leave out") }
    }

    private static func picture(of window: SCWindow) async -> DraggedPicture? {
        let longest = max(window.frame.width, window.frame.height)
        guard longest > 1 else { return nil }
        let scale = min(2, 1024 / longest)
        let configuration = SCStreamConfiguration()
        configuration.width = max(Int(window.frame.width * scale), 1)
        configuration.height = max(Int(window.frame.height * scale), 1)
        configuration.colorSpaceName = CGColorSpace.displayP3
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                                configuration: configuration)
        return image.flatMap { DraggedPicture(window: $0, scale: scale) }
    }

    /// Windows on the level macOS keeps for what is being dragged.
    private static func draggedWindows() -> Set<CGWindowID> {
        let level = Int(CGWindowLevelForKey(.draggingWindow))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return Set(windows.filter { $0[kCGWindowLayer] as? Int == level }.compactMap { $0[kCGWindowNumber] as? CGWindowID })
    }

    @MainActor func hide() {
        display = nil
        lock.withLock {
            latest = nil
            isWatching = false
        }
        stream?.stopCapture { _ in }
        stream = nil
        hasStarted = false
        carried = nil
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
        lock.withLock {
            guard isWatching else { return }
            latest = Frame(texture: texture, sample: sample)
            hasFrames = true
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in if self.stream === stream { self.hide() } }
    }
}
