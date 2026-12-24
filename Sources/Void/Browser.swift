import AppKit
import VoidCore

/// The page in front, asked from the browser itself. Used only to name photos after their page, and only once allowed.
enum BrowserTab {
    struct Tab: Sendable { let url: URL?; let title: String? }

    private static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium", "com.microsoft.edgemac",
        "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "company.thebrowser.Browser",
    ]

    static func canAsk(_ id: String) -> Bool { id == "com.apple.Safari" || chromium.contains(id) }

    /// Browsers on this Mac that can be asked.
    static func installed() -> [(id: String, name: String)] {
        var found: [(id: String, name: String)] = []
        for url in NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!) {
            guard let id = Bundle(url: url)?.bundleIdentifier, canAsk(id), !found.contains(where: { $0.id == id }) else { continue }
            found.append((id, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")))
        }
        return found
    }

    enum Access { case allowed, denied, notAsked, notRunning }

    static func access(_ id: String, ask: Bool = false) -> Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        guard let descriptor = target.aeDesc else { return .notRunning }
        switch AEDeterminePermissionToAutomateTarget(descriptor, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .notRunning
        }
    }

    static func front(of app: NSRunningApplication?) async -> Tab? {
        guard let id = app?.bundleIdentifier, canAsk(id) else { return nil }
        return await Task.detached { () -> Tab? in
            guard access(id) == .allowed else { return nil }
            let tab = id == "com.apple.Safari" ? "current tab" : "active tab"
            let name = id == "com.apple.Safari" ? "name" : "title"
            let script = "tell application id \"\(id)\" to return (URL of \(tab) of front window) & linefeed & (\(name) of \(tab) of front window)"
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { process.terminate() } }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let lines = text.split(separator: "\n", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let address = lines.first, let url = URL(string: address), url.scheme?.hasPrefix("http") == true else { return nil }
            return Tab(url: url, title: lines.count > 1 && !lines[1].isEmpty ? lines[1] : nil)
        }.value
    }
}

/// The browser's own copy of a dragged photo, kept in case the site won't serve the file to anyone else.
enum BrowserCopy {
    static func receive(_ promise: NSFilePromiseReceiver?) async -> URL? {
        guard let promise else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoidDrop-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let once = Once()
        return await withCheckedContinuation { continuation in
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: OperationQueue()) { url, error in
                if once.claim() { continuation.resume(returning: error == nil ? url : nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if once.claim() { continuation.resume(returning: nil) } }
        }
    }

    static func cleanUp() {
        let temp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix("VoidDrop-") {
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool { lock.withLock { defer { used = true }; return !used } }
    }
}
