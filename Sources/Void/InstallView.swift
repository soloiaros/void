import AppKit
import SwiftUI
import VoidCore

/// Shown when Void is opened from the .dmg, or for the first time from anywhere but Applications: the same window as the .dmg's,
/// but with the void running, so that installing Void is the first thing dropped into it.
@MainActor
final class InstallModel: ObservableObject {
    @Published var problem: String?
    @Published var isBusy = false
    var sound: VoidSound?
    /// Asks before an older copy goes to the Trash.
    var mayReplace: () -> Bool = { true }
    var installed: (URL) -> Void = { _ in }

    /// Copies Void once it has fallen in. Says whether it worked.
    func install() async -> Bool {
        let app = Bundle.main.bundleURL
        do {
            await quitOlderCopy()
            let home = try await Task.detached { try AppHome.install(app) }.value
            installed(home)
            return true
        } catch {
            problem = "Void couldn't be copied. \(error.localizedDescription)"
            return false
        }
    }

    var isAlreadyThere: Bool { FileManager.default.fileExists(atPath: place.path) }
    private var place: URL { AppHome.applications.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent) }

    private func quitOlderCopy() async {
        let old = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.bundleURL?.standardizedFileURL == place.standardizedFileURL }
        old.forEach { $0.terminate() }
        for _ in 0..<50 where old.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
    }
}

struct InstallView: View {
    @ObservedObject var model: InstallModel
    let later: () -> Void

    var body: some View {
        InstallStageView(model: model)
            .frame(width: InstallArt.size.width, height: InstallArt.size.height)
            .overlay(alignment: .bottom) {
                HStack {
                    Button("Not now", action: later)
                    Spacer()
                    if let problem = model.problem {
                        Text(problem).font(.callout).foregroundStyle(.orange).lineLimit(2).multilineTextAlignment(.center)
                        Spacer()
                    }
                    // The same thing without dragging.
                    Button("Install") { NotificationCenter.default.post(name: InstallStage.drop, object: model) }
                }
                .disabled(model.isBusy)
                .padding(16)
            }
            .environment(\.colorScheme, .dark)
    }
}

private struct InstallStageView: NSViewRepresentable {
    let model: InstallModel
    func makeNSView(context: Context) -> InstallStage { InstallStage(model: model) }
    func updateNSView(_ view: InstallStage, context: Context) {}
}

final class InstallStage: VoidStage {
    static let drop = Notification.Name("app.void.mac.install")

    private let model: InstallModel
    private let home: CGPoint
    private var at: CGPoint          // where the icon is now
    private var grab: CGSize?        // from the middle of the icon to the pointer, while it is held
    private var isInside = false

    init(model: InstallModel) {
        self.model = model
        home = CGPoint(x: InstallArt.app.x, y: InstallArt.size.height - InstallArt.app.y)
        at = home
        super.init()
        scene.unit = Float(InstallArt.unit)
        scene.stage = .resting
        NotificationCenter.default.addObserver(forName: Self.drop, object: model, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Drop Void into the void to install, or use the Install button")
    }

    override func layout() {
        super.layout()
        guard bounds.width > 10, page.frame != bounds else { return }
        let side = InstallArt.iconSide, icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        var frame = NSRect(x: 0, y: 0, width: side * 2, height: side * 2)
        set(InstallArt.background(scale: 2, forFinder: false), item: icon.cgImage(forProposedRect: &frame, context: nil, hints: nil),
            size: CGSize(width: side, height: side), hole: CGPoint(x: InstallArt.void.x, y: InstallArt.size.height - InstallArt.void.y))
    }

    override func play(_ step: Float) -> SIMD2<Float>? {
        if grab == nil, !isInside { // slides back when it is let go too far away
            at.x += (home.x - at.x) * min(CGFloat(step) * 9, 1)
            at.y += (home.y - at.y) * min(CGFloat(step) * 9, 1)
        }
        let place = SIMD2(Float(at.x - hole.x), Float(hole.y - at.y))
        if !isInside {
            scene.stage = grab == nil ? .resting : .inviting
            scene.pointer = grab == nil ? nil : place
            let item = VoidScene.Item(middle: place, half: SIMD2(repeating: Float(InstallArt.iconSide / 2)))
            scene.held = grab != nil && scene.grip(on: item) > 0 ? item : nil
        }
        scene.step(step)
        model.sound?.follow(scene.voice)
        return isInside || scene.held != nil ? nil : place
    }

    // MARK: Dragging

    private var iconFrame: NSRect { NSRect(x: at.x - 64, y: at.y - 64, width: 128, height: 128) }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(iconFrame, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        let mouse = convert(event.locationInWindow, from: nil)
        guard !isInside, iconFrame.contains(mouse) else { return }
        model.problem = nil
        model.sound?.play(.open)
        grab = CGSize(width: mouse.x - at.x, height: mouse.y - at.y)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let mouse = convert(event.locationInWindow, from: nil)
        at = CGPoint(x: mouse.x - grab.width, y: mouse.y - grab.height)
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        NSCursor.arrow.set()
        // Anywhere the picture looks bent is close enough, as on the screen.
        let reach = CGFloat(scene.unit * VoidScene.extent(scene.tweaks) * 1.36)
        if hypot(at.x - hole.x, at.y - hole.y) < reach { letGo() }
        if !isInside { model.sound?.play(.leave) }
    }

    /// Lets Void fall in, and copies it once it is gone.
    private func letGo() {
        guard !isInside, model.mayReplace() else { return }
        isInside = true
        model.isBusy = true
        model.problem = nil
        scene.stage = .inviting
        scene.swallow(from: SIMD2(Float(at.x - hole.x), Float(hole.y - at.y)), half: SIMD2(repeating: Float(InstallArt.iconSide / 2)))
        model.sound?.play(.swallow)
        Task {
            try? await Task.sleep(for: .seconds(Double(scene.fallTime)))
            scene.stage = .working // the ring turns while Void is copied
            guard await !model.install() else { return }
            model.sound?.play(.failed)
            at = home
            isInside = false
            model.isBusy = false
        }
    }
}
