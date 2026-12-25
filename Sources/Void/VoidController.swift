import AppKit
import SwiftUI
import VoidCore

/// Owns the floating void: when it shows, where it sits, and what it does with a drop.
@MainActor
final class VoidController {
    /// Supplied by the drag monitor.
    var firstAddress: () -> String? = { nil }

    private let settings: VoidSettings
    private let downloads: DownloadManager
    private let tweaks: TweakSettings
    private let model = VoidModel()
    private let panel: VoidPanel
    private let canvas: VoidCanvas

    private var screen: NSScreen?
    private var sourceApp: NSRunningApplication?
    private var tracked: UUID?
    private var isPlacing = false
    private var isInviting = false
    private var isLetGoInReach = false
    private var early = EarlyLook()
    private var picked = -1 // the pasteboard's change count when something was last taken from it
    private let sound: VoidSound
    private var showing = 0 // changes on every new state, so a late timer can tell it is out of date

    init(settings: VoidSettings, tweaks: TweakSettings, downloads: DownloadManager, sound: VoidSound) {
        self.settings = settings
        self.tweaks = tweaks
        self.downloads = downloads
        self.sound = sound
        canvas = VoidCanvas(model: model)
        canvas.sound = sound
        panel = VoidPanel(canvas)
        canvas.controller = self
        canvas.prepare()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged() }
        }
    }

    /// A display was unplugged, rearranged or resized. A void that is showing moves to where it belongs now, so it can't be left off screen.
    private func displaysChanged() {
        canvas.prepare()
        guard model.mode != .hidden else { return }
        panel.setFrame(frame, display: true)
        canvas.look(on: current)
    }

    // MARK: Drags from a browser

    func dragBegan(on screen: NSScreen, from app: NSRunningApplication?) {
        guard !settings.isPaused else { return }
        self.screen = screen
        sourceApp = app
        isInviting = true
        isLetGoInReach = false
        early.forget()
        VoidLog.drag("began in \(app?.bundleIdentifier ?? "?")")
        sound.play(.open)
        show(.inviting)
        canvas.leaveOutWhatIsDragged()
    }

    /// Opens again on the display the drag has gone over to.
    func dragMoved(to screen: NSScreen) {
        guard isInviting else { return }
        self.screen = screen
        canvas.rest()
        show(.inviting)
        canvas.leaveOutWhatIsDragged()
    }

    func dragEnded(at place: NSPoint) {
        guard isInviting else { return }
        isLetGoInReach = canvas.isInReach(place)
        VoidLog.drag("let go, in reach: \(isLetGoInReach)")
        after(0.3) { [weak self] in self?.dropSessionEnded() }
    }

    /// The drag is over for good. If it ended in a drop, `accept` has already moved things on.
    func dropSessionEnded(at place: NSPoint = NSEvent.mouseLocation) {
        guard isInviting else { return }
        // With the button up over the void it was a drop, whether or not the browser said so. One that is cancelled still has it down.
        if isLetGoInReach || (canvas.isInReach(place) && NSEvent.pressedMouseButtons & 1 == 0) { return pickUp() }
        isInviting = false
        early.forget()
        sound.play(.leave)
        settleDown()
    }

    /// Some drops never arrive: the browser gives up when an answer takes too long. What was dragged is still on the pasteboard, though.
    private func pickUp() {
        let pasteboard = NSPasteboard(name: .drag)
        VoidLog.drag("no drop arrived, reading the pasteboard")
        accept(pasteboard, isLate: true)
    }

    /// The drag has come close enough to be dropped here.
    func cameInReach(_ pasteboard: NSPasteboard) {
        guard isInviting else { return }
        let start = ProcessInfo.processInfo.systemUptime
        early.keep(DropReader.read(pasteboard, firstAddress: firstAddress()), count: pasteboard.changeCount)
        VoidLog.drag("read ahead in \(Int((ProcessInfo.processInfo.systemUptime - start) * 1000)) ms")
    }

    func accept(_ info: NSDraggingInfo) -> Bool {
        VoidLog.drag("drop arrived")
        guard info.draggingPasteboard.changeCount != picked else { return true } // late, and already on its way
        return accept(info.draggingPasteboard)
    }

    @discardableResult private func accept(_ pasteboard: NSPasteboard, isLate: Bool = false) -> Bool {
        var payload = early.fuller(than: DropReader.read(pasteboard, firstAddress: firstAddress()), count: pasteboard.changeCount)
        early.forget()
        // Once the drag is over, no browser keeps its promise of a file, and waiting for it takes seconds.
        let promises = isLate ? [] : pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        isInviting = false
        picked = pasteboard.changeCount
        guard !payload.isEmpty || !promises.isEmpty else {
            show(.failed("Nothing to save in that drop"))
            hide(after: 3)
            return false
        }
        gulp()

        // Only photos can be missing the page they came from; a link or tab already is the page.
        let isPhoto = payload.isPhoto || payload.isEmpty
        let copy = BrowserCopy.receive(isPhoto && payload.inlinePicture == nil ? promises.first : nil)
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
        show(.swallowing)
        canvas.swallow()
        sound.play(.swallow)
    }

    private func begin(_ payload: DropPayload) {
        guard !payload.isEmpty else {
            show(.failed("Nothing to save in that drop"))
            return hide(after: 3)
        }
        let id = downloads.add(payload)
        tracked = id
        after(canvas.fallTime) { [weak self] in
            // A small file can be finished before the gulp is.
            guard let self, tracked == id, !downloads.drop(id).isEmpty else { return }
            if let outcome = downloads.outcome(ofDrop: id) { showResult(outcome) } else { show(.working(downloads.progress(ofDrop: id))) }
        }
    }

    // MARK: Progress and results

    func progressChanged() {
        guard let tracked, case .working = model.mode else { return }
        guard !downloads.drop(tracked).isEmpty else { // removed from the history while it was running
            self.tracked = nil
            return hide()
        }
        model.mode = .working(downloads.progress(ofDrop: tracked))
    }

    func finished() {
        // While the void is still swallowing, `begin` shows the result once the gulp is over.
        guard let tracked, model.mode != .swallowing, let outcome = downloads.outcome(ofDrop: tracked) else { return }
        showResult(outcome)
    }

    private func showResult(_ outcome: DropOutcome) {
        guard !isInviting, !isPlacing else {
            tracked = nil
            return
        }
        tracked = nil
        switch outcome {
        case .saved(_, let original):
            show(.succeeded(original: original))
            hide(after: 1.3)
        case .failed(let reason):
            show(.failed(reason))
            hide(after: 4)
        case .cancelled:
            hide()
        }
    }

    func cancelTracked() {
        guard case .working = model.mode, let tracked else { return }
        sound.play(.leave)
        downloads.cancelDrop(tracked)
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

    /// Where the dropdown is, while it is open. The void steps aside so both can be seen; its saved place stays the same.
    var dropdown: NSRect? {
        didSet { if isPlacing, dropdown != nil, dropdown != oldValue { glide() } }
    }

    func sizeChanged() { if isPlacing { show(.placing) } }

    /// Shows a changed shader setting at once, whatever the void is doing.
    func tweaksChanged() {
        model.diameter = diameter
        canvas.apply(tweaks.values, diameter: diameter)
        if model.mode != .hidden, panel.frame.size != frame.size, !canvas.isMoving { panel.setFrame(frame, display: true) }
    }

    var canMove: Bool { model.mode == .placing }

    func dropped(at center: NSPoint) {
        guard let screen = panel.screen ?? self.screen else { return }
        self.screen = screen
        let room = self.room(on: screen)
        settings.anchor = VoidAnchor(x: (center.x - room.minX) / room.width, y: (center.y - room.minY) / room.height)
            .snapped(width: room.width, height: room.height)
        sound.play(.settle)
        glide()
        canvas.look(on: screen)
    }

    private func glide() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(self.frame, display: true)
        }
    }

    // MARK: Showing and hiding

    /// Goes back to whatever is still true once a drag or the dropdown is over.
    private func settleDown() {
        if isPlacing { return show(.placing) }
        if let tracked, downloads.drop(tracked).contains(where: { $0.status.isActive }) {
            return show(.working(downloads.progress(ofDrop: tracked)))
        }
        hide()
    }

    private func show(_ mode: VoidModel.Mode) {
        showing += 1
        model.diameter = diameter
        panel.setFrame(frame, display: true)
        if case .failed = mode { model.labelShift = labelShift }
        model.mode = mode
        // Results are only there to be read, so clicks go through to the app underneath.
        // While working or placing, the canvas lets clicks through everywhere but on the hole itself.
        switch mode {
        case .failed, .succeeded: panel.ignoresMouseEvents = true
        default: panel.ignoresMouseEvents = false
        }
        switch mode {
        case .succeeded: sound.play(.saved)
        case .failed: sound.play(.failed)
        default: break
        }
        canvas.apply(mode, diameter: diameter, tweaks: tweaks.values)
        panel.orderFrontRegardless()
        canvas.look(on: current)
    }

    private func hide(after delay: Double) {
        after(delay) { [weak self] in self?.settleDown() }
    }

    private func hide() {
        showing += 1
        model.mode = .hidden
        panel.ignoresMouseEvents = true
        canvas.apply(.hidden, diameter: diameter, tweaks: tweaks.values)
        after(0.75) { [weak self] in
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

    // The remembered display may be gone; the anchor is relative, so any display works.
    private var current: NSScreen? {
        // Looked up afresh: an NSScreen kept from before keeps its old size too.
        screen.flatMap { old in NSScreen.screens.first { $0.number == old.number } } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private var diameter: CGFloat { settings.size.diameter * CGFloat(tweaks.values["size"]) }

    /// Where the middle of the void may be. The bending reaches further out and may run off the edge of the display.
    private func room(on screen: NSScreen?) -> NSRect {
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin = max(diameter * 0.62, CGFloat(tweaks.values["hole"] * VoidScene.unit(diameter: diameter)) * 1.04)
        return area.insetBy(dx: min(margin, area.width / 2 - 1), dy: min(margin, area.height / 2 - 1))
    }

    private var frame: NSRect {
        let room = room(on: current), side = VoidScene.viewSide(diameter: diameter, tweaks.values) + VoidCanvas.margin * 2
        var middle = NSPoint(x: room.minX + room.width * settings.anchor.x, y: room.minY + room.height * settings.anchor.y)
        let clear = diameter * 0.75
        if isPlacing, let dropdown, dropdown.insetBy(dx: -clear, dy: -clear).contains(middle) {
            let left = dropdown.minX - clear
            middle.x = left >= room.minX ? left : dropdown.maxX + clear
        }
        return NSRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    }

    /// Moves the message inwards when the void sits in a corner, so all of it can be read.
    private var labelShift: CGSize {
        guard let area = current?.visibleFrame else { return .zero }
        let label = NSRect(x: frame.midX - 130, y: frame.midY - 42, width: 260, height: 84)
        let dx = max(area.minX + 8 - label.minX, 0) + min(area.maxX - 8 - label.maxX, 0)
        let dy = max(area.minY + 8 - label.minY, 0) + min(area.maxY - 8 - label.maxY, 0)
        return CGSize(width: dx, height: -dy)
    }
}

private extension NSScreen {
    var number: NSNumber? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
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

