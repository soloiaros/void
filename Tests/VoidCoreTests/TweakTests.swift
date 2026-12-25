import Foundation
import Testing
@testable import VoidCore

@Suite struct TweakTests {
    @Test func everySettingIsUsable() {
        #expect(Set(Tweak.all.map(\.key)).count == Tweak.all.count)
        for tweak in Tweak.all {
            #expect(tweak.clamped(tweak.standard) == tweak.standard, "\(tweak.key) starts outside its own range")
            #expect(!tweak.name.isEmpty)
        }
    }

    @Test func valuesStartAtTheDefaultsAndStayInRange() throws {
        var values = TweakValues()
        #expect(values["ringRadius"] == 1.103)
        let ring = try #require(Tweak.all.first { $0.key == "ringRadius" })
        values[ring] = [99]
        #expect(values["ringRadius"] == 1.6)
        values[ring] = [-99]
        #expect(values["ringRadius"] == 1)
        values[ring] = [.nan]
        #expect(values["ringRadius"] == 1)
        let color = try #require(Tweak.all.first { $0.key == "ringColor" })
        values[color] = [0.2, 3, -1]
        #expect(values[color] == [0.2, 1, 0])
        values[color] = [1]
        #expect(values[color] == [0.2, 1, 0])
    }

    @Test func theShaderSeesTheSettingsInTheSameOrder() {
        let lines = Tweak.metal.split(separator: "\n").filter { $0.hasPrefix("    ") }.map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.count == Tweak.all.count)
        for (line, tweak) in zip(lines, Tweak.all) {
            #expect(line == (tweak.standard.count == 3 ? "packed_float3 " : "float ") + tweak.key + ";")
        }
        #expect(TweakValues().floats.count == Tweak.all.map(\.standard.count).reduce(0, +))
    }

    private func scratch() throws -> UserDefaults {
        // A path, so nothing is left among the settings of real apps.
        let name = FileManager.default.temporaryDirectory.appendingPathComponent("void-tests-\(UUID().uuidString)").path
        return try #require(UserDefaults(suiteName: name))
    }

    @MainActor @Test func changesAreKeptAndResetForgetsThem() throws {
        let defaults = try scratch()
        let first = TweakSettings(defaults: defaults)
        #expect(!first.isChanged)
        first.set(Tweak.all.first { $0.key == "speed" }!, to: [2.5])
        first.set(Tweak.all.first { $0.key == "ringColor" }!, to: [0.1, 0.2, 0.3])
        first.set(Tweak.all.first { $0.key == "bends" }!, to: [0])

        let second = TweakSettings(defaults: defaults)
        #expect(second.values == first.values)
        #expect(second.values["speed"] == 2.5)
        #expect(second.values["bends"] == 0)
        #expect((defaults.dictionary(forKey: "shaderTweaks") ?? [:]).count == 3, "only changes are saved, so new defaults can come through")

        second.reset()
        #expect(!second.isChanged)
        #expect(!TweakSettings(defaults: defaults).isChanged)
        #expect(defaults.object(forKey: "shaderTweaks") == nil)
    }

    @MainActor @Test func aReleaseBuildIgnoresSavedChanges() {
        #expect(TweakSettings(defaults: nil).values == TweakValues())
    }

    @Test func copiedTextHoldsEverySettingAndReadsBack() throws {
        var values = TweakValues()
        values[Tweak.all.first { $0.key == "ringWidth" }!] = [0.123]
        let text = values.json(build: "1.0 beta, build 7 (abc1234)")
        let read = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(Set(read.keys) == Set(Tweak.all.map(\.key) + ["build"]))
        #expect(read["build"] as? String == "1.0 beta, build 7 (abc1234)")
        #expect(text.contains("\"ringWidth\": 0.123"))
        #expect(text.contains("\"ringColor\": [1, 0.9, 0.75]"))
        #expect(text.contains("\"bends\": true"))
        #expect(try TweakValues(json: Data(text.utf8)) == values)
    }

    @Test func copiedTextFromAnotherBuildIsReadAsFarAsItGoes() throws {
        let values = try TweakValues(json: Data(#"{"speed": 99, "bends": false, "gone": 3, "ringColor": "red"}"#.utf8))
        #expect(values["speed"] == 4)
        #expect(values["bends"] == 0)
        #expect(values["ringRadius"] == 1.103)
        #expect(throws: (any Error).self) { try TweakValues(json: Data("not json".utf8)) }
    }
}
