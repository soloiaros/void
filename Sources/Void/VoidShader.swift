/// The void: a black hole in front of the real screen.
///
/// Three things make up the void. Lengths are in units that grow and shrink with it; the hole itself is `rim` of them wide,
/// so it can take up more or less of the void while the bending stays where it is:
/// - the screen behind, bent by a point-mass lens: lines bow around the hole, and a flipped second copy folds up inside the Einstein ring;
/// - a tilted disk of hot gas, found by tracing each light ray along its curved path, so the far side of the disk shows above the hole;
/// - the photon ring around the shadow, which doubles as the progress ring.
/// In front of it all is whatever is being dragged, once it is close enough to be pulled out of shape.
/// Compiled when the app starts, so building needs no Metal toolchain. Everything adjustable comes from `Tweaks`,
/// a struct made from the list in Tweaks.swift and put in front of this source.
let voidShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 screen;    // where the view sits on the display: xy origin, zw size, both as fractions of the display
    float4 item;      // what is dragged or was let go: xy centre, zw half size, in units
    float2 view;      // view size in pixels
    float2 hole;      // centre of the hole in pixels, y down
    float2 mouth;     // which way the hole opens up, and how far
    float shadow;     // one unit in pixels
    float rim;        // radius of the hole in units
    float time;
    float lens;       // how strongly the screen bends, 0 to 1
    float hasScreen;  // 1 when there is a picture of the screen
    float gas;        // brightness of the disk
    float flash;      // extra light while something is swallowed
    float heat;       // extra light while something is near
    float progress;   // -2 plain ring, -1 searching, 0 to 1 filled that far
    float itemShown;
    float itemPull;   // everything that was this close to the hole has gone down it, in units
    float itemTwist;  // how far the part at the hole has been turned, in radians
};

// `t.bendRadius` is the Einstein ring in units, and `t.bendReach` how many of those until nothing bends.

// How far out the gas can be seen around a hole of radius 1. Light bends, so it looks a little wider than it is.
static float gasEdge(constant Tweaks &t) { return 1.02 * t.gasOuter / (2.598 * sqrt(1.0 - 1.0 / t.gasOuter)); }

// Where the void ends. A larger hole takes room from what is around it, and only the last bit is added.
static float voidEdge(constant Uniforms &u, constant Tweaks &t) {
    return max(max(t.bendRadius * t.bendReach, gasEdge(t)), u.rim + 0.3);
}

vertex float4 voidVertex(uint id [[vertex_id]]) {
    return float4(float2((id << 1) & 2, id & 2) * 2.0 - 1.0, 0.0, 1.0);
}

// ---- The lens ----

// Where the light seen at `d` really came from.
static float2 unbent(float2 d, float strength, constant Uniforms &u, constant Tweaks &t) {
    float rr = max(dot(d, d), 0.04);
    float from = max(t.bendRadius, u.rim); // at full strength right up to the hole, however large it is
    float fade = 1.0 - smoothstep(from, max(t.bendRadius * t.bendReach, from + 0.3), sqrt(rr));
    return d * (1.0 - strength * t.bendRadius * t.bendRadius * fade / rr);
}

static float4 behind(texture2d<float> screen, float2 d, float strength, constant Uniforms &u, constant Tweaks &t) {
    constexpr sampler fine(filter::linear, mip_filter::linear, address::mirrored_repeat, max_anisotropy(12));
    if (u.hasScreen < 0.5) { return float4(0.0); }
    // The bend squeezes a wide area into a few pixels near the ring, so say how wide each sample has to be.
    float2 at = unbent(d, strength, u, t);
    float step = 1.0 / u.shadow;
    float2 scale = u.shadow / u.view * u.screen.zw;
    float2 across = (unbent(d + float2(step, 0.0), strength, u, t) - at) * scale;
    float2 down = (unbent(d + float2(0.0, step), strength, u, t) - at) * scale;
    float2 uv = u.screen.xy + (u.hole / u.view) * u.screen.zw + at * scale;
    return float4(screen.sample(fine, uv, gradient2d(across, down)).rgb, 1.0);
}

// ---- What is dragged ----

