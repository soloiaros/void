import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UserNotifications
import VoidCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private let settings = VoidSettings()
    private let tweaks = TweakSettings(defaults: BuildName.isBeta ? Profile.defaults : nil)
    private lazy var downloads = DownloadManager { [settings] in settings.folder }
    private lazy var theVoid = VoidController(settings: settings, tweaks: tweaks, downloads: downloads, sound: sound)
    private lazy var permissions = Permissions(settings: settings)
    private let sound = VoidSound()
    private let drags = DragMonitor()
    private let popover = NSPopover()
    private let openings = Openings()
    private var statusItem: NSStatusItem!
    private var outsideClicks: Any?
    private var changes: AnyCancellable?
    private var windows: [String: NSWindow] = [:]
    private var watches: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        BrowserCopy.cleanUp()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggleDropdown)
        statusItem.button?.setAccessibilityLabel("Void")

        popover.behavior = .applicationDefined // the void has to stay clickable while this is open
        popover.delegate = self
        let dropdown = NSHostingController(rootView: DropdownView(settings: settings, downloads: downloads, tweaks: tweaks, openings: openings, actions: DropdownActions(
            chooseFolder: { [weak self] in self?.chooseFolder() },
            showPermissions: { [weak self] in self?.showPermissions() },
            setLaunchAtLogin: { [settings] on in
                settings.loginDecided = true
                do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { NSLog("Void: login item: \(error)") }
                return SMAppService.mainApp.status == .enabled
            },
            launchesAtLogin: { SMAppService.mainApp.status == .enabled },
            bendsScreen: { ScreenBehind.isAllowed },
            allowBending: { [weak self] in self?.allowBending() },
            room: { [weak self] in ((self?.statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800) - 40 })))
        dropdown.sizingOptions = .preferredContentSize
        popover.contentViewController = dropdown

        drags.onBegin = { [weak self] screen, app in self?.theVoid.dragBegan(on: screen, from: app) }
        drags.onScreen = { [weak self] screen in self?.theVoid.dragMoved(to: screen) }
        drags.onEnd = { [weak self] place in self?.theVoid.dragEnded(at: place) }
        theVoid.firstAddress = { [drags] in drags.firstAddress }
        drags.start()

        downloads.onFinish = { [weak self] record in
            self?.theVoid.finished()
            self?.notify(record)
        }
        // These publish just before the value changes, so the reaction waits for the next turn of the run loop.
        downloads.objectWillChange.merge(with: settings.objectWillChange).receive(on: RunLoop.main)
            .sink { [weak self] in self?.refresh() }.store(in: &watches)
        settings.$playsSound.removeDuplicates().sink { [sound] isOn in
            let isNew = isOn && !sound.isOn
            sound.isOn = isOn
            if isNew { sound.play(.saved) } // so it is clear what was turned on
        }.store(in: &watches)
        settings.$size.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.theVoid.sizeChanged() }.store(in: &watches)
        tweaks.$values.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.theVoid.tweaksChanged() }.store(in: &watches)
        refresh()

        UNUserNotificationCenter.current().delegate = self
        NSApp.servicesProvider = self
        let app = Bundle.main.bundleURL, isBack = settings.awaitsScreen && ScreenBehind.isAllowed
        if isBack { settings.awaitsScreen = false }
        switch FirstWindow.choose(isInstalled: AppHome.isInstalled(app), isTemporary: AppHome.isTemporary(app), welcomeSeen: settings.welcomeSeen, isBack: isBack) {
        case .install: showInstall()
        case .welcome, .nothing: begin()
        case .permissions:
            begin()
            showPermissions()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Void has no icon in the Dock, so a window that is lost behind others is brought back this way.
        if let window = ["install", "welcome", "permissions"].lazy.compactMap({ self.windows[$0] }).first(where: \.isVisible) {
            bringForward(window)
        } else if !popover.isShown { toggleDropdown() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard downloads.activeCount > 0 else { return .terminateNow }
        var hasReplied = false
        func reply() {
            guard !hasReplied else { return }
            hasReplied = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task { await downloads.close(); reply() }
        // A helper that won't stop must not keep Void open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { reply() }
        return .terminateLater
    }

    private func refresh() {
        statusItem.button?.image = StatusIcon.image(progress: downloads.overallProgress)
        statusItem.button?.appearsDisabled = settings.isPaused
        statusItem.button?.toolTip = settings.isPaused ? "Void is paused" : "Void"
        theVoid.progressChanged()
    }

    // MARK: Dropdown

    @objc private func toggleDropdown() {
        let anchor = self.anchor
        if popover.isShown { return popover.performClose(nil) }
        NSApp.activate()
        openings.count += 1
        // Placed at its real size: a popover that grows after it opens slides off the top of the screen.
        if let content = popover.contentViewController?.view {
            content.layoutSubtreeIfNeeded()
            popover.contentSize = content.fittingSize
        }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.makeKey()
            // Otherwise the keyboard starts out on "Clear history", one press of the space bar from losing it.
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
            theVoid.dropdown = window.frame
            // It grows when a section is opened, and may then reach the void.
            let center = NotificationCenter.default
            changes = center.publisher(for: NSWindow.didResizeNotification, object: window)
                .merge(with: center.publisher(for: NSWindow.didMoveNotification, object: window))
                .sink { [weak self] _ in self?.theVoid.dropdown = window.frame }
        }
        theVoid.beginPlacing(on: anchor.window?.screen)
        // Clicks in other apps close the dropdown. Clicks on the void are ours, so dragging it keeps the dropdown open.
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.popover.performClose(nil) }
        }
    }

    /// What the dropdown hangs from. A full menu bar, common next to a notch, leaves the icon out;
    /// opening Void again then has to show the dropdown somewhere, so it hangs from the corner of the screen.
    private var anchor: NSView {
        if let button = statusItem.button, let window = button.window, window.frame.height > 0 { return button }
        let area = NSScreen.main?.visibleFrame ?? .zero
        corner.setFrame(NSRect(x: area.maxX - 60, y: area.maxY - 1, width: 40, height: 1), display: false)
        corner.orderFrontRegardless()
        return corner.contentView!
    }

    private lazy var corner: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        return window
    }()

    func popoverDidClose(_ notification: Notification) {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        corner.orderOut(nil)
        changes = nil
        theVoid.dropdown = nil
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        theVoid.endPlacing()
    }

    private func chooseFolder() {
        popover.performClose(nil)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.folder
        panel.prompt = "Save Here"
        panel.message = "Choose where Void saves photos and videos."
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { settings.folder = url }
    }

    // MARK: Windows

    /// The first thing after opening, once Void is where it should be or was told to stay where it is.
    private func begin() {
        if settings.welcomeSeen { launchAtLoginByDefault() } else { showWelcome() }
    }

    private func showInstall() {
        let model = InstallModel()
        model.sound = sound
        model.mayReplace = { [unowned model] in
            guard model.isAlreadyThere else { return true }
            let alert = NSAlert()
            alert.messageText = "Void is already in Applications"
            alert.informativeText = "Replace it with this copy? The one that is there now goes to the Trash. Your downloads and settings stay as they are."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            return alert.runModal() == .alertFirstButtonReturn
        }
        model.installed = { home in
            let options = NSWorkspace.OpenConfiguration()
            options.createsNewApplicationInstance = true // or macOS would only bring this copy forward
            NSWorkspace.shared.openApplication(at: home, configuration: options) { _, error in
                if let error { NSLog("Void: could not open the installed copy: \(error)") }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        present("install", title: "Void", isClosable: false, InstallView(model: model) { [weak self] in
            self?.windows["install"]?.close()
            self?.begin()
        })
    }

    /// On unless it is turned off, but only for a Void that is installed: anything else may be gone at the next login.
    private func launchAtLoginByDefault() {
        guard !settings.loginDecided, AppHome.isInstalled(Bundle.main.bundleURL) else { return }
        settings.loginDecided = true
        do { try SMAppService.mainApp.register() } catch { NSLog("Void: login item: \(error)") }
    }

    private func showWelcome() {
        present("welcome", title: "Welcome to Void", WelcomeView(permissions: permissions, settings: settings) { [weak self] in
            guard let self else { return }
            settings.welcomeSeen = true
            launchAtLoginByDefault()
            windows["welcome"]?.close()
            // Let the first drag be tried straight away, with the void in view.
            theVoid.beginPlacing(on: NSScreen.main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if self?.popover.isShown == false { self?.theVoid.endPlacing() }
            }
        })
    }

    private func showPermissions() {
        popover.performClose(nil)
        present("permissions", title: "Void Permissions", PermissionsView(permissions: permissions).padding(24).frame(width: 480))
    }

    private func allowBending() {
        popover.performClose(nil)
        permissions.allowBending()
    }

    private func present(_ key: String, title: String, isClosable: Bool = true, _ view: some View) {
        let window = windows[key] ?? {
            let host = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: host)
            window.styleMask = isClosable ? [.titled, .closable] : [.titled]
            window.title = title
            window.isReleasedWhenClosed = false
            // Centred at its real size, or it grows out of the middle after it opens.
            window.setContentSize(host.view.fittingSize)
            window.center()
            windows[key] = window
            return window
        }()
        bringForward(window)
    }

    private func bringForward(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless() // macOS may keep System Settings in front when it restarts Void
    }

    // MARK: Services menu

    /// "Save with Void" on a link or selected text in any app.
    @objc func saveWithVoid(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let text = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string) ?? ""
        guard let link = DropReader.firstLink(in: text) else { return error.pointee = "There is no web link in the selection." }
        theVoid.swallow(link)
    }

    // MARK: Notifications

    /// One notification per drop, once all of it is finished.
    private func notify(_ record: DownloadRecord) {
        let drop = record.drop.map(downloads.drop) ?? [record]
        guard settings.notifies, let outcome = DownloadManager.outcome(of: drop) else { return }
        let content = UNMutableNotificationContent()
        switch outcome {
        case .saved(let count, let original):
            content.title = count == 1 ? "Saved" : "Saved \(count) files"
            content.subtitle = original ? "" : "Not original quality"
            content.body = count == 1 ? record.displayName : record.title
        case .failed(let reason):
            content.title = "Couldn't save" + (drop.count > 1 ? " everything" : "")
            content.body = "\(reason): \(record.title)"
        case .cancelled: return
        }
        if let path = drop.compactMap(\.filePath).first { content.userInfo = ["path": path] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: record.id.uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let path = response.notification.request.content.userInfo["path"] as? String else { return }
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }
}
