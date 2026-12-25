import Foundation
import simd

/// What the void sounds like. Nothing is recorded: every sample is worked out from what the void is doing, by the same numbers
/// that move the picture, so the two can't come apart. Knows nothing about audio hardware, so it can also be played into a file.
///
/// While something is near, the space around the void ripples: soft rings that spread and slow down, some of them running
/// backwards. What is let go sinks in pitch as it falls, like light does, and drags a drone, a wind and an endlessly falling tone
/// down with it; at the horizon there is a moment of nothing at all, and then the weight of it lands.
public struct VoidVoice {
    /// What the void is doing right now.
    public struct State: Sendable, Equatable {
        /// How far it is open; 0 is silent.
        public var open: Float = 0
        /// How near the dragged thing is, from 0 to 1.
        public var closeness: Float = 0
        /// How hard it is being pulled, from 0 to 1.
        public var grip: Float = 0
        /// The beat of the void, from -1 to 1.
        public var pulse: Float = 0
        /// Where the void is on the display, from -1 on the left to 1 on the right.
        public var side: Float = 0
        /// Seconds from letting go until the last of it passes the horizon.
        public var horizon: Float = 0.8

        public init() {}
    }

    public enum Cue: Int, CaseIterable, Sendable {
        case open, leave, swallow, saved, failed, settle
    }

    public let rate: Float
    /// How loud it has been lately. It is over once this is next to nothing.
    public private(set) var level: Float = 0
    public var isSilent: Bool { level < 0.0002 && now.open < 0.001 && wanted.open == 0 }

    public init(rate: Double) {
        self.rate = Float(rate)
        room = Room(rate: Float(rate))
        dustCut = 1 - exp(-2 * .pi * 620 / Float(rate))
        blocking = 1 - 26 / Float(rate) * 2 * .pi
    }

    public mutating func follow(_ state: State) { wanted = state }

    /// `late` is how long ago it should have started.
    public mutating func play(_ cue: Cue, late: Float = 0) {
        cues[cue.rawValue] = max(late, 0)
        if cue == .swallow { horizon = max(wanted.horizon, 0.05) }
        if cue == .swallow { isFalling = true }
        if cue == .open {
            isFalling = false
            cues[Cue.leave.rawValue] = -1
            nearest = 0
        }
        if cue == .leave || cue == .swallow { cues[Cue.open.rawValue] = -1 }
    }

