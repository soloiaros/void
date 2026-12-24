import AppKit
import SwiftUI
import VoidCore

/// Owns the floating void: when it shows, where it sits, and what it does with a drop.
@MainActor
final class VoidController {
    private let settings: VoidSettings
    private let downloads: DownloadManager
    private let model = VoidModel()
    private let panel: VoidPanel
    private let canvas: VoidCanvas

    private var screen: NSScreen?
    private var sourceApp: NSRunningApplication?
    private var tracked: UUID?
    private var isPlacing = false
    private var isInviting = false
    private let gulpSound = NSSound(named: "Bottle")
    private var showing = 0 // changes on every new state, so a late timer can tell it is out of date

    init(settings: VoidSettings, downloads: DownloadManager) {
        self.settings = settings
        self.downloads = downloads
        canvas = VoidCanvas(model: model)
        panel = VoidPanel(canvas)
        canvas.controller = self
    }

    // MARK: Drags from a browser

    func dragBegan(on screen: NSScreen, from app: NSRunningApplication?) {
        guard !settings.isPaused else { return }
        self.screen = screen
        sourceApp = app
        isInviting = true
        show(.inviting)
    }

    func dragEnded() {
        guard isInviting else { return }
        // Released over the void: a drop is on its way, and `dropSessionEnded` follows it however slow the browser is.
        let isOverVoid = panel.frame.contains(NSEvent.mouseLocation)
        after(isOverVoid ? 5 : 0.3) { [weak self] in self?.dropSessionEnded() }
    }

    /// The drag is over for good. If it ended in a drop, `accept` has already moved things on.
    func dropSessionEnded() {
        guard isInviting else { return }
        isInviting = false
        settleDown()
    }

    func hover(_ isOver: Bool) {
        guard isInviting else { return }
        show(isOver ? .hovering : .inviting)
    }

    func accept(_ info: NSDraggingInfo) -> Bool {
        var payload = DropReader.read(info.draggingPasteboard)
        let promises = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        guard !payload.isEmpty || !promises.isEmpty else { return false }
        isInviting = false
        gulp()

        // Only photos can be missing the page they came from; a link or tab already is the page.
        let isPhoto = payload.isPhoto || payload.isEmpty
        let copy = BrowserCopy.receive(isPhoto ? promises.first : nil)
        let app = sourceApp
        Task {
            if isPhoto {
                async let tab = BrowserTab.front(of: app)
                payload.browserCopy = await copy.value
                if let tab = await tab {
                    if payload.page == nil { payload.page = tab.url }
                    if payload.pageTitle == nil { payload.pageTitle = tab.title }
                }
            }
            begin(payload)
        }
        return true
    }

    /// Links that arrive another way, such as the Services menu.
    func swallow(_ link: URL) {
        screen = NSScreen.main
        gulp()
        begin(DropPayload(link: link))
    }

    private func gulp() {
        // Waking the audio hardware can take half a second, so it must not hold up the drop.
        if settings.playsSound, let gulpSound { DispatchQueue.global(qos: .userInitiated).async { gulpSound.play() } }
        show(.swallowing)
        canvas.swallow()
    }

    private func begin(_ payload: DropPayload) {
        guard !payload.isEmpty else {
            show(.failed("Nothing to save in that drop"))
            return hide(after: 3)
        }
        let id = downloads.add(payload)
        tracked = id
        after(0.5) { [weak self] in
            // A small file can be finished before the gulp is.
            guard let self, tracked == id, let record = downloads.record(id) else { return }
            if record.status.isActive { show(.working(downloads.progress[id])) } else { showResult(record) }
        }
    }

    // MARK: Progress and results

    func progressChanged() {
        guard let tracked, case .working = model.mode else { return }
        guard downloads.record(tracked) != nil else { // removed from the history while it was running
            self.tracked = nil
            return hide()
        }
        model.mode = .working(downloads.progress[tracked])
    }

    func finished(_ record: DownloadRecord) {
        // While the void is still swallowing, `begin` shows the result once the gulp is over.
        guard record.id == tracked, model.mode != .swallowing else { return }
        showResult(record)
    }

    private func showResult(_ record: DownloadRecord) {
        guard !isInviting, !isPlacing else {
            tracked = nil
            return
        }
        tracked = nil
        switch record.status {
        case .done:
            show(.succeeded(original: record.isOriginal))
            hide(after: 1.3)
        case .failed:
            show(.failed(record.failureReason ?? "The download failed"))
            hide(after: 4)
        default:
            hide()
        }
    }

    func cancelTracked() {
        guard case .working = model.mode, let tracked else { return }
        downloads.cancel(tracked)
    }

    // MARK: Placement

    func beginPlacing(on screen: NSScreen?) {
        isPlacing = true
        self.screen = screen ?? NSScreen.main
        show(.placing)
    }

    func endPlacing() {
        guard isPlacing else { return }
        isPlacing = false
        settleDown()
    }

    func sizeChanged() { if isPlacing { show(.placing) } }

    var canMove: Bool { model.mode == .placing }

