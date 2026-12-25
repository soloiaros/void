import CoreGraphics
import simd
import VoidCore

/// How the void moves. It has mass: it opens with a little spring, gets excited as something comes near, leans towards it,
/// pulls it out of shape, and swallows it once it is let go. Knows nothing about windows or graphics, so it can also be played back offline.
struct VoidScene {
    enum Stage: Equatable {
        case hidden, resting, inviting, working
    }

    struct Uniforms {
        var screen = SIMD4<Float>(0, 0, 1, 1)
        var item = SIMD4<Float>(repeating: 0)
        var view = SIMD2<Float>(1, 1)
        var hole = SIMD2<Float>(0, 0)
        var mouth = SIMD2<Float>(0, 0)
        var shadow: Float = 0
        var rim: Float = 1
        var time: Float = 0
        var lens: Float = 0
        var hasScreen: Float = 0
        var gas: Float = 1
        var flash: Float = 0
        var heat: Float = 0
        var progress: Float = -2
        var itemShown: Float = 0
        var itemPull: Float = 0
        var itemTwist: Float = 0
    }

    /// The unit everything is measured in, in points. The bending was first set out with its strongest ring 2.7 of them from the middle.
    static func unit(diameter: CGFloat) -> Float { Float(diameter) / 2 / 2.7 }
    /// How far out anything is drawn, in units: the end of the bending, of the gas or of the hole. The shader's `voidEdge` is the same.
    static func extent(_ tweaks: TweakValues) -> Float {
        let outer = tweaks["gasOuter"], gas = 1.02 * outer / (2.598 * (1 - 1 / outer).squareRoot())
        return max(tweaks["bendRadius"] * tweaks["bendReach"], gas, tweaks["hole"] + 0.3)
    }
    /// How far from its place any of it ever gets, in points: the whole lens at its largest, leaning included.
    static func reach(diameter: CGFloat, _ tweaks: TweakValues) -> CGFloat {
        let excite = tweaks["excite"]
        let units = extent(tweaks) * (openSize + tweaks["swell"]) * (1 + beating * excite)
            + max(tweaks["lean"] + trembling * excite * excite, tweaks["wander"])
        return CGFloat(unit(diameter: diameter) * units)
    }
    /// Room for all of that.
    static func viewSide(diameter: CGFloat, _ tweaks: TweakValues) -> CGFloat {
        ((reach(diameter: diameter, tweaks) + CGFloat(unit(diameter: diameter)) * 0.565) * 2).rounded()
    }
    /// How large it is with nothing near, next to its size at rest.
    private static let openSize: Float = 0.94
    private static let fallLength: Float = 1.05
    /// How sharply the pull sets in close to the hole. The shader's `slid` has the same.
    private static let slip: Float = 2.3
    /// How much an excited void beats, and how far it trembles.
    private static let beating: Float = 0.035, trembling: Float = 0.028
    /// Seconds from letting go until the void has settled again.
    var fallTime: Float { Self.fallLength / tweaks["swallowSpeed"] }

    var stage = Stage.hidden
    var tweaks = TweakValues()
    var unit = VoidScene.unit(diameter: 150)
    var progress: Double?
    var hasScreen = false
    /// Where the dragged item is, in points from the middle of the view with y down.
    var pointer: SIMD2<Float>?
    /// What is being dragged, once the void has hold of it and draws it. Set it from `grip`.
    var held: Item?
    var isCalm = false

    /// The middle of something flat, in points from the middle of the view with y down, and half its size.
    struct Item {
        var middle: SIMD2<Float>
        var half: SIMD2<Float>

        /// How far its nearest edge is from `point`; nothing when the point is on it.
        func gap(to point: SIMD2<Float>) -> Float { simd_length(simd_max(simd_abs(middle - point) - half, SIMD2(repeating: 0))) }
        /// How far its furthest corner is from `point`.
        func reach(from point: SIMD2<Float>) -> Float { simd_length(simd_abs(middle - point) + half) }
    }

    private(set) var shadow: Float = 0 // the unit as it is right now, while it opens, swells and closes
    private(set) var offset = SIMD2<Float>(0, 0)
    private var speed: Float = 0
    private var drift = SIMD2<Float>(0, 0)
    private var clock: Float = 40
    private var lens: Float = 0
    private var gas: Float = 1
    private var ring: Float = -2
    private var closeness: Float = 0
    private var beat: Float = 0
    private var mouth = SIMD2<Float>(0, 0)
    private var pull: Float = 0       // in points; see `itemPull` in the shader
    private var pullSpeed: Float = 0
    private var twist: Float = 0
    private var fall: Fall?

