import Combine
import Foundation

public enum VoidSize: String, CaseIterable, Codable, Sendable {
    case small, medium, large
}

/// Where the void sits, as a share of the free space on whichever display it is shown on.
/// (0, 0) is the bottom-left corner and (1, 1) the top-right, so it always lands on screen.
public struct VoidAnchor: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
    }

    public static let bottomRight = VoidAnchor(x: 1, y: 0)

    /// Exactly where something was put, or as near as the room allows.
    public init(_ point: CGPoint, in room: CGRect) {
        self.init(x: room.width > 0 ? (point.x - room.minX) / room.width : 0.5, y: room.height > 0 ? (point.y - room.minY) / room.height : 0.5)
    }

    public func point(in room: CGRect) -> CGPoint { CGPoint(x: room.minX + room.width * x, y: room.minY + room.height * y) }

    /// Where the middle of something may be so that all of it, `reach` in every direction, stays inside `area`.
    /// On a display too small for that it stays in the middle.
    public static func room(in area: CGRect, reach: CGFloat) -> CGRect {
        area.insetBy(dx: min(reach, area.width / 2), dy: min(reach, area.height / 2))
    }
}

/// Where Void keeps its data. A named profile keeps test runs apart from the real settings and history.
public enum Profile {
    public static let name = ProcessInfo.processInfo.environment["VOID_PROFILE"]

    public static var defaults: UserDefaults {
        name.flatMap { UserDefaults(suiteName: "app.void.mac.\($0)") } ?? .standard
    }

    public static var supportFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent(name.map { "Void-\($0)" } ?? "Void", isDirectory: true)
    }
}

@MainActor
public final class VoidSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published public var folder: URL { didSet { defaults.set(folder.path, forKey: "downloadFolder") } }
    @Published public var anchor: VoidAnchor { didSet { defaults.set([anchor.x, anchor.y], forKey: "voidAnchor") } }
    @Published public var size: VoidSize { didSet { defaults.set(size.rawValue, forKey: "voidSize") } }
    @Published public var isPaused: Bool { didSet { defaults.set(isPaused, forKey: "paused") } }
    @Published public var playsSound: Bool { didSet { defaults.set(playsSound, forKey: "dropSound") } }
    @Published public var notifies: Bool { didSet { defaults.set(notifies, forKey: "notifications") } }
    @Published public var welcomeSeen: Bool { didSet { defaults.set(welcomeSeen, forKey: "welcomeSeen") } }
    /// The page of the welcome that was open last. macOS restarts Void when Screen Recording is turned on there.
    @Published public var welcomeStep: Int { didSet { defaults.set(welcomeStep, forKey: "welcomeStep") } }
    /// Sent off to turn on Screen Recording, and not yet back with it.
    @Published public var awaitsScreen: Bool { didSet { defaults.set(awaitsScreen, forKey: "awaitsScreen") } }
    /// Whether launching at login has been set once, by default or by hand. After that it is only ever changed by hand.
    @Published public var loginDecided: Bool { didSet { defaults.set(loginDecided, forKey: "loginDecided") } }

    public static let defaultFolder = URL.downloadsDirectory.appendingPathComponent("Void", isDirectory: true)

    public init(defaults: UserDefaults = Profile.defaults) {
        self.defaults = defaults
        folder = defaults.string(forKey: "downloadFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.defaultFolder
        let saved = defaults.array(forKey: "voidAnchor") as? [Double] ?? []
        anchor = saved.count == 2 ? VoidAnchor(x: saved[0], y: saved[1]) : .bottomRight
        size = defaults.string(forKey: "voidSize").flatMap(VoidSize.init) ?? .medium
        isPaused = defaults.bool(forKey: "paused")
        playsSound = defaults.object(forKey: "dropSound") as? Bool ?? true
        notifies = defaults.object(forKey: "notifications") as? Bool ?? true
        welcomeSeen = defaults.bool(forKey: "welcomeSeen")
        welcomeStep = defaults.integer(forKey: "welcomeStep")
        awaitsScreen = defaults.bool(forKey: "awaitsScreen")
        loginDecided = defaults.bool(forKey: "loginDecided")
    }
}
