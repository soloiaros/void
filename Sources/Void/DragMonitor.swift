import AppKit
import VoidCore

/// Notices when a photo, link or tab starts being dragged in a browser.
/// It watches mouse movement and the drag pasteboard. Until something comes close to the void it only notes the address being
/// dragged, keeps it in memory, and forgets it at the next click.
@MainActor
final class DragMonitor {
    var onBegin: ((NSScreen, NSRunningApplication?) -> Void)?
    /// The drag went over to another display.
    var onScreen: ((NSScreen) -> Void)?
    /// Where it was let go. The pointer has often moved on by the time that is known.
    var onEnd: ((NSPoint) -> Void)?

    /// The first address this drag put on the pasteboard. See `DropReader.replacedLink`.
    var firstAddress: String? { firstLook.address }

    private let pasteboard = NSPasteboard(name: .drag)
    private let firstLook = FirstLook()
    private var isPressed = false
    private var monitors: [Any] = []
    private var countBefore = 0
    private var pressedAt = NSPoint.zero
    private var lastCheck = 0.0
    private var isDragging = false
    private var screen: NSScreen? // the one the drag is on
    private var watchdog: Timer?
    private var browsers = installedBrowsers() // looked up ahead of time, as it takes long enough to notice

    func start() {
        countBefore = pasteboard.changeCount
        watch(.leftMouseDown) { [weak self] _ in
            guard let self else { return }
            countBefore = pasteboard.changeCount
            pressedAt = NSEvent.mouseLocation
            isPressed = true
            firstLook.forget()
        }
        watch(.leftMouseDragged) { [weak self] event in self?.moved(event) }
        watch(.leftMouseUp) { [weak self] event in self?.ended(at: event.locationInWindow) } // of no window, so on the screen
    }

    private func watch(_ mask: NSEvent.EventTypeMask, _ handler: @escaping @MainActor (NSEvent) -> Void) {
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in MainActor.assumeIsolated { handler(event) } }
        if let monitor { monitors.append(monitor) }
    }

    private func moved(_ event: NSEvent) {
        if isPressed {
            isPressed = false
            firstLook.start(after: countBefore)
        }
        guard !isDragging, event.timestamp - lastCheck > (firstLook.isWaiting ? 0.01 : 0.05) else { return }
        lastCheck = event.timestamp
        let count = pasteboard.changeCount
        guard count != countBefore else { return }
        firstLook.look()
        guard firstLook.isSettled, let types = pasteboard.types, !types.isEmpty else { return }
        countBefore = count
        let app = Self.app(at: pressedAt) ?? NSWorkspace.shared.frontmostApplication
        guard isBrowser(app) else { return }
        guard DropReader.looksLikeMedia(types) else {
            VoidLog.drag("left alone, it holds \(types.map(\.rawValue).joined(separator: ", "))")
            return
        }

        isDragging = true
        guard let screen = Self.screenUnderMouse else { return }
        self.screen = screen
        onBegin?(screen, app)
        // Some apps swallow the mouse-up that ends a drag, so the button state is checked as well.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 { self.ended() } else if let now = Self.screenUnderMouse, now != self.screen {
                    self.screen = now
                    self.onScreen?(now)
                }
            }
        }
    }

    private static var screenUnderMouse: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private func ended(at place: NSPoint = NSEvent.mouseLocation) {
        firstLook.stop()
        guard isDragging else { return }
        isDragging = false
        watchdog?.invalidate()
        watchdog = nil
        onEnd?(place)
    }

    /// The app whose window the drag started in. That window doesn't have to be the active one.
    private static func app(at point: NSPoint) -> NSRunningApplication? {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let spot = CGPoint(x: point.x, y: top - point.y)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for window in windows where window[kCGWindowLayer] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.contains(spot), let owner = window[kCGWindowOwnerPID] as? pid_t else { continue }
            return NSRunningApplication(processIdentifier: owner)
        }
        return nil
    }

    private func isBrowser(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        if DropReader.isBrowser(id, among: browsers) { return true }
        browsers = Self.installedBrowsers() // a browser may have been installed since launch
        return DropReader.isBrowser(id, among: browsers)
    }

    private static func installedBrowsers() -> Set<String> {
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        var ids = Set(apps.compactMap { Bundle(url: $0)?.bundleIdentifier })
        // Test runs may name one more app, so a drag can be tried without a real browser.
        if let extra = ProcessInfo.processInfo.environment["VOID_EXTRA_BROWSER"], Profile.name != nil { ids.insert(extra) }
        return ids
    }
}
