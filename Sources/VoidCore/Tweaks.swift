import Foundation

/// One adjustable setting of the void.
///
/// `all` is the only place a setting is declared. The shader's `Tweaks` struct, the dropdown, the saved values and
/// the copied text are all made from it, so a new line here shows up everywhere.
public struct Tweak: Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case number(ClosedRange<Float>)
        case color // red, green and blue from 0 to 1, in Display P3 like the rest of the shader
        case toggle
    }

    public let key: String
    public let name: String
    public let kind: Kind
    public let standard: [Float]

    public var id: String { key }

    static func number(_ key: String, _ name: String, _ standard: Float, _ range: ClosedRange<Float>) -> Tweak {
        Tweak(key: key, name: name, kind: .number(range), standard: [standard])
    }

    static func color(_ key: String, _ name: String, _ red: Float, _ green: Float, _ blue: Float) -> Tweak {
        Tweak(key: key, name: name, kind: .color, standard: [red, green, blue])
    }

    static func toggle(_ key: String, _ name: String, _ standard: Bool = true) -> Tweak {
        Tweak(key: key, name: name, kind: .toggle, standard: [standard ? 1 : 0])
    }

    /// Keeps a value within what this setting allows.
    func clamped(_ value: [Float]) -> [Float]? {
        guard value.count == standard.count, value.allSatisfy(\.isFinite) else { return nil }
        switch kind {
        case .number(let range): return value.map { min(max($0, range.lowerBound), range.upperBound) }
        case .color: return value.map { min(max($0, 0), 1) }
        case .toggle: return value.map { $0 > 0.5 ? 1 : 0 }
        }
    }
}

public struct TweakGroup: Identifiable, Sendable {
    public let name: String
    public let tweaks: [Tweak]
    public var id: String { name }
}

extension Tweak {
    public static let groups = [
        TweakGroup(name: "Void", tweaks: [
            .number("size", "Size", 0.956, 0.5...2),
            .number("hole", "Hole size", 3.6, 0.5...5),
            .number("speed", "Animation speed", 1, 0...4),
            .number("wander", "Drift", 0.16, 0...0.6),
            .number("openForce", "Opening force", 150, 40...400),
            .number("openDamping", "Opening damping", 17, 6...40),
        ]),
        TweakGroup(name: "Near a drag", tweaks: [
            .number("excite", "Excitement", 1, 0...2),
            .number("swell", "Swell", 0.38, 0...1),
            .number("lean", "Lean towards it", 0.42, 0...1.2),
            .number("mouth", "Open up towards it", 0.3, 0...0.8),
            .number("pull", "Pull", 1, 0...1.5),
            .number("twist", "Twist", 1, -3...3),
            .number("swallowSpeed", "Swallow speed", 1, 0.3...3),
        ]),
        TweakGroup(name: "Bending", tweaks: [
            .toggle("bends", "Bend the screen"),
            .number("bendStrength", "Strength", 0.9, 0...1.5),
            .number("bendRadius", "Radius", 2.43, 1.5...4),
            .number("bendReach", "Reach", 1.927, 1.1...2.6),
            .number("fringe", "Color fringe", 0.0788, 0...0.08),
            .number("nearLight", "Light near the hole", 0, 0...1),
        ]),
        TweakGroup(name: "Gas", tweaks: [
            .toggle("gasShown", "Show the gas"),
            .number("gasBrightness", "Brightness", 1.05, 0...4),
            .number("gasSpeed", "Orbit speed", 2.6, 0...10),
            .number("gasInner", "Inner edge", 3.46, 1.2...5),
            .number("gasOuter", "Outer edge", 6.43, 4...10),
            .number("gasRoll", "Roll in degrees", 0, -180...180),
            .number("gasTilt", "Tilt in degrees", 68.75, 0...90),
            .number("gasStreaks", "Streaks", 1.1, 0...3),
            .number("gasOpacity", "Opacity", 0.42, 0...1),
            .number("farSide", "Far side light", 0.16, 0...1),
            .number("hotSpot", "Hot spot", 1.9, 0...6),
            .number("hotSpotFocus", "Hot spot focus", 9, 1...16),
            .color("gasCool", "Color moving away", 1, 0.66, 0.44),
            .color("gasWarm", "Color in between", 1, 0.93, 0.86),
            .color("gasHot", "Color moving closer", 0.90, 0.94, 1),
        ]),
        TweakGroup(name: "Ring of light", tweaks: [
            .toggle("ringShown", "Show the ring"),
            .number("ringBrightness", "Brightness", 4, 0...10),
            .number("ringRadius", "Radius", 1.103, 1...1.6),
            .number("ringWidth", "Width", 0.034, 0.02...0.4),
            .color("ringColor", "Color", 1, 0.90, 0.75),
        ]),
        TweakGroup(name: "Glow", tweaks: [
            .number("haze", "Haze", 0.027, 0...1),
            .number("hazeSide", "Bright side haze", 0.103, 0...1.5),
            .number("halo", "Halo", 0.242, 0...1),
            .number("flash", "Swallow flash", 0.94, 0...4),
            .color("hazeColor", "Color", 1, 0.89, 0.77),
        ]),
        TweakGroup(name: "Progress ring", tweaks: [
            .number("progressSize", "Size", 21, 12...40),
            .number("searchSpeed", "Search speed", 0.8, 0.1...3),
            .number("progressTrack", "Unlit part", 0.10, 0...0.5),
        ]),
    ]

    public static let all = groups.flatMap(\.tweaks)

    /// The same list as the shader sees it.
    public static let metal = """
    #include <metal_stdlib>
    using namespace metal;
    struct Tweaks {
    \(all.map { "    \($0.kind == .color ? "packed_float3" : "float") \($0.key);" }.joined(separator: "\n"))
    };

    """

    /// Where each setting starts in `TweakValues.floats`.
    fileprivate static let places: [String: Int] = {
        var next = 0
        return all.reduce(into: [:]) { places, tweak in
            places[tweak.key] = next
            next += tweak.standard.count
        }
    }()
}

/// A value for every setting, laid out as the shader's `Tweaks` struct expects it.
public struct TweakValues: Equatable, Sendable {
    public private(set) var floats = Tweak.all.flatMap(\.standard)

    public init() {}

    public subscript(key: String) -> Float {
        guard let place = Tweak.places[key] else { preconditionFailure("There is no tweak called \(key)") }
        return floats[place]
    }

    public subscript(tweak: Tweak) -> [Float] {
        get {
            let place = Tweak.places[tweak.key]!
            return Array(floats[place..<place + tweak.standard.count])
        }
        set {
            guard let value = tweak.clamped(newValue) else { return }
            let place = Tweak.places[tweak.key]!
            floats.replaceSubrange(place..<place + value.count, with: value)
        }
    }
}