// It lies in front of the hole and runs down it like water down a drain: the nearer a part is, the further it has slid in,
// drawn out thin and turned on the way. This finds which part of the picture has ended up at `d`, from -1 to 1 each way.
static float2 slid(float2 d, constant Uniforms &u) {
    const float slip = 2.3;
    float r = max(length(d), 0.02);
    float before = pow(pow(r, slip) + pow(u.itemPull, slip), 1.0 / slip);
    float gone = 1.0 - r / before;                      // 0 where nothing has moved, 1 at the hole
    before += 0.05 * gone * u.itemPull * sin(7.0 * r + 11.0 * u.time); // ripples running in
    float turn = u.itemTwist * gone * gone, c = cos(turn), s = sin(turn);
    float2 way = d / r;
    return (float2(way.x * c - way.y * s, way.x * s + way.y * c) * before - u.item.xy) / max(u.item.zw, 0.001);
}

static float4 dragged(texture2d<float> picture, float2 d, float r, constant Uniforms &u, constant Tweaks &t) {
    constexpr sampler fine(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(12));
    if (u.itemShown <= 0.0) { return float4(0.0); }
    float2 at = slid(d, u);
    float step = 1.0 / u.shadow;
    float2 across = slid(d + float2(step, 0.0), u) - at, down = slid(d + float2(0.0, step), u) - at;
    float2 inside = clamp((1.0 - abs(at)) / max(abs(across) + abs(down), 0.0001) + 0.5, 0.0, 1.0);
    float cover = inside.x * inside.y;
    if (cover <= 0.0) { return float4(0.0); }
    float4 color = picture.sample(fine, at * 0.5 + 0.5, gradient2d(across * 0.5, down * 0.5)) * cover;
    // It glows as it crosses the ring, and goes dark on its way down.
    float gone = 1.0 - length(d) / max(length(at * u.item.zw + u.item.xy), 0.02);
    float off = (r - u.rim) / 0.42;
    color.rgb += color.a * float3(t.ringColor) * 0.55 * exp(-off * off) * saturate(gone * 2.0);
    return min(color, color.a) * smoothstep(0.12 * u.rim, 0.7 * u.rim, r) * u.itemShown;
}

// ---- The gas ----

static float hash(float3 p) {
    p = fract(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.x + p.y) * p.z);
}

static float noise(float3 p) {
    float3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float4 low = float4(hash(i), hash(i + float3(1, 0, 0)), hash(i + float3(0, 1, 0)), hash(i + float3(1, 1, 0)));
    float4 high = float4(hash(i + float3(0, 0, 1)), hash(i + float3(1, 0, 1)), hash(i + float3(0, 1, 1)), hash(i + float3(1, 1, 1)));
    float4 both = mix(low, high, f.z);
    return mix(mix(both.x, both.y, f.x), mix(both.z, both.w, f.x), f.y);
}

// Gas closer in orbits faster. Two copies take turns starting afresh, so the streaks never wind up into threads.
static float streaks(float angle, float radius, float time, constant Tweaks &t) {
    float speed = t.gasSpeed * pow(radius, -1.5), total = 0.0;
    for (int i = 0; i < 2; i++) {
        float phase = fract(time / 14.0 + 0.5 * float(i));
        float a = angle - speed * (phase - 0.5) * 14.0;
        float3 p = float3(cos(a) * 1.7, sin(a) * 1.7, radius * 1.5 + float(i) * 17.0);
        float n = 0.72 * noise(p) + 0.28 * noise(float3(p.xy * 1.6, radius * 4.6 + 5.0));
        total += n * (1.0 - abs(2.0 * phase - 1.0));
    }
    return total;
}

