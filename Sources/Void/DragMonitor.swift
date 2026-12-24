import AppKit
import VoidCore

/// Notices when a photo, link or tab starts being dragged in a browser.
/// It watches mouse movement and the drag pasteboard. Until something is dropped on the void it only notes the address being
/// dragged, keeps it in memory, and forgets it at the next click.
@MainActor
final class DragMonitor {
    var onBegin: ((NSScreen, NSRunningApplication?) -> Void)?
    var onEnd: (() -> Void)?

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
    private var watchdog: Timer?
    private lazy var browsers = Self.installedBrowsers()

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
        watch(.leftMouseUp) { [weak self] _ in self?.ended() }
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
        guard !isDragging, event.timestamp - lastCheck > 0.05 else { return }
        lastCheck = event.timestamp
        let count = pasteboard.changeCount
        guard count != countBefore, let types = pasteboard.types, !types.isEmpty else { return }
        countBefore = count
        let app = Self.app(at: pressedAt) ?? NSWorkspace.shared.frontmostApplication
        guard isBrowser(app), DropReader.looksLikeMedia(types) else { return }

        isDragging = true
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        onBegin?(screen, app)
        // Some apps swallow the mouse-up that ends a drag, so the button state is checked as well.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if NSEvent.pressedMouseButtons & 1 == 0 { self?.ended() } }
        }
    }

    private func ended() {
        firstLook.stop()
        guard isDragging else { return }
        isDragging = false
        watchdog?.invalidate()
        watchdog = nil
        onEnd?()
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
        if browsers.contains(id) { return true }
        browsers = Self.installedBrowsers() // a browser may have been installed since launch
        return browsers.contains(id)
    }

    private static func installedBrowsers() -> Set<String> {
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        var ids = Set(apps.compactMap { Bundle(url: $0)?.bundleIdentifier })
        // Test runs may name one more app, so a drag can be tried without a real browser.
        if let extra = ProcessInfo.processInfo.environment["VOID_EXTRA_BROWSER"], Profile.name != nil { ids.insert(extra) }
        return ids
    }
}

/// Looks at the drag pasteboard every millisecond while a drag is starting, because the first address can be gone in five.
private final class FirstLook: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.void.firstlook", qos: .userInteractive)
    private let lock = NSLock()
    private var found: String?
    private var turn = 0

    var address: String? { lock.withLock { found } }

    func start(after count: Int) {
        let current = lock.withLock { turn += 1; found = nil; return turn }
        queue.async { [weak self] in
            let pasteboard = NSPasteboard(name: .drag)
            let deadline = Date(timeIntervalSinceNow: 3)
            while let self, lock.withLock({ self.turn == current }), Date() < deadline {
                // The change shows up slightly before the address does, so it keeps looking until there is one.
                if pasteboard.changeCount != count, let address = pasteboard.string(forType: .URL) {
                    return lock.withLock { if self.turn == current { self.found = address } }
                }
                usleep(1000)
            }
        }
    }

    func stop() { lock.withLock { turn += 1 } }
    func forget() { lock.withLock { turn += 1; found = nil } }
}
