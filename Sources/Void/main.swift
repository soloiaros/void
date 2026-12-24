import AppKit

// `Void --render-icon <file.png>` draws the app icon; the build script uses it.
// `Void --render-preview <screen.png> <folder>` and `Void --render-still <screen.png> <file.png> <x> <y> <shadow> <time>`
// draw the void over a picture, for checking its look without opening a window.
let arguments = Array(CommandLine.arguments.dropFirst())
if let command = arguments.first, command.hasPrefix("--render-") {
    let files = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    let isDone = MainActor.assumeIsolated {
        switch (command, files.count) {
        case ("--render-icon", 1): return Rendering.icon(to: files[0])
        case ("--render-preview", 2): return Rendering.preview(over: files[0], into: files[1])
        case ("--render-still", 6):
            let numbers = arguments[3...].compactMap(Float.init)
            guard numbers.count == 4 else { return false }
            return Rendering.still(over: files[0], to: files[1], x: numbers[0], y: numbers[1], shadow: numbers[2], time: numbers[3])
        default: return false
        }
    }
    exit(isDone ? 0 : 1)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
