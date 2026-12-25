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
        #expect(values["ringRadius"] == 1.115)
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
}
