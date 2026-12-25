import Foundation

/// Where an app is opened from, and moving it to where it belongs.
public enum AppHome {
    public static let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)

    public static func isInstalled(_ app: URL, folders: [URL] = [applications, .applicationDirectory]) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        return folders.contains { path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }

    /// On a disk image, or in the read-only place macOS runs a fresh download from. Neither is there to stay.
    public static func isTemporary(_ app: URL) -> Bool {
        (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    /// Copies the app into `folder` and gives back the copy. A copy that is already there goes to the Trash first.
    /// The new one is complete before the old one is touched, so a failure halfway leaves things as they were.
    public static func install(_ app: URL, into folder: URL = applications, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> URL {
        let files = FileManager.default
        let home = folder.appendingPathComponent(app.lastPathComponent, isDirectory: true)
        let draft = folder.appendingPathComponent(".\(app.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
        do {
            try files.copyItem(at: app, to: draft)
            // This copy was already let through when it was opened. With the mark still on, macOS would run it from a
            // read-only place again instead of from Applications.
            clearQuarantine(draft)
            if files.fileExists(atPath: home.path) { try trash(home) }
            try files.moveItem(at: draft, to: home)
        } catch {
            try? files.removeItem(at: draft)
            throw error
        }
        return home
    }

    static func clearQuarantine(_ app: URL) {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for item in [app] + inside { removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }
}
