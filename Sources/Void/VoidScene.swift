import CoreGraphics
import simd
import VoidCore

/// How the void moves. It has mass: it opens with a little spring, swells as something comes near, leans towards it,
/// and pulls whatever is let go into a spiral. Knows nothing about windows or graphics, so it can also be played back offline.
struct VoidScene {
    enum Stage: Equatable {
        case hidden, resting, inviting, working
    }

    struct Uniforms {
        var screen = SIMD4<Float>(0, 0, 1, 1)
        var item = SIMD4<Float>(repeating: 0)
        var view = SIMD2<Float>(1, 1)
        var hole = SIMD2<Float>(0, 0)
        var itemWay = SIMD2<Float>(1, 0)
        var shadow: Float = 0
        var time: Float = 0
        var lens: Float = 0
        var hasScreen: Float = 0
        var gas: Float = 1
        var flash: Float = 0
        var progress: Float = -2
        var itemShown: Float = 0
        var itemBend: Float = 0
    }

    /// The Einstein ring is 2.7 shadow radii out, and it is what reads as the void's size.
    static func shadowRadius(diameter: CGFloat) -> Float { Float(diameter) / 2 / 2.7 }
    /// How far out anything is drawn, in shadow radii: the end of the bending or of the gas, whichever is further.
    static func extent(_ tweaks: TweakValues) -> Float { max(tweaks["bendRadius"] * tweaks["bendReach"], 4.13) }
    /// Room for the whole lens at its largest, leaning included.
    static func viewSide(diameter: CGFloat, _ tweaks: TweakValues) -> CGFloat {
        let room = extent(tweaks) * (openSize + tweaks["swell"]) + max(tweaks["lean"], tweaks["wander"]) + 0.565
        return (CGFloat(shadowRadius(diameter: diameter) * room) * 2).rounded()
    }
    /// How large it is with nothing near, next to its size at rest.
    private static let openSize: Float = 0.94
    private static let fallLength: Float = 1.05
    /// Seconds from letting go until the void has settled again.
    var fallTime: Float { Self.fallLength / tweaks["swallowSpeed"] }

    var stage = Stage.hidden
    var tweaks = TweakValues()
    var baseShadow = VoidScene.shadowRadius(diameter: 150)
    var progress: Double?
    var hasScreen = false
    /// Where the dragged item is, in points from the middle of the view with y down.
    var pointer: SIMD2<Float>?
    var isCalm = false

    private(set) var shadow: Float = 0
    private(set) var offset = SIMD2<Float>(0, 0)
    private var speed: Float = 0
    private var drift = SIMD2<Float>(0, 0)
    private var clock: Float = 40
    private var lens: Float = 0
    private var gas: Float = 1
    private var ring: Float = -2
    private var closeness: Float = 0
    private var fall: Fall?

    private struct Fall {
        var start: SIMD2<Float>
        var half: SIMD2<Float>
        var elapsed: Float = 0
        static let length = VoidScene.fallLength
        static let gone: Float = 0.80 // when the picture passes the horizon
    }

    /// The small progress ring doesn't bend anything, so there is no need to keep watching the screen.
    var isDoneBending: Bool { stage == .working && fall == nil && lens < 0.01 }

    /// Something was let go at `point` (points from the middle, y down). `half` is half its size in points.
    mutating func swallow(from point: SIMD2<Float>, half: SIMD2<Float>) {
        fall = Fall(start: point, half: half)
        progress = nil
    }

    mutating func reset() {
        let calm = isCalm, base = baseShadow, tweaks = tweaks
        self = VoidScene()
        isCalm = calm
        baseShadow = base
        self.tweaks = tweaks
    }

