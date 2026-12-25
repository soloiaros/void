import AppKit
import SwiftUI
import UserNotifications
import VoidCore

/// The macOS permissions Void uses. Noticing drags needs none.
@MainActor
final class Permissions: ObservableObject {
    enum State { case granted, denied, notAsked, unavailable }

    struct Row: Identifiable {
        let id: String
        let name: String
        let purpose: String
        let blocked: String
        let state: State
        let pane: String
    }

    @Published private(set) var rows: [Row] = []
    private let settings: VoidSettings

    init(settings: VoidSettings) { self.settings = settings }

    func refresh() async {
        let notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        var rows = [
            Row(id: "folder", name: "Download folder", purpose: "Saves your photos and videos.",
                blocked: "Nothing can be saved until this is on.", state: folderState(ask: false),
                pane: "com.apple.preference.security?Privacy_FilesAndFolders"),
            Row(id: "notifications", name: "Notifications", purpose: "Tells you when a download finishes or fails.",
                blocked: "You won't be told when downloads finish.",
                state: notifications == .notDetermined ? .notAsked : (notifications == .denied ? .denied : .granted),
                pane: "com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"),
        ]
        rows.insert(Row(id: "screen", name: "Screen Recording", purpose: "Lets the void bend the screen behind it. Used only while it is open. Nothing is saved or sent."
                            + (ScreenBehind.isAllowed ? "" : " macOS restarts Void to turn this on, and you come back here."),
                        blocked: "The void still saves things, but can't bend what's behind it. If you have just turned this on, quit Void and open it again.",
                        state: ScreenBehind.isAllowed ? .granted : (Profile.defaults.bool(forKey: "screenAsked") ? .denied : .notAsked),
                        pane: "com.apple.preference.security?Privacy_ScreenCapture"), at: 0)
        for browser in BrowserTab.installed() {
            let state: State = switch BrowserTab.access(browser.id) {
            case .allowed: .granted
            case .denied: .denied
            case .notAsked: .notAsked
            case .notRunning: .unavailable
            }
            rows.append(Row(id: browser.id, name: "\(browser.name) page names", purpose: "Optional. Names photos after the page they came from.",
                            blocked: "Photos are named after their description instead.", state: state,
                            pane: "com.apple.preference.security?Privacy_Automation"))
        }
        self.rows = rows
    }

    func ask(_ row: Row) async {
        switch row.id {
        case "folder": _ = folderState(ask: true)
        case "screen":
            allowBending()
        case "notifications": _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        default:
            let id = row.id
            _ = await Task.detached { BrowserTab.access(id, ask: true) }.value
        }
        await refresh()
    }

    /// macOS shows its own question once. After that, the switch is in System Settings.
    func allowBending() {
        settings.awaitsScreen = true
        if Profile.defaults.bool(forKey: "screenAsked") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
        } else {
            Profile.defaults.set(true, forKey: "screenAsked")
            CGRequestScreenCaptureAccess()
        }
    }

    func openSettings(_ row: Row) {
        if row.id == "screen" { settings.awaitsScreen = true }
        if let url = URL(string: "x-apple.systempreferences:\(row.pane)") { NSWorkspace.shared.open(url) }
    }

    /// macOS has no way to look this up; touching the folder is the question. So it is only touched once the user has asked,
    /// or has already been asked before.
    private func folderState(ask: Bool) -> State {
        let key = "folderAsked"
        guard ask || Profile.defaults.bool(forKey: key) else { return .notAsked }
        Profile.defaults.set(true, forKey: key)
        let probe = settings.folder.appendingPathComponent(".void-check-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: settings.folder, withIntermediateDirectories: true)
            try Data().write(to: probe)
            try FileManager.default.removeItem(at: probe)
            return .granted
        } catch { return .denied }
    }
}

struct PermissionsView: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(permissions.rows) { row in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol(row.state)).foregroundStyle(tint(row.state)).font(.title3).frame(width: 22)
                        .accessibilityLabel(word(row.state))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).fontWeight(.medium)
                        Text(row.state == .denied ? row.blocked : row.purpose).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    switch row.state {
                    case .granted: Text("Allowed").font(.callout).foregroundStyle(.secondary)
                    case .notAsked: Button("Allow") { Task { await permissions.ask(row) } }
                    case .denied: Button("Open System Settings") { permissions.openSettings(row) }
                    case .unavailable: Text("Open it first").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task { await permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await permissions.refresh() }
        }
    }

    private func symbol(_ state: Permissions.State) -> String {
        switch state {
        case .granted: "checkmark.circle.fill"
        case .denied: "exclamationmark.circle.fill"
        default: "circle.dashed"
        }
    }

    private func tint(_ state: Permissions.State) -> Color {
        switch state {
        case .granted: .green
        case .denied: .orange
        default: .secondary
        }
    }

    private func word(_ state: Permissions.State) -> String {
        switch state {
        case .granted: "Granted"
        case .denied: "Not granted"
        case .notAsked: "Not asked yet"
        case .unavailable: "Unknown"
        }
    }
}
