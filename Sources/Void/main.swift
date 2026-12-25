import AppKit
import VoidCore

// `Void --render-icon <file.png>` draws the app icon and `Void --render-install <folder>` the .dmg window; the build scripts use them.
// `Void --render-preview <screen.png> <folder>` and `Void --render-still <screen.png> <file.png> <x> <y> <shadow> <time> [<tweaks.json>]`
// draw the void over a picture, for checking its look without opening a window. The JSON is what "Copy all" copies.
// `Void --render-sounds <folder>` plays what it sounds like into files, without making a sound.
let arguments = Array(CommandLine.arguments.dropFirst())
if let command = arguments.first, command.hasPrefix("--render-") {
    let files = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    let isDone = MainActor.assumeIsolated {
        switch (command, files.count) {
        case ("--render-icon", 1): return Rendering.icon(to: files[0])
        case ("--render-install", 1): return Rendering.install(into: files[0])
        case ("--render-preview", 2): return Rendering.preview(over: files[0], into: files[1])
        case ("--render-sounds", 1): return Rendering.sounds(into: files[0])
        case ("--render-still", 6), ("--render-still", 7):
            let numbers = arguments[3..<7].compactMap(Float.init)
            guard numbers.count == 4, let tweaks = files.count == 7 ? try? TweakValues(json: Data(contentsOf: files[6])) : TweakValues() else { return false }
            return Rendering.still(over: files[0], to: files[1], x: numbers[0], y: numbers[1], shadow: numbers[2], time: numbers[3], tweaks: tweaks)
        default: return false
        }
    }
    exit(isDone ? 0 : 1)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
