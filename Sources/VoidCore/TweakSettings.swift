import Combine
import Foundation

/// The settings as they are right now. Only what was changed is saved, so a build with better defaults still gets to show them.
@MainActor
public final class TweakSettings: ObservableObject {
    @Published public private(set) var values = TweakValues()

    private let defaults: UserDefaults?
    private static let key = "shaderTweaks"

    /// Without somewhere to save, every setting stays at its default. That is how a release build runs.
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        guard let saved = defaults?.dictionary(forKey: Self.key) as? [String: [Double]] else { return }
        for tweak in Tweak.all { if let value = saved[tweak.key] { values[tweak] = value.map(Float.init) } }
    }

    public var isChanged: Bool { values != TweakValues() }

    public func set(_ tweak: Tweak, to value: [Float]) {
        values[tweak] = value
        save()
    }

    public func reset() {
        values = TweakValues()
        save()
    }

    private func save() {
        let changed = Tweak.all.filter { values[$0] != $0.standard }.map { ($0.key, values[$0].map(Double.init)) }
        if changed.isEmpty { defaults?.removeObject(forKey: Self.key) } else { defaults?.set(Dictionary(uniqueKeysWithValues: changed), forKey: Self.key) }
    }
}

extension TweakValues {
    /// Every setting as JSON, in the order they are listed, to hand to whoever sets the defaults in Tweaks.swift.
    public func json(build: String) -> String {
        let lines = Tweak.all.map { tweak -> String in
            let numbers = self[tweak].map(Self.text)
            let value = switch tweak.kind {
            case .number: numbers[0]
            case .color: "[\(numbers.joined(separator: ", "))]"
            case .toggle: self[tweak][0] > 0.5 ? "true" : "false"
            }
            return "  \"\(tweak.key)\": \(value)"
        }
        return "{\n" + (["  \"build\": \"\(build)\""] + lines).joined(separator: ",\n") + "\n}\n"
    }

    /// Reads what `json` wrote. Settings it doesn't mention keep their defaults, and ones it doesn't know are left out.
    public init(json: Data) throws {
        guard let read = try JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        for tweak in Tweak.all {
            if let color = read[tweak.key] as? [Double] { self[tweak] = color.map(Float.init) }
            else if let number = read[tweak.key] as? NSNumber { self[tweak] = [number.floatValue] }
        }
    }

    /// The shortest text that means the same number, always with a point.
    static func text(_ number: Float) -> String {
        number == number.rounded() && abs(number) < 1e6 ? String(Int(number)) : "\(number)"
    }
}