    public mutating func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        for index in 0..<count {
            if untilControl == 0 {
                control()
                untilControl = Self.block
            }
            untilControl -= 1
            let out = sample()
            left[index] = out.x
            right[index] = out.y
        }
    }

    // MARK: State

    /// Levels and pitches are worked out once every so many samples, and the levels glide from one to the next.
    private static let block = 16

    private var wanted = State()
    private var now = State()
    private var cues = SIMD8<Float>(repeating: -1) // seconds since each began, or -1
    private var horizon: Float = 0.8
    private var isFalling = false
    private var nearest: Float = 0 // the closest anything has come since it opened
    private var untilControl = 0

    private var drone = Bank(), tones = Bank(), weight = Bank(), chimes = Bank()
    private var fallLeft = Bank(), fallRight = Bank()
    private var ripplesLeft = Bank(), ripplesRight = Bank(), ripples = Ripples()
    private var fallen: Float = 0  // 1 while something falls in, which is when the drone, the wind and the endless fall are heard
    private var descent: Float = 0 // of the endless fall, in turns through all its octaves
    private var clock: Float = 0

    private var noise: UInt32 = 0x9E37_79B9
    // Wind on the left and right, then the rush of what falls, opens or closes on the left and right.
    private var low = SIMD4<Float>(repeating: 0), band = SIMD4<Float>(repeating: 0)
    private var cut = SIMD4<Float>(repeating: 0.02), narrow = SIMD4<Float>(repeating: 0.8)
    private var air = Glide4()
    private let dustCut: Float
    private var dust: Float = 0, dustLevel = Glide() // the rumble of the impact
    private var outside = Glide(1)                   // everything this side of the horizon
    private var growl = Glide(1)
    private var sides = Glide4(SIMD4(1, 1, 0, 0))
    private let blocking: Float
    private var steady = SIMD2<Float>(0, 0), before = SIMD2<Float>(0, 0)
    private let room: Room

    // MARK: Working out what to play

    private static let root: Float = 55

    private mutating func control() {
        let dt = Float(Self.block) / rate
        let ease = 1 - exp(-dt / 0.045)
        now.open += (wanted.open - now.open) * ease
        now.closeness += (wanted.closeness - now.closeness) * ease
        now.grip += (wanted.grip - now.grip) * ease
        now.pulse += (wanted.pulse - now.pulse) * ease
        now.side += (wanted.side - now.side) * ease
        clock += dt
        if clock > 1000 { clock -= 1000 }
        for index in 0..<8 where cues[index] >= 0 { cues[index] += dt }

        // While something falls, everything else is dragged down with it and makes way.
        let sinking = cues[Cue.swallow.rawValue] >= 0 ? min(cues[Cue.swallow.rawValue] / horizon, 1) : 0
        let open = min(max(now.open, 0), 1.3) * (1 - 0.75 * sinking), near = min(max(now.closeness, 0), 1), grip = min(max(now.grip, 0), 1)
        let beat = now.pulse * near
        nearest = max(nearest, near)

        // All of this gathers once something is let go. Before that there are only ripples.
        if cues[Cue.swallow.rawValue] < 0 { isFalling = false }
        fallen = isFalling ? min(fallen + dt / 0.38, 1) : max(fallen - dt / 0.2, 0)
        let deep = open * fallen * fallen * (3 - 2 * fallen)

        // The drone: two fifths and an octave, a hair apart in each ear so that it slowly turns.
        let body = deep * (0.05 + 0.95 * pow(near, 1.4)) * (1 + 0.42 * beat)
        let bright = deep * (0.02 + 0.98 * pow(near, 2)) * (1 + 0.55 * beat)
        let turn = 0.0016 * (1 + sin(clock * 0.9))
        drone.tune(SIMD8(1, 1.5, 3, 4, 1, 1.5, 3, 4) * (Self.root * exp2(-0.7 * sinking * sinking)) * SIMD8(lowHalf: SIMD4(repeating: 1 - turn), highHalf: SIMD4(repeating: 1 + turn)), rate)
        drone.aim(SIMD8(0.110 * body, 0.085 * body, 0.075 * bright, 0.050 * bright, 0.110 * body, 0.085 * body, 0.075 * bright, 0.050 * bright), Self.block)
        growl.aim(1 + 2.2 * near, Self.block)

        // The wind picks up and climbs.
        let swirl = 1 + 0.22 * sin(clock * 1.7) + 0.13 * sin(clock * 4.1 + 1)
        let windPitch = (170 + 780 * pow(near, 1.6) + 500 * grip) * swirl * (1 + 0.16 * beat)
        let wind = deep * (0.010 + 0.055 * pow(near, 1.5) + 0.030 * grip) * (1 + 0.35 * beat)

        // Falls through seven octaves at once: each part fades in at the top and out at the bottom, so there is no end to it.
        descent -= dt * (0.05 + 0.13 * grip)
        if descent < 0 { descent += 1 }
        var places = SIMD8<Float>(0, 1, 2, 3, 4, 5, 6, 7) / 8 + descent
        places.replace(with: places - 1, where: places .>= 1)
        var pitches = SIMD8<Float>(repeating: 0), bells = SIMD8<Float>(repeating: 0)
        for index in 0..<8 {
            pitches[index] = 42 * exp2(places[index] * 7)
            let bell = sin(.pi * places[index])
            bells[index] = bell * bell * bell
        }
        let falling = deep * 0.024 * pow(grip, 1.25) * (1 + 0.25 * beat)
        fallLeft.tune(pitches * 0.9975, rate)
        fallRight.tune(pitches * 1.0025, rate)
        fallLeft.aim(bells * falling, Self.block)
        fallRight.aim(bells * falling, Self.block)

        ripples.step(dt, near: near, level: min(open, 1) * (1 - fallen))
        ripplesLeft.tune(ripples.pitch, rate)
        ripplesRight.tune(ripples.pitch * 1.0015, rate)
        ripplesLeft.aim(ripples.left, Self.block)
        ripplesRight.aim(ripples.right, Self.block)

        var tone = SIMD8<Float>(repeating: 0), toneLevel = tone
        var heavy = SIMD8<Float>(repeating: 0), heavyLevel = heavy
        var chime = SIMD8<Float>(repeating: 0), chimeLevel = chime
        var rushPitch: Float = 400, rush: Float = 0, rushNarrow: Float = 0.8, dustWanted: Float = 0, gate: Float = 1

        // Opening: something large breathes in.
        if let t = time(of: .open, lasting: 0.75) {
            let rise = 1 - exp(-t / 0.16), shape = swell(t, up: 0.17, down: 0.55)
            tone[0] = 48 + 62 * rise; tone[1] = tone[0] * 2.003; tone[2] = tone[0] * 3.01
            toneLevel += SIMD8(0.042, 0.036, 0.020, 0, 0, 0, 0, 0) * shape
            rushPitch = 240 + 760 * shape
            rush = 0.048 * shape
        }
        // Closing with nothing in it: the breath goes out again. Every drag in a browser opens the void, so one that never
        // came near ends with hardly a sound.
        if let t = time(of: .leave, lasting: 0.6) {
            let sink = exp(-t / 0.16), shape = swell(t, up: 0.035, down: 0.5) * (0.3 + 0.7 * nearest)
            tone[0] = 52 + 110 * sink; tone[1] = tone[0] * 2.003; tone[2] = tone[0] * 3.01
            toneLevel += SIMD8(0.07, 0.055, 0.03, 0, 0, 0, 0, 0) * shape
            rushPitch = 130 + 620 * sink
            rush = 0.07 * shape
        }
        // Letting go: it stretches, slows down and reddens on the way in.
        let silence: Float = 0.055
        if let t = time(of: .swallow, lasting: horizon + 2.4) {
            let u = min(t / horizon, 1), redshift = exp2(-3.7 * pow(u, 1.75))
            if t < horizon {
                let gathers = 0.10 + 0.90 * pow(u, 1.6), start = min(t / 0.02, 1)
                tone[3] = 920 * redshift; tone[4] = tone[3] * 1.4983; tone[5] = tone[3] * 2.007; tone[6] = tone[3] * 3.02
                toneLevel += SIMD8(0, 0, 0, 0.12, 0.07, 0.055 + 0.03 * u, 0.035 + 0.045 * u, 0) * gathers * start
                rushPitch = 3400 * exp2(-4.1 * pow(u, 1.5))
                rush = max(rush, 0.26 * (0.12 + 0.88 * u * u) * start)
                rushNarrow = 0.55
            }
            // Nothing gets out.
            let after = t - horizon
            if after >= 0 { gate = after < silence ? 0 : min((after - silence) / 0.7, 1) }
            let hit = after - silence
            if hit >= 0 {
                let drop = exp(-hit / 0.050), land = min(hit / 0.003, 1)
                // Much of it is in the upper parts: a laptop's speakers play nothing of the lowest two.
                heavy = SIMD8(37 + 105 * drop, 74 + 150 * drop, 111 + 190 * drop, 185 + 280 * drop, 0, 0, 0, 259 + 420 * drop)
                heavyLevel = SIMD8(0.52 * exp(-hit / 0.34), 0.34 * exp(-hit / 0.26), 0.27 * exp(-hit / 0.22), 0.24 * exp(-hit / 0.17), 0, 0, 0, 0.17 * exp(-hit / 0.13)) * land
                dustWanted = 0.95 * exp(-hit / 0.11) * land
            }
        }
        // Moving the void to a new place: it sits down.
        if let t = time(of: .settle, lasting: 0.6) {
            let drop = exp(-t / 0.035), land = min(t / 0.003, 1)
            heavy[4] = 52 + 80 * drop; heavy[5] = 104 + 130 * drop; heavy[6] = 208 + 160 * drop
            heavyLevel += SIMD8(0, 0, 0, 0, 0.12 * exp(-t / 0.12), 0.08 * exp(-t / 0.09), 0.045 * exp(-t / 0.06), 0) * land
        }
        // Saved: two holes circle ever faster, become one, and the new one rings for a moment.
        if let t = time(of: .saved, lasting: 3.2) {
            let merge: Float = 0.40, top = Self.root * 8
            if t < merge {
                let u = t / merge, chirp = top * 0.25 * pow(1 - u * 0.9752, -0.375)
                chime[0] = chirp; chime[1] = chirp * 1.5
                chimeLevel += SIMD8(0.075, 0.032, 0, 0, 0, 0, 0, 0) * (min(t / 0.05, 1) * (0.25 + 0.75 * u))
            } else {
                let ring = t - merge, start = min(ring / 0.004, 1), fade = min((3.2 - t) / 0.8, 1)
                chime[0] = top; chime[1] = top * 1.5 // the same two carry on
                chimeLevel[0] += 0.085 * exp(-ring / 0.62); chimeLevel[1] += 0.045 * exp(-ring / 0.50)
                chime[2] = top * 2.002; chime[3] = top * 2.52; chime[4] = top * 4.01
                chimeLevel += SIMD8(0, 0, 0.034 * exp(-ring / 0.38), 0.022 * exp(-ring / 0.30), 0.009 * exp(-ring / 0.14), 0, 0, 0) * start
                chimeLevel *= fade
            }
        }
        // Failed: it won't go down. Two sour notes, the second one lower.
        if let t = time(of: .failed, lasting: 1.2) {
            let second = t >= 0.19, since = second ? t - 0.19 : t, sag = 1 - 0.13 * min(since / 0.35, 1), base = Self.root * (second ? 3 : 4) * sag
            chime[5] = base; chime[6] = base * 1.0595; chime[7] = base * 2.01
            chimeLevel += SIMD8(0, 0, 0, 0, 0, 0.095, 0.080, 0.038) * (min(since / 0.006, 1) * exp(-since / (second ? 0.26 : 0.075)))
        }

        tones.tune(tone, rate); tones.aim(toneLevel, Self.block)
        weight.tune(heavy, rate); weight.aim(heavyLevel, Self.block)
        chimes.tune(chime, rate); chimes.aim(chimeLevel, Self.block)
        dustLevel.aim(dustWanted, Self.block)
        // Shut within a few thousandths of a second, or the edge would click.
        outside.aim(gate < outside.value ? max(outside.value - dt / 0.006, gate) : gate, Self.block)

        func tan4(_ hertz: Float) -> Float { tan(.pi * min(max(hertz, 30), rate * 0.42) / rate) }
        // Before anything falls, the same air is the film on the ripples: a breath that comes and goes with them.
        let film = SIMD2(ripples.left.sum(), ripples.right.sum()) * 0.9, air0 = SIMD2<Float>(repeating: wind) + film
        let airPitch = 760 + (windPitch - 760) * fallen
        cut = SIMD4(tan4(airPitch * 0.94), tan4(airPitch * 1.06), tan4(rushPitch * 0.96), tan4(rushPitch * 1.04))
        narrow = SIMD4(0.75, 0.75, rushNarrow, rushNarrow)
        air.aim(SIMD4(air0.x, air0.y, rush, rush), Self.block)

        // Off to one side when the void is, though never all the way.
        let side = min(max(now.side, -1), 1) * 0.6
        sides.aim(SIMD4(1 - max(side, 0), 1 - max(-side, 0), 0, 0), Self.block)
    }

    private mutating func time(of cue: Cue, lasting length: Float) -> Float? {
        let t = cues[cue.rawValue]
        guard t >= 0 else { return nil }
        guard t < length else {
            cues[cue.rawValue] = -1
            return nil
        }
        return t
    }

    private func swell(_ t: Float, up: Float, down: Float) -> Float {
        let rise = min(t / up, 1), fall = min(max(1 - (t - up) / down, 0), 1)
        return rise * rise * (3 - 2 * rise) * fall * fall
    }

    // MARK: One sample

    private mutating func sample() -> SIMD2<Float> {
        // Two winds that mostly go their own way.
        let shared = hiss() * 0.5
        let own = SIMD4<Float>(hiss(), hiss(), hiss(), hiss())
        let grains: SIMD4<Float> = shared + own * 0.86
        let a1: SIMD4<Float> = 1 / (1 + cut * (cut + narrow)), a2 = cut * a1, a3 = cut * a2
        let rest = grains - low
        let through: SIMD4<Float> = a1 * band + a2 * rest
        let under: SIMD4<Float> = low + a2 * band + a3 * rest
        band = 2 * through - band
        low = 2 * under - low
        let blown: SIMD4<Float> = through * narrow * air.next() * 2.4

        let hum = drone.next(), drive = growl.next()
        // A little overdrive gives small speakers something to play where the lowest notes are out of their reach.
        let growlLeft = bend(hum.lowHalf.sum() * drive) / drive * 0.27, growlRight = bend(hum.highHalf.sum() * drive) / drive * 0.27
        let tone = tones.next().sum()
        let gate = outside.next()
        var dry = SIMD2(growlLeft + fallLeft.next().sum() + tone + blown.x + blown.z, growlRight + fallRight.next().sum() + tone + blown.y + blown.w) * gate

        dust += (hiss() - dust) * dustCut
        let impact = bend((weight.next().sum() + dust * 2.2 * dustLevel.next()) * 1.9)
        let bell = chimes.next().sum()

        let ring = SIMD2(ripplesLeft.next().sum(), ripplesRight.next().sum()) * gate

        let inside = SIMD2<Float>(repeating: impact * 0.32 + bell * 0.75)
        let far = room.next(dry * 0.34 + inside + ring * 0.9)
        dry += ring
        let pan = sides.next()
        dry += impact * 0.56 + bell
        var out = dry * SIMD2(pan.x, pan.y) + far * (0.25 + 0.75 * gate)

        // Takes out what no speaker can play, and rounds off the peaks.
        steady = blocking * (steady + out - before)
        before = out
        out = SIMD2(bend(steady.x), bend(steady.y)) * 0.92
        level = max(level * 0.99985, max(abs(out.x), abs(out.y)))
        return out
    }

    private mutating func hiss() -> Float {
        noise ^= noise << 13
        noise ^= noise >> 17
        noise ^= noise << 5
        return Float(Int32(bitPattern: noise)) * (1 / 2_147_483_648)
    }

    /// Straight for quiet sounds, and never past 1.
    private func bend(_ x: Float) -> Float {
        let x = min(max(x, -3), 3)
        return x * (27 + x * x) / (27 + 9 * x * x)
    }

    // MARK: Parts

    private struct Glide {
        var value: Float
        var step: Float = 0
        init(_ value: Float = 0) { self.value = value }
        mutating func aim(_ goal: Float, _ count: Int) { step = (goal - value) / Float(count) }
        mutating func next() -> Float {
            value += step
            return value
        }
    }

    private struct Glide4 {
        var value: SIMD4<Float>
        var step = SIMD4<Float>(repeating: 0)
        init(_ value: SIMD4<Float> = SIMD4(repeating: 0)) { self.value = value }
        mutating func aim(_ goal: SIMD4<Float>, _ count: Int) { step = (goal - value) / Float(count) }
        mutating func next() -> SIMD4<Float> {
            value += step
            return value
        }
    }

    /// Eight pure tones.
    private struct Bank {
        var turn = SIMD8<Float>(repeating: 0) // where each is in its wave, from 0 to 1
        var speed = SIMD8<Float>(repeating: 0)
        var level = SIMD8<Float>(repeating: 0)
        var step = SIMD8<Float>(repeating: 0)

        mutating func tune(_ hertz: SIMD8<Float>, _ rate: Float) { speed = hertz / rate }
        mutating func aim(_ goal: SIMD8<Float>, _ count: Int) { step = (goal - level) / Float(count) }

        mutating func next() -> SIMD8<Float> {
            turn += speed
            turn.replace(with: turn - 1, where: turn .>= 1)
            level += step
            // Two parabolas and a correction, within a thousandth of a sine.
            let t: SIMD8<Float> = 0.5 - turn
            let wave: SIMD8<Float> = 8 * t - 16 * (t * simd_abs(t))
            let round: SIMD8<Float> = wave * simd_abs(wave) - wave
            return (wave + 0.225 * round) * level
        }
    }

    /// Rings spreading over something thick, four at a time. Each is a soft tone that comes in waves: quick ones at first, then slower
    /// and slower. Every third or so runs the other way in time and closes in on itself. How near something is makes them come
    /// more often and bend further, but never higher or much louder, or it would sound like an engine.
    private struct Ripples {
        private struct Ring {
            var age: Float = 0, length: Float = 0
            var pitch: Float = 200, bend: Float = 0, speed: Float = 1
            var wave: Float = 0     // which wave it is at, in turns
            var side: Float = 0     // how far one ear is ahead of the other, in turns
            var isBackwards = false
        }

        /// Two tones for each ring: the ring, and a fainter one above that it catches the light with.
        private(set) var pitch = SIMD8<Float>(repeating: 200)
        private(set) var left = SIMD8<Float>(repeating: 0), right = SIMD8<Float>(repeating: 0)
        private var rings = (Ring(), Ring(), Ring(), Ring())
        private var next = 0, last = 0
        private var wait: Float = 0.04
        private var seed: UInt32 = 0x2545_F491

        /// Close together and in no key, so that it never turns into a tune.
        private static let pitches: [Float] = [174, 197, 218, 247, 262, 294, 331, 349]

        mutating func step(_ dt: Float, near: Float, level: Float) {
            let isNear = near > 0.12 && level > 0.01
            wait -= dt
            if isNear, wait <= 0 {
                start(near)
                wait = (0.62 - 0.30 * near) * (0.65 + 0.75 * chance())
            } else if !isNear {
                wait = min(max(wait, 0), 0.04)
            }
            let loud = 0.027 * level * near.squareRoot() * min(near / 0.3, 1)
            rings.0 = played(rings.0, 0, dt, loud)
            rings.1 = played(rings.1, 1, dt, loud)
            rings.2 = played(rings.2, 2, dt, loud)
            rings.3 = played(rings.3, 3, dt, loud)
        }

        private mutating func start(_ near: Float) {
            var ring = Ring()
            ring.length = 1.0 + 0.55 * chance()
            var note = Int(chance() * 7.99)
            if note == last { note = (note + 3) % 8 }
            last = note
            ring.pitch = Self.pitches[note] * (0.985 + 0.03 * chance())
            ring.bend = (0.014 + 0.030 * near) * (0.6 + 0.8 * chance())
            ring.speed = 0.85 + 0.35 * near + 0.2 * chance()
            ring.side = chance() < 0.5 ? 0.22 : -0.22
            ring.isBackwards = chance() < 0.36
            switch next {
            case 0: rings.0 = ring
            case 1: rings.1 = ring
            case 2: rings.2 = ring
            default: rings.3 = ring
            }
            next = (next + 1) % 4
        }

        private mutating func played(_ old: Ring, _ index: Int, _ dt: Float, _ loud: Float) -> Ring {
            var ring = old
            guard ring.age < ring.length else {
                left[index] = 0; right[index] = 0; left[index + 4] = 0; right[index + 4] = 0
                return ring
            }
            ring.age += dt
            let way = min(ring.age / ring.length, 1), time = ring.isBackwards ? 1 - way : way
            ring.wave += dt * ring.speed * (4 + 8 * exp(-time * 4))
            let rise = min(time / 0.10, 1), swell = rise * rise * (3 - 2 * rise) * (1 - time) * (1 - time)
            // Waves with soft crests and still troughs between them.
            func crest(_ turn: Float) -> Float {
                let height = 0.5 + 0.5 * cos(2 * .pi * turn)
                return 0.10 + 0.90 * height * height.squareRoot()
            }
            let nearer = crest(ring.wave + ring.side / 2), farther = crest(ring.wave - ring.side / 2)
            // The surface leans with every wave, and sags as it calms down.
            let lean = 1 + ring.bend * sin(2 * .pi * ring.wave) * (1 - 0.6 * time)
            pitch[index] = ring.pitch * lean * exp2(-0.09 * time)
            pitch[index + 4] = pitch[index] * 2.43
            left[index] = loud * swell * nearer
            right[index] = loud * swell * farther
            left[index + 4] = left[index] * 0.16 * swell * nearer
            right[index + 4] = right[index] * 0.16 * swell * farther
            return ring
        }

        private mutating func chance() -> Float {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return Float(seed >> 8) / 16_777_216
        }
    }

    /// A very large, dark space: eight echoes that keep feeding each other.
    private final class Room {
        private let lines: UnsafeMutablePointer<Float>
        private let size: Int
        private let lengths: SIMD8<Int32>
        private let keep: SIMD8<Float>
        private let dark: Float
        private var place = 0
        private var dull = SIMD8<Float>(repeating: 0)

        init(rate: Float) {
            let times = SIMD8<Float>(0.0437, 0.0531, 0.0613, 0.0719, 0.0833, 0.0917, 0.1039, 0.1171), decay: Float = 2.6
            size = Int(rate * 0.125) + 1
            lines = .allocate(capacity: size * 8)
            lines.initialize(repeating: 0, count: size * 8)
            var lengths = SIMD8<Int32>(repeating: 1), keep = SIMD8<Float>(repeating: 0)
            for index in 0..<8 {
                lengths[index] = Int32(times[index] * rate)
                keep[index] = pow(10, -3 * times[index] / decay)
            }
            self.lengths = lengths
            self.keep = keep
            dark = 1 - exp(-2 * .pi * 2300 / rate)
        }

        deinit { lines.deallocate() }

        func next(_ into: SIMD2<Float>) -> SIMD2<Float> {
            var heard = SIMD8<Float>(repeating: 0)
            for index in 0..<8 {
                var from = place - Int(lengths[index])
                if from < 0 { from += size }
                heard[index] = lines[index * size + from]
            }
            dull += (heard - dull) * dark
            let back = dull * keep
            let fresh = SIMD8<Float>(into.x, into.y, into.x, into.y, into.x, into.y, into.x, into.y)
            let shared: Float = back.sum() * 0.25
            let mixed: SIMD8<Float> = back - shared + fresh * 0.35
            for index in 0..<8 { lines[index * size + place] = mixed[index] + 1e-18 } // never quite nothing, which some processors are slow at
            place += 1
            if place == size { place = 0 }
            let left: SIMD4<Float> = heard.evenHalf * SIMD4<Float>(1, -1, 1, -1), right: SIMD4<Float> = heard.oddHalf * SIMD4<Float>(1, 1, -1, -1)
            return SIMD2<Float>(left.sum(), right.sum()) * 0.42
        }
    }
}