    func dropped(at frame: NSRect) {
        guard let screen = panel.screen ?? self.screen else { return }
        self.screen = screen
        let area = screen.visibleFrame
        let width = max(area.width - frame.width, 1), height = max(area.height - frame.height, 1)
        settings.anchor = VoidAnchor(x: (frame.minX - area.minX) / width, y: (frame.minY - area.minY) / height)
            .snapped(width: width, height: height)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(self.frame(for: frame.size), display: true)
        }
        canvas.look(behind: self.frame(for: frame.size), on: screen, model.mode)
    }

    // MARK: Showing and hiding

    /// Goes back to whatever is still true once a drag or the dropdown is over.
    private func settleDown() {
        if isPlacing { return show(.placing) }
        if let tracked, let record = downloads.record(tracked), record.status.isActive {
            return show(.working(downloads.progress[tracked]))
        }
        hide()
    }

    private func show(_ mode: VoidModel.Mode) {
        showing += 1
        model.diameter = settings.size.diameter
        model.mode = mode
        let size: CGSize
        switch mode {
        case .working, .succeeded: size = CGSize(width: 68, height: 68)
        case .failed: size = CGSize(width: 270, height: 84)
        default: size = CGSize(width: settings.size.diameter * 1.25, height: settings.size.diameter * 1.25)
        }
        // Results are only there to be read, so clicks go through to the app underneath.
        switch mode {
        case .failed, .succeeded: panel.ignoresMouseEvents = true
        default: panel.ignoresMouseEvents = false
        }
        panel.setFrame(frame(for: size), display: true)
        canvas.look(behind: panel.frame, on: panel.screen ?? screen, mode)
        canvas.apply(mode)
        panel.orderFrontRegardless()
    }

    private func hide(after delay: Double) {
        after(delay) { [weak self] in self?.settleDown() }
    }

    private func hide() {
        showing += 1
        model.mode = .hidden
        panel.ignoresMouseEvents = true
        canvas.apply(.hidden)
        after(0.35) { [weak self] in
            self?.panel.orderOut(nil)
            self?.canvas.rest()
        }
    }

    /// Runs later, unless the void has moved on to something else by then.
    private func after(_ delay: Double, _ action: @escaping @MainActor () -> Void) {
        let ticket = showing
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            if self?.showing == ticket { action() }
        }
    }

    private func frame(for size: CGSize) -> NSRect {
        // The remembered display may be gone; the anchor is relative, so any display works.
        let current = screen.flatMap { NSScreen.screens.contains($0) ? $0 : nil } ?? NSScreen.main ?? NSScreen.screens.first
        let area = current?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        return NSRect(x: area.minX + (area.width - size.width) * settings.anchor.x,
                      y: area.minY + (area.height - size.height) * settings.anchor.y, width: size.width, height: size.height)
    }
}

extension VoidSize {
    var diameter: CGFloat {
        switch self {
        case .small: 110
        case .medium: 150
        case .large: 200
        }
    }

    var label: String { rawValue.capitalized }
}

/// Floats above every app and Space, and never takes focus.
final class VoidPanel: NSPanel {
    init(_ content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = content
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        title = "Void"
    }

    override var canBecomeKey: Bool { false }
}

/// The void's surface: takes drops, moves when placing, cancels on click while working.
final class VoidCanvas: NSView {
    weak var controller: VoidController?
    private let model: VoidModel
    private let swirl = VoidMetalView(size: 200)
    private var grab: NSPoint?

    init(model: VoidModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        wantsLayer = true
        let overlay = PassthroughHost(rootView: VoidOverlay(model: model))
        for view in [swirl, overlay] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        registerForDraggedTypes([.URL, .html, .fileURL, .png, .tiff, DropReader.archiveType]
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Void drop zone")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func apply(_ mode: VoidModel.Mode) {
        switch mode {
        case .hidden, .failed: swirl.targetRadius = 0
        case .hovering, .swallowing: swirl.targetRadius = 1
        case .working, .succeeded: swirl.targetRadius = 0.98
        case .placing, .inviting: swirl.targetRadius = 0.8
        }
        swirl.targetPull = mode == .hovering || mode == .swallowing ? 1 : 0
        if mode != .hidden, swirl.isPaused { swirl.start() }
    }

    /// Only the open void bends the screen; the small progress ring doesn't need to.
    func look(behind frame: NSRect, on screen: NSScreen?, _ mode: VoidModel.Mode) {
        switch mode {
        case .placing, .inviting, .hovering, .swallowing: if let screen { swirl.behind?.show(frame, on: screen) }
        default: swirl.behind?.hide()
        }
    }

    func swallow() { swirl.swallow() }
    func rest() { swirl.stop() }

    // MARK: Drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        controller?.hover(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingEnded(_ sender: NSDraggingInfo) { controller?.dropSessionEnded() }
    override func draggingExited(_ sender: NSDraggingInfo?) { controller?.hover(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { controller?.accept(sender) ?? false }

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
        look(behind: window.frame, on: window.screen, model.mode)
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil, let window else { return }
        grab = nil
        controller?.dropped(at: window.frame)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { model.isPointerOver = true }
    override func mouseExited(with event: NSEvent) { model.isPointerOver = false }
}

private final class PassthroughHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