    private struct Fall {
        var item: Item
        var pull: Float               // what the void had already pulled in when it was let go
        var twist: Float
        var elapsed: Float = 0
        static let length = VoidScene.fallLength
        static let gone: Float = 0.80 // when the last of it passes the horizon
    }

    /// The hole's radius in units. The small progress ring always has the same one.
    private var rim: Float { 1 + (tweaks["hole"] - 1) * gas }
    /// The hole's radius in points when nothing is near.
    var holeRadius: Float { tweaks["hole"] * unit }

    /// How hard the void pulls at something there: 0 out of its reach, 1 once it is well over the edge of the hole.
    func grip(on item: Item) -> Float {
        let hole = tweaks["hole"], far = max(Self.extent(tweaks), hole + 2.6), close = hole * 0.6
        return simd_clamp((far - item.gap(to: offset) / unit) / (far - close), 0, 1)
    }

    /// The small progress ring doesn't bend anything, so there is no need to keep watching the screen.
    var isDoneBending: Bool { stage == .working && fall == nil && lens < 0.01 }

    /// Something was let go at `point` (points from the middle, y down). `half` is half its size in points.
    mutating func swallow(from point: SIMD2<Float>, half: SIMD2<Float>) {
        fall = Fall(item: Item(middle: point, half: half), pull: held == nil ? 0 : pull, twist: held == nil ? 0 : twist)
        held = nil
        progress = nil
    }

    mutating func reset() {
        let calm = isCalm, unit = unit, tweaks = tweaks
        self = VoidScene()
        isCalm = calm
        self.unit = unit
        self.tweaks = tweaks
    }

    mutating func step(_ dt: Float) {
        var near: Float = 0
        if stage == .inviting, let pointer {
            let far = holeRadius + unit * 10, close = holeRadius + unit * 0.4
            let t = simd_clamp((far - simd_length(pointer)) / (far - close), 0, 1)
            near = t * t * (3 - 2 * t)
        }
        if fall != nil { near = 1 }
        closeness += (near - closeness) * min(dt * 8, 1)
        let excitement = isCalm ? 0 : tweaks["excite"] * closeness
        clock += dt * tweaks["speed"] * (isCalm ? 0.3 : 1) * (1 + 2.5 * excitement)
        beat += dt * 2 * .pi * (1 + 2.4 * excitement) // its pulse quickens

        var target: Float
        switch stage {
        case .hidden: target = 0
        case .resting: target = unit
        case .inviting: target = unit * (Self.openSize + tweaks["swell"] * closeness)
        case .working: target = tweaks["progressSize"]
        }
        if var current = fall {
            current.elapsed += dt * tweaks["swallowSpeed"]
            // It swells as the picture goes in, then settles.
            let after = max(current.elapsed - Fall.gone * 0.8, 0)
            target = unit * (Self.openSize + tweaks["swell"] + 0.22 * max(sin(after * 9), 0))
            fall = current.elapsed < Fall.length ? current : nil
        } else if stage == .inviting {
            target *= 1 + Self.beating * excitement * sin(beat)
        }
        // Opening springs; collapsing is heavier and never bounces back.
        let growing = target > shadow
        let stiffness: Float = growing ? tweaks["openForce"] : 95, damping: Float = growing ? tweaks["openDamping"] : 19.5
        let steps = 4
        for _ in 0..<steps {
            speed += ((target - shadow) * stiffness - speed * damping) * dt / Float(steps)
            shadow = max(shadow + speed * dt / Float(steps), 0)
        }

        let ease = min(dt * 7, 1)
        let bends = hasScreen && stage != .working && stage != .hidden || (fall != nil)
        lens += ((bends ? 1 : (stage == .hidden ? lens : 0)) - lens) * ease
        gas += ((stage == .working && fall == nil ? 0 : 1) - gas) * ease
        ring = stage == .working && fall == nil ? Float(progress ?? -1) : -2

        // A slow wander keeps the lens alive; near a dragged item it leans over instead.
        let wander = isCalm || stage == .working ? 0 : tweaks["wander"] * unit * (1 - closeness)
        var goal = SIMD2(sin(clock * 0.55), sin(clock * 0.83 + 1)) * wander
        if stage == .inviting, fall == nil, let pointer, simd_length(pointer) > 1 {
            goal += simd_normalize(pointer) * min(simd_length(pointer) * 0.35, unit * tweaks["lean"]) * closeness
        }
        drift += (goal - drift) * min(dt * 5, 1)
        // It trembles, a little, when there is nearly something to eat.
        let shake = Self.trembling * unit * excitement * excitement * (fall == nil ? 1 : 0)
        offset = drift + SIMD2(sin(beat * 5.3) + sin(beat * 8.1 + 2), cos(beat * 6.7) + sin(beat * 9.7)) * shake * 0.5

        var way = SIMD2<Float>(0, 0)
        if let middle = fall?.item.middle ?? (stage == .inviting ? pointer : nil), simd_length(middle - offset) > 1 {
            way = simd_normalize(middle - offset) * tweaks["mouth"] * closeness * closeness
            if let fall { way *= 1 - simd_clamp(fall.elapsed / Fall.gone, 0, 1) }
        }
        mouth += (way - mouth) * min(dt * 9, 1)
        tug(dt)
    }