// Follows one ray of light past the hole and gathers what the disk adds. Lengths are in horizon radii.
// Returns the light, and in w how much of what lies behind still gets through.
static float4 disk(float2 d, float time, constant Tweaks &t) {
    if (dot(d, d) > gasEdge(t) * gasEdge(t)) { return float4(0.0, 0.0, 0.0, 1.0); }
    float roll = t.gasRoll * M_PI_F / 180.0, tilt = t.gasTilt * M_PI_F / 180.0;
    float3 normal = float3(-sin(roll) * sin(tilt), cos(roll) * sin(tilt), cos(tilt));
    float3 along = float3(cos(roll), sin(roll), 0.0);
    float3 across = cross(normal, along);

    float3 x = float3(d.x * 2.598, -d.y * 2.598, 13.0), v = float3(0.0, 0.0, -1.0);
    float3 spin = cross(x, v);
    float pull = -1.5 * dot(spin, spin);
    float side = dot(x, normal);
    float3 light = float3(0.0);
    float through = 1.0;
    int crossings = 0;

    for (int i = 0; i < 72; i++) {
        float rr = dot(x, x), r = sqrt(rr);
        if (r < 1.03 || (r > 13.5 && dot(x, v) > 0.0)) { break; }
        float dt = clamp(0.17 * (r - 0.4), 0.06, 1.6);
        v += 0.5 * dt * pull * x / (rr * rr * r);
        float3 next = x + v * dt;
        float nn = dot(next, next);
        v += 0.5 * dt * pull * next / (nn * nn * sqrt(nn));
        float now = dot(next, normal);
        if (side * now < 0.0) {
            if (++crossings > 2) { break; }
            float3 hit = mix(x, next, side / (side - now));
            float radius = length(hit);
            float thick = t.gasInner + 1.2; // full strength from here, thinning out towards the outer edge
            float body = smoothstep(t.gasInner, thick, radius) * (1.0 - smoothstep(thick - 0.1, max(t.gasOuter, thick), radius))
                * min(pow((thick + 0.2) / radius, 1.7), 1.2);
            // Light that has circled the hole once fades out underneath the ring. Any closer it would only sparkle.
            if (crossings == 2) { body *= smoothstep(1.2, 1.32, dot(d, d)); }
            if (body > 0.001) {
                float angle = atan2(dot(hit, across), dot(hit, along));
                float texture = streaks(angle, radius, time, t);
                // Gas coming towards us is brighter and bluer, gas going away is dimmer and redder.
                float beta = sqrt(0.5 / (radius - 1.0));
                float towards = dot(normalize(cross(normal, hit)), -normalize(v));
                float shift = sqrt((1.0 - beta * beta) * (1.0 - 1.0 / radius)) / (1.0 - beta * towards);
                float3 tint = mix(float3(t.gasCool), float3(t.gasWarm), smoothstep(0.45, 0.85, shift));
                tint = mix(tint, float3(t.gasHot), smoothstep(0.9, 1.25, shift));
                float dense = body * (0.45 + t.gasStreaks * texture);
                // The far side is dimmed a little more, which gathers the glare into one hot spot low on the near side.
                float near = mix(t.farSide, 1.0, smoothstep(-2.6, 0.9, hit.z));
                light += through * tint * dense * near * (0.10 * shift + t.hotSpot * pow(shift, t.hotSpotFocus));
                through *= 1.0 - min(t.gasOpacity * dense, 0.8);
            }
        }
        x = next;
        side = now;
    }
    return float4(light, through);
}

// ---- The ring ----

static float ringShare(float2 d, constant Uniforms &u, constant Tweaks &t) {
    if (u.progress < -1.5) { return t.ringShown; }
    float turn = fract(atan2(d.x, -d.y) / (2.0 * M_PI_F) + 1.0);  // from the top, clockwise
    if (u.progress < 0.0) {
        float tail = fract(turn - u.time * t.searchSpeed);
        return t.progressTrack + 0.95 * pow(tail, 3.0);
    }
    float soft = 0.006;
    float lit = smoothstep(u.progress + soft, u.progress - soft, turn) * step(0.0005, u.progress);
    return mix(t.progressTrack, 1.0, u.progress > 0.995 ? 1.0 : lit);
}

