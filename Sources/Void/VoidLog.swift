import os

/// What happened to a drag, for finding out why a drop went wrong. Beta builds only, and never what was dragged.
/// Read it with: log show --last 10m --info --predicate 'subsystem == "app.void.mac"'
enum VoidLog {
    #if BETA
    private static let drags = Logger(subsystem: "app.void.mac", category: "drag")
    static func drag(_ text: String) { drags.info("\(text, privacy: .public)") }
    #else
    static func drag(_ text: @autoclosure () -> String) {}
    #endif
}