    mutating func step(_ dt: Float) {
        var near: Float = 0
        if stage == .inviting, let pointer {
            let far = baseShadow * 11, close = baseShadow * 1.4
            let t = simd_clamp((far - simd_length(pointer)) / (far - close), 0, 1)
            near = t * t * (3 - 2 * t)
        }
        if fall != nil { near = 1 }
        closeness += (near - closeness) * min(dt * 8, 1)
        clock += dt * tweaks["speed"] * (isCalm ? 0.3 : 1) * (1 + 1.5 * closeness)

        var target: Float
        switch stage {
        case .hidden: target = 0
        case .resting: target = baseShadow
        case .inviting: target = baseShadow * (Self.openSize + tweaks["swell"] * closeness)
        case .working: target = tweaks["progressSize"]
        }
        if var current = fall {
            current.elapsed += dt * tweaks["swallowSpeed"]
            // It swells as the picture goes in, then settles.
            let after = max(current.elapsed - Fall.gone * 0.8, 0)
            target = baseShadow * (Self.openSize + tweaks["swell"] + 0.22 * max(sin(after * 9), 0))
            fall = current.elapsed < Fall.length ? current : nil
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
        let wander = isCalm || stage == .working ? 0 : tweaks["wander"] * baseShadow * (1 - closeness)
        var goal = SIMD2(sin(clock * 0.55), sin(clock * 0.83 + 1)) * wander
        if stage == .inviting, fall == nil, let pointer, simd_length(pointer) > 1 {
            goal += simd_normalize(pointer) * min(simd_length(pointer) * 0.35, baseShadow * tweaks["lean"]) * closeness
        }
        drift += (goal - drift) * min(dt * 5, 1)
        offset = drift
    }

    /// `view` is the size in pixels, `scale` pixels per point, `screen` where the view sits on the display as fractions.
    func uniforms(view: SIMD2<Float>, scale: Float, screen: SIMD4<Float>) -> Uniforms {
        var out = Uniforms()
        out.view = view
        out.screen = screen
        out.hole = view / 2 + offset * scale
        out.shadow = shadow * scale
        out.time = clock
        out.lens = lens
        out.hasScreen = hasScreen && lens > 0.002 ? 1 : 0
        out.gas = gas
        out.progress = ring
        guard let fall, shadow > 1 else { return out }

        // The picture spirals in along a quarter turn, faster and faster, drawn out towards the hole as tides would.
        let t = min(fall.elapsed / Fall.gone, 1), sunk = t * t * (1.6 - 0.6 * t)
        let start = (fall.start - offset) / shadow
        let turn = 1.9 * sunk * sunk, c = cos(turn), s = sin(turn)
        let at = SIMD2(start.x * c - start.y * s, start.x * s + start.y * c) * (1 - sunk)
        let size = fall.half / shadow * (1 - 0.86 * sunk)
        let draw = 1 + 1.5 * sunk * (1 - sunk * 0.4)
        // The picture starts upright and turns to point at the hole as the pull takes over.
        let upright = SIMD2<Float>(1, 0)
        let inward = simd_length(at) > 0.001 ? simd_normalize(at) * (at.x < 0 ? -1 : 1) : upright
        let lean = min(sunk * 2.2, 1)
        out.itemWay = simd_normalize(upright * (1 - lean) + inward * lean)
        out.item = SIMD4(at.x, at.y, size.x * draw, size.y / draw.squareRoot())
        let hold = min(fall.elapsed / 0.24, 1)
        // The closer it gets, the less room the light has to bend, so the ring it makes closes in on the hole.
        let closing = simd_clamp((t - 0.42) / 0.58, 0, 1)
        out.itemBend = hold * hold * (3 - 2 * hold) * (1 - 0.84 * closing * closing * (1.5 - 0.5 * closing))
        out.itemShown = 1 - max((t - 0.93) / 0.07, 0)
        let pulse = (fall.elapsed - Fall.gone * 0.86) / (Fall.length - Fall.gone * 0.86)
        out.flash = pulse > 0 ? sin(min(pulse, 1) * .pi) : 0
        return out
    }
}
