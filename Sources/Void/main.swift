import AppKit

// `Void --render-icon <file.png>` draws the app icon; the build script uses it.
if let flag = CommandLine.arguments.firstIndex(of: "--render-icon"), CommandLine.arguments.count > flag + 1 {
    let file = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    exit(MainActor.assumeIsolated { AppIcon.write(to: file) } ? 0 : 1)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
