/// The void itself: an ink whirlpool with pale threads falling into a black centre.
/// Compiled when the app starts, so building needs no Metal toolchain.
let voidShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms { float time; float pull; float radius; float flash; };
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

fragment float4 voidFragment(Varying in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float r = length(in.uv) / max(u.radius, 0.001);
    if (r > 1.0) { return float4(0.0); }
    float turn = atan2(in.uv.y, in.uv.x) / (2.0 * M_PI_F) + 0.5;
    float depth = log(max(r, 0.02));

    // Spiral coordinates: moving inward also moves around, more tightly when something is being pulled in.
    float wind = 0.42 + 0.22 * u.pull;
    float spin = turn + depth * wind + u.time * 0.10;
    float fall = depth * 2.2 + u.time * 0.55;

    float broad = noise(float2(fall, spin * 5.0), 5.0);
    float fine = noise(float2(fall * 2.1 + 7.0, spin * 14.0 + broad * 1.5), 14.0);
    float hair = noise(float2(fall * 1.3 + 19.0, spin * 40.0 + broad * 3.0), 40.0);

    float core = 0.30 + 0.07 * u.pull;
    float hole = 1.0 - smoothstep(core, core + 0.05, r);
    float edge = (1.0 - smoothstep(0.52, 1.0, r + (broad - 0.5) * 0.42)) * (1.0 - smoothstep(0.78, 0.99, r));
    float ink = clamp(edge * (0.62 + 0.55 * fine), 0.0, 1.0);

    float threads = smoothstep(0.62, 0.95, hair) * (0.35 + 0.65 * broad) * edge * smoothstep(core, core + 0.16, r);
    float lip = exp(-pow((r - core - 0.035) / 0.028, 2.0)) * (0.35 + 0.65 * fine);

    float3 body = mix(float3(0.035, 0.045, 0.075), float3(0.10, 0.13, 0.19), broad);
    float3 pale = float3(0.80, 0.87, 0.96);
    float3 color = body + pale * (threads * 0.75 + lip * (0.55 + 0.45 * u.pull) + u.flash * edge * 0.35);
    color *= 1.0 - hole;
    float alpha = max(max(ink, hole), clamp(threads + lip, 0.0, 1.0) * edge);
    return float4(color * alpha, alpha);
}
"""