    /// Pulls at what is being dragged. The pull is on a spring, so a quick move stretches it and it snaps back.
    private mutating func tug(_ dt: Float) {
        guard let held else {
            pull = 0
            pullSpeed = 0
            twist = 0
            return
        }
        // First the nearest edge is drawn out into a tongue that finds the hole, then more and more of the rest runs after it.
        let grip = grip(on: held), slack = 1 - grip, gap = held.gap(to: offset), inside = holeRadius * 0.7
        // How much pull it takes to bring the nearest edge just inside the hole.
        let enough = gap > inside ? pow(pow(gap, Self.slip) - pow(inside, Self.slip), 1 / Self.slip) : 0
        let target = (enough * (1 - slack * slack * slack) + max(held.reach(from: offset) - enough, 0) * 0.6 * grip * grip) * tweaks["pull"]
        for _ in 0..<4 {
            pullSpeed += ((target - pull) * 190 - pullSpeed * 17) * dt / 4
            pull = max(pull + pullSpeed * dt / 4, 0)
        }
        twist += (1.5 * grip * grip * tweaks["twist"] - twist) * min(dt * 8, 1)
    }

    /// What it sounds like right now. At rest and as a progress ring it is quiet.
    var voice: VoidVoice.State {
        var out = VoidVoice.State()
        guard stage == .inviting || fall != nil else { return out }
        out.open = min(shadow / unit, 1.2)
        out.closeness = closeness
        out.grip = fall != nil ? 1 : held.map { grip(on: $0) } ?? 0
        out.pulse = sin(beat)
        out.horizon = horizon
        return out
    }

    /// Seconds from letting go until the last of it passes the horizon.
    var horizon: Float { Fall.gone / tweaks["swallowSpeed"] }

    /// `view` is the size in pixels, `scale` pixels per point, `screen` where the view sits on the display as fractions.
    func uniforms(view: SIMD2<Float>, scale: Float, screen: SIMD4<Float>) -> Uniforms {
        var out = Uniforms()
        out.view = view
        out.screen = screen
        out.hole = view / 2 + offset * scale
        out.shadow = shadow * scale
        out.rim = rim
        out.time = clock
        let excitement = isCalm ? 0 : tweaks["excite"] * closeness
        out.lens = lens * (1 + 0.3 * excitement)
        out.heat = excitement * (0.65 + 0.35 * sin(beat))
        out.mouth = mouth
        out.hasScreen = hasScreen && lens > 0.002 ? 1 : 0
        out.gas = gas
        out.progress = ring
        guard shadow > 1 else { return out }
        if let held {
            out.item = place(held)
            out.itemPull = pull / shadow
            out.itemTwist = twist
            out.itemShown = 1
        }
        guard let fall else { return out }

        // Let go, all of it follows: the edge of what has been pulled in sweeps out to the furthest corner, faster and faster.
        let t = min(fall.elapsed / Fall.gone, 1), sunk = pow(t, 2.2)
        var item = fall.item
        let whole = item.reach(from: offset) * 1.02
        item.middle += (offset - item.middle) * 0.3 * sunk
        out.item = place(item)
        out.itemPull = (fall.pull + (whole - fall.pull) * sunk) / shadow
        out.itemTwist = fall.twist + 3.4 * sunk * tweaks["twist"]
        out.itemShown = 1 - max((t - 0.93) / 0.07, 0)
        let pulse = (fall.elapsed - Fall.gone * 0.86) / (Fall.length - Fall.gone * 0.86)
        out.flash = pulse > 0 ? sin(min(pulse, 1) * .pi) : 0
        return out
    }

    /// The same item, in shadow radii from the hole.
    private func place(_ item: Item) -> SIMD4<Float> {
        let middle = (item.middle - offset) / shadow, half = item.half / shadow
        return SIMD4(middle.x, middle.y, half.x, half.y)
    }
}
