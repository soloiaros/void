import Foundation

/// Which Void this is. The build script fills in the build number and the commit.
enum BuildName {
    #if BETA
    static let isBeta = true
    #else
    static let isBeta = false
    #endif

    /// For example "1.0 beta, build 90 (1200d09)".
    static var text: String {
        func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        var text = (info("CFBundleShortVersionString") ?? "unknown version") + (isBeta ? " beta" : "")
        if let build = info("CFBundleVersion") { text += ", build \(build)" }
        if let commit = info("VoidCommit") { text += " (\(commit))" }
        return text
    }
}
