/// The void: a whirlpool with a breathing, uneven mouth, sea-glass threads and a copper crescent that orbits the rim.
/// When a picture of the screen behind it is available, it bends that picture inwards like a lens.
/// Compiled when the app starts, so building needs no Metal toolchain.
let voidShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms { float time; float pull; float radius; float flash; float lens; };
struct Varying { float4 position [[position]]; float2 uv; };

vertex Varying voidVertex(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    Varying out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.uv = corner * 2.0 - 1.0;
    return out;
}

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

// Value noise that repeats every `period` cells along y, so it joins up around the circle.
static float noise(float2 p, float period) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float y0 = fmod(fmod(i.y, period) + period, period);
    float y1 = fmod(y0 + 1.0, period);
    return mix(mix(hash(float2(i.x, y0)), hash(float2(i.x + 1.0, y0)), f.x),
               mix(hash(float2(i.x, y1)), hash(float2(i.x + 1.0, y1)), f.x), f.y);
}

// The screen behind, seen through the void: pulled towards the middle and wound around it.
static float3 bent(texture2d<float> screen, float2 p, float r, float radius, float core, float pull, float spread) {
    constexpr sampler linear(filter::linear, address::mirrored_repeat);
    float reach = 1.0 - smoothstep(0.45, 0.97, r);
    float source = r - spread * core * core * (1.25 + 0.5 * pull) * reach / max(r, 0.05);
    float twist = (0.55 + 0.9 * pull) * reach * reach;
    float2 way = p / max(r, 0.001);
    way = float2(way.x * cos(twist) - way.y * sin(twist), way.x * sin(twist) + way.y * cos(twist));
    float2 at = way * source * radius;
    return screen.sample(linear, float2(0.5 + 0.5 * at.x, 0.5 - 0.5 * at.y)).rgb;
}

fragment float4 voidFragment(Varying in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                             texture2d<float> screen [[texture(0)]]) {
    float radius = max(u.radius, 0.001);
    float2 p = in.uv / radius;
    float r = length(p);
    if (r > 1.0) { return float4(0.0); }
    float angle = atan2(p.y, p.x);
    float turn = angle / (2.0 * M_PI_F) + 0.5;
    float depth = log(max(r, 0.02));

    // Spiral coordinates: moving inward also moves around, more tightly when something is being pulled in.
    float spin = turn + depth * (0.42 + 0.22 * u.pull) + u.time * 0.10;
    float fall = depth * 2.2 + u.time * 0.55;
    float broad = noise(float2(fall, spin * 5.0), 5.0);
    float fine = noise(float2(fall * 2.1 + 7.0, spin * 14.0 + broad * 1.5), 14.0);
    float hair = noise(float2(fall * 1.3 + 19.0, spin * 40.0 + broad * 3.0), 40.0);

    // The mouth is never quite round, and breathes.
    float lobes = sin(angle * 3.0 + u.time * 0.7) * 0.030 + sin(angle * 2.0 - u.time * 0.45) * 0.022;
    float core = (0.27 + 0.08 * u.pull) * (1.0 + lobes * 2.4 + 0.03 * sin(u.time * 1.3));
    float hole = 1.0 - smoothstep(core, core + 0.045, r);
    float rim = 1.0 - smoothstep(0.78, 0.99, r);
    float edge = (1.0 - smoothstep(0.50, 1.0, r + (broad - 0.5) * 0.42)) * rim;

    // With the screen showing through, the ink thins out so the bending can be seen.
    float ink = clamp(edge * (0.62 + 0.55 * fine), 0.0, 1.0) * mix(1.0, 0.42 + 0.3 * smoothstep(0.7, 0.3, r), u.lens);
    float threads = smoothstep(0.60, 0.95, hair) * (0.35 + 0.65 * broad) * edge * smoothstep(core, core + 0.18, r);

    float orbit = pow(max(cos(angle - u.time * 0.9), 0.0), 2.5);
    float from = r - core;
    float ember = exp(-pow((from - 0.045) / 0.030, 2.0)) * (0.16 + orbit) + exp(-max(from, 0.0) / 0.10) * orbit * 0.45 * (1.0 - hole);
    ember *= (0.75 + 0.5 * fine) * (0.85 + 0.5 * u.pull);

    float3 deep = mix(float3(0.012, 0.045, 0.060), float3(0.045, 0.125, 0.145), broad);
    float3 glass = float3(0.52, 0.86, 0.82);
    float3 copper = mix(float3(0.86, 0.36, 0.14), float3(1.0, 0.76, 0.48), clamp(ember, 0.0, 1.0));

    float3 light = glass * (threads * 0.75 + u.flash * edge * 0.35) + copper * ember;
    float glow = clamp(max(max(light.r, light.g), light.b), 0.0, 1.0);

    float3 color = deep * ink;
    float alpha = ink;
    if (u.lens > 0.001) {
        // Red, green and blue bend by slightly different amounts, as they would through glass.
        float3 behind = float3(bent(screen, p, r, radius, core, u.pull, 0.94).r,
                               bent(screen, p, r, radius, core, u.pull, 1.00).g,
                               bent(screen, p, r, radius, core, u.pull, 1.06).b);
        float shown = u.lens * rim * (1.0 - ink);
        color += behind * shown;
        alpha += shown;
    }
    color = color * (1.0 - glow * 0.6) + light;
    alpha = max(alpha, glow);
    return float4(min(color * (1.0 - hole), 1.0), max(alpha, hole));
}
"""
