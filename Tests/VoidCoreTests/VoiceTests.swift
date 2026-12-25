import Foundation
import Testing
@testable import VoidCore

/// One at a time: they are hard work, and would hold up the tests that go by the clock.
@Suite("What the void sounds like", .serialized)
struct VoiceTests {
    /// Plays the voice into memory. A low rate keeps it quick.
    private struct Player {
        static let rate = 16_000.0
        var voice = VoidVoice(rate: rate)
        var left: [Float] = [], right: [Float] = []

        mutating func run(_ seconds: Double, open: Float = 0, closeness: Float = 0, side: Float = 0) {
            var state = VoidVoice.State()
            state.open = open
            state.closeness = closeness
            state.grip = closeness
            state.side = side
            voice.follow(state)
            let count = Int(seconds * Self.rate)
            var newLeft = [Float](repeating: 0, count: count), newRight = newLeft
            voice.render(left: &newLeft, right: &newRight, count: count)
            left += newLeft
            right += newRight
        }

        func loudness(_ from: Double, _ to: Double, of side: KeyPath<Player, [Float]> = \.left) -> Float {
            let part = self[keyPath: side][Int(from * Self.rate)..<Int(to * Self.rate)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(max(part.count, 1))).squareRoot()
        }

        var peak: Float { max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0) }
    }

    @Test("There is nothing to hear until something happens, and nothing again once it is over")
    func silence() {
        var player = Player()
        player.run(0.3)
        #expect(player.peak < 1e-9)
        #expect(player.voice.isSilent)
        player.voice.play(.open)
        player.run(0.5, open: 1)
        #expect(!player.voice.isSilent)
        player.voice.play(.leave)
        player.run(4)
        #expect(player.voice.isSilent, "or the audio hardware would never rest")
    }

    @Test("It gets louder the nearer something is, and stays calm about what is far away")
    func excitement() {
        var player = Player()
        player.run(1, open: 1)
        player.run(1, open: 1, closeness: 0.5)
        player.run(1, open: 1, closeness: 1)
        let far = player.loudness(0.5, 1), half = player.loudness(1.5, 2), near = player.loudness(2.5, 3)
        #expect(far < half && half < near)
        #expect(far < near / 8)
    }

    @Test("Nothing gets out at the horizon, and then it lands harder than anything before")
    func swallow() {
        var player = Player()
        player.run(0.5, open: 1, closeness: 1)
        player.voice.play(.swallow)
        player.run(1.6, open: 1, closeness: 1)
        let horizon = 0.5 + 0.8
        let held = player.loudness(0.2, 0.5), nothing = player.loudness(horizon + 0.015, horizon + 0.05), landing = player.loudness(horizon + 0.06, horizon + 0.2)
        #expect(nothing < held / 3)
        #expect(landing > held * 2)
        #expect(player.peak < 0.92)
    }

    @Test("What starts late still lands on time", arguments: [Float(0.2), 0.5])
    func late(_ delay: Float) {
        var player = Player()
        player.voice.play(.swallow, late: delay)
        player.run(1.2, open: 1, closeness: 1)
        // The moment of nothing is short, so it is only found where it belongs.
        let horizon = Double(0.8 - delay)
        let before = player.loudness(horizon - 0.05, horizon - 0.01), nothing = player.loudness(horizon + 0.015, horizon + 0.05)
        #expect(nothing < before / 3)
        #expect(player.loudness(horizon + 0.06, horizon + 0.2) > before)
    }

    @Test("A drag that never came near ends almost without a sound")
    func passingBy() {
        func leaving(after closeness: Float) -> Float {
            var player = Player()
            player.voice.play(.open)
            player.run(1, open: 1, closeness: closeness)
            player.voice.play(.leave)
            player.run(0.4)
            return player.loudness(1.05, 1.25)
        }
        #expect(leaving(after: 0) < leaving(after: 1) / 2)
    }

    @Test("It comes from the side the void is on, but not from that side alone")
    func side() {
        var player = Player()
        player.run(1, open: 1, closeness: 1, side: 1)
        let left = player.loudness(0.4, 1), right = player.loudness(0.4, 1, of: \.right)
        #expect(left < right * 0.8)
        #expect(left > right * 0.2)
    }

    @Test("Every sound can be heard, never clips, and ends", arguments: VoidVoice.Cue.allCases)
    func cues(_ cue: VoidVoice.Cue) {
        var player = Player()
        player.voice.play(cue)
        player.run(1.5)
        #expect(player.peak > 0.01)
        #expect(player.peak < 0.92)
        player.run(5)
        #expect(player.voice.isSilent)
        let isSound = player.left.allSatisfy { $0.isFinite }
        #expect(isSound)
    }
}
