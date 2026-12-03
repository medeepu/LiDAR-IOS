// SiteScan look shaders (0.18). Used by SwiftUI's .colorEffect / .layerEffect (iOS 17+).
//
// Original shaders written for SiteScan. The look is inspired by animated "shader gradient"
// backgrounds and liquid-metal logo effects seen on the web; no third-party code is used.
//
// Heat and battery: both shaders are cheap per pixel (a handful of sin/noise calls, no loops
// over textures). They only re-run when SwiftUI redraws them, and the Swift side redraws at
// most 30 times a second, only on Home and About, only while PowerPolicy allows ambient motion,
// and never while a scan or AR screen is open. Otherwise each is drawn once and held.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// MARK: Noise helpers

static float ss_hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

/// Smooth value noise, 0...1.
static float ss_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = ss_hash(i);
    float b = ss_hash(i + float2(1.0, 0.0));
    float c = ss_hash(i + float2(0.0, 1.0));
    float d = ss_hash(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

/// Three octaves are enough for soft, blurry colour fields.
static float ss_fbm(float2 p) {
    float v = 0.0;
    float a = 0.55;
    for (int i = 0; i < 3; i++) {
        v += a * ss_noise(p);
        p = p * 2.03 + float2(17.1, 9.2);
        a *= 0.5;
    }
    return v;
}

// MARK: Aurora background

/// A slow, soft flow of three colours over a base, shaded like a gently waving surface, with a
/// fine film grain so it never bands. `time` is in seconds; `grain` 0...0.08.
[[ stitchable ]] half4 sitescanAurora(float2 position, half4 color, float2 size, float time,
                                      half4 base, half4 c1, half4 c2, half4 c3, float grain) {
    float2 uv = position / max(size, float2(1.0));
    float aspect = size.x / max(size.y, 1.0);
    float2 p = float2(uv.x * aspect, uv.y) * 1.35;
    float t = time * 0.075;   // 0.18.1: a little livelier

    // Domain warp: the second noise field is pushed around by the first, which gives the
    // liquid, folding look.
    float n1 = ss_fbm(p + float2(t * 1.0, -t * 0.7));
    float n2 = ss_fbm(p * 1.25 + n1 * 1.6 + float2(-t * 0.6, t * 0.45));

    half3 col = base.rgb;
    // Each colour sits in its own region so the screen keeps a clear top-to-bottom structure.
    float w1 = smoothstep(0.35, 0.85, n2) * (1.0 - uv.y * 0.55);
    float w2 = smoothstep(0.45, 0.95, n1 * 0.7 + (1.0 - uv.x) * 0.35) * (0.35 + uv.y * 0.5);
    float w3 = smoothstep(0.55, 0.95, n2 * 0.6 + uv.x * 0.25 + uv.y * 0.2);
    col = mix(col, c1.rgb, half(w1 * c1.a));
    col = mix(col, c2.rgb, half(w2 * c2.a));
    col = mix(col, c3.rgb, half(w3 * c3.a));

    // Soft "lit wave" shading, as if the gradient were a slowly rippling sheet.
    float wave = sin((n2 * 2.4 + uv.x * 1.3 - uv.y * 0.8 + t * 2.0) * 3.14159);
    col *= half(1.0 + wave * 0.05);

    // Film grain (static per pixel, shifts slowly with time so it never crawls).
    float g = ss_hash(position + floor(time * 4.0)) - 0.5;
    col += half(g * grain);

    return half4(clamp(col, half3(0.0), half3(1.0)), 1.0h);
}

// MARK: Liquid metal

/// Turns any opaque shape into flowing liquid chrome. The shape's own alpha edges are used as a
/// bevel: near an edge the reflection bends and a bright rim appears, as on poured metal.
/// `tint` colours the mid-tones; `time` in seconds.
[[ stitchable ]] half4 sitescanLiquidMetal(float2 position, SwiftUI::Layer layer, float2 size, float time, half4 tint) {
    half4 src = layer.sample(position);
    if (src.a < 0.004h) { return half4(0.0h); }

    // Edge normal from the alpha around this pixel (a cheap bevel).
    float e = 2.0;
    float ax = float(layer.sample(position + float2(e, 0.0)).a - layer.sample(position - float2(e, 0.0)).a);
    float ay = float(layer.sample(position + float2(0.0, e)).a - layer.sample(position - float2(0.0, e)).a);
    float2 n = float2(ax, ay);
    float edge = clamp(length(n), 0.0, 1.0);

    float2 uv = position / max(size, float2(1.0));
    float t = time * 0.55;

    // Flowing reflection bands, bent by a little noise and by the bevel.
    float warp = ss_noise(uv * 3.0 + float2(t * 0.35, -t * 0.25)) - 0.5;
    float band = uv.y * 1.6 - uv.x * 0.9 + warp * 0.55 + n.x * 0.35 - n.y * 0.45 + t * 0.18;
    float v = 0.5 + 0.5 * sin(band * 6.2831);
    v = pow(v, 1.35);

    half3 dark = half3(0.05h, 0.06h, 0.08h);   // ink (deepu.live)
    half3 bright = half3(0.93h, 0.97h, 1.0h);
    half3 mid = tint.rgb;
    half3 col = v < 0.5 ? mix(dark, mid, half(v * 2.0)) : mix(mid, bright, half((v - 0.5) * 2.0));

    // Specular glint that travels along the shape, and a bright rim at the bevel.
    float spec = pow(max(0.0, sin(band * 3.14159 + 1.1)), 28.0);
    col += half3(half(spec * 0.55));
    col = mix(col, bright, half(edge * 0.55));

    // A faint top-down light so the mark reads as a solid even when the bands are dark.
    col *= half(0.92 + (1.0 - uv.y) * 0.16);

    half a = src.a;
    return half4(clamp(col, half3(0.0), half3(1.0)) * a, a);
}