fragment float4 voidFragment(float4 position [[position]], constant Uniforms &u [[buffer(0)]], constant Tweaks &t [[buffer(1)]],
                             texture2d<float> screen [[texture(0)]], texture2d<float> picture [[texture(1)]]) {
    if (u.shadow < 0.75) { return float4(0.0); }
    float2 flat = (position.xy - u.hole) / u.shadow, d = flat;
    float wide = length(u.mouth);
    if (wide > 0.001) {
        // The hole opens up on the side of whatever comes near, like a mouth.
        float2 way = u.mouth / wide;
        float2 near = flat / u.rim;
        float ahead = dot(near, way);
        d -= u.rim * way * 0.5 * (ahead + sqrt(ahead * ahead + 0.25)) * wide / (1.0 + wide) * exp(-dot(near, near) / 9.0);
    }
    float r = length(d);
    float end = voidEdge(u, t);
    if (r > end * 1.3 && u.itemShown <= 0.0) { return float4(0.0); }
    float edge = max(t.bendRadius * t.bendReach, u.rim + 0.3);

    // What is behind. Red bends a little less than blue, as through glass.
    float lens = u.lens * t.bends * t.bendStrength;
    float beyond = r - u.rim, pixel = 1.0 / u.shadow;
    float shadow = 1.0 - smoothstep(-pixel, pixel, beyond);
    float4 base = shadow < 1.0 ? behind(screen, d, lens, u, t) : float4(0.0);
    if (lens > 0.01 && shadow < 1.0) {
        float4 less = behind(screen, d, lens * (1.0 - t.fringe), u, t);
        float4 more = behind(screen, d, lens * (1.0 + t.fringe), u, t);
        base = float4(less.r, base.g, more.b, base.a);
    }
    // Fading out where nothing bends any more hides the seam with the real screen.
    base *= 1.0 - smoothstep(edge * 0.985, edge, r) * u.hasScreen;

    // Light has a harder time getting out the closer it passes. This is what makes the hole read on a white page.
    float open = mix(t.nearLight, 1.0, smoothstep(-0.05, min(t.bendRadius - 1.0, edge - u.rim), beyond));
    open = mix(smoothstep(0.0, 0.75, beyond), open, u.gas); // just a tight dark rim around the small progress ring
    float keep = open * (1.0 - shadow);
    float3 color = base.rgb * keep;
    float alpha = 1.0 - (1.0 - base.a) * keep;

    float4 gas = float4(0.0, 0.0, 0.0, 1.0);
    if (u.gas > 0.01 && t.gasShown > 0.5) {
        // The gas is traced around a hole of radius 1 and wrapped around this one, squeezed if it would reach past the end of the void.
        float squeeze = max((gasEdge(t) - 1.0) / (end - u.rim), 1.0);
        float2 way = d / max(r, 0.001);
        gas = disk(way * (beyond < 0.0 ? r / u.rim : 1.0 + beyond * squeeze), u.time, t);
        gas.rgb *= t.gasBrightness * u.gas * (1.0 + 0.8 * u.flash + 0.9 * u.heat);
        gas.w = mix(1.0, gas.w, min(u.gas, 1.0));
    }
    color *= gas.w;
    alpha = 1.0 - (1.0 - alpha) * gas.w;

    // The ring keeps its distance from the hole. As the progress ring it is never too thin to read.
    float around = 1.0 + beyond;
    float off = (around - t.ringRadius) / (u.progress < -1.5 ? t.ringWidth : max(t.ringWidth, 0.09));
    off *= off;
    float share = ringShare(d, u, t);
    float3 light = gas.rgb + float3(t.ringColor) * exp(-off * off) * t.ringBrightness * share * (1.0 + 0.6 * u.flash + 0.5 * u.heat);
    // Haze close in, and a flare when something goes down.
    float side = 0.5 - 0.5 * dot(d / max(r, 0.01), float2(0.914, -0.407)); // 1 on the side coming towards us
    float haze = (t.haze + t.hazeSide * side * side) * u.gas * (1.0 - smoothstep(1.15, 2.6, around))
        + (t.halo * u.gas * (1.0 + 2.0 * u.heat) + t.flash * u.flash) * exp(-abs(around - t.ringRadius) / (0.22 + 0.3 * u.flash));
    light += float3(t.hazeColor) * haze * (1.0 - shadow);

    // Light adds up like exposure on film: strong light goes white instead of clipping.
    float3 glow = 1.0 - exp(-light);
    color = color + glow * (1.0 - color);
    alpha = 1.0 - (1.0 - alpha) * (1.0 - max(glow.r, max(glow.g, glow.b)));
    float4 item = dragged(picture, flat, r, u, t);
    color = item.rgb + color * (1.0 - item.a);
    alpha = item.a + alpha * (1.0 - item.a);
    return float4(min(color, alpha), alpha);
}
"""
