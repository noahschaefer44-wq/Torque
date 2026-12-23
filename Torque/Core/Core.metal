#include <metal_stdlib>
using namespace metal;
#include "CoreMath.h"

// Aufbau muss zu CoreUniforms in CoreRenderer.swift passen: nur float4, damit nichts verrutscht.
struct CoreUniforms {
    float4 time;     // x Phase, y Pegel, z Seitenverhältnis (B/H), w Impuls
    float4 weights;  // Ruhe, Zuhören, Denken, Sprechen
    float4 place;    // xy Mitte (NDC), z Radius (Anteil der halben Höhe), w Punktgröße in Pixeln
    float4 tilt;     // xy Neigung, z Achtung-Gewicht, w Partikelzahl
    float4 colorA;   // rgb Hauptfarbe, w Helligkeit
    float4 colorB;   // rgb Zweitfarbe, w Uhrzeit für Korn
};

struct PointOut {
    float4 position [[position]];
    float size [[point_size]];
    float3 color;
};

vertex PointOut coreVertex(uint vid [[vertex_id]], constant CoreUniforms &u [[buffer(0)]]) {
    float id = float(vid);
    float3 p = particle(id, u.tilt.w, u.time.x, u.time.y, u.weights, u.tilt.z, u.time.w);
    p = rotY(p, u.tilt.x);
    p = rotX(p, u.tilt.y);
    float z = 1.0 / (2.6 - p.z);
    float2 q = p.xy * z * 2.6 * u.place.z;
    PointOut o;
    o.position = float4(u.place.x + q.x / u.time.z, u.place.y + q.y, 0.0, 1.0);
    float depth = smoothstep(-1.1, 1.1, p.z);
    float sp = sparkle(id, u.time.x);
    o.size = max(1.0, u.place.w * (0.55 + depth * 0.95) * (sp > 1.6 ? 1.7 : 1.0));
    float r = length(p);
    float3 col = mix(u.colorA.rgb, u.colorB.rgb, smoothstep(0.55, 1.15, r));
    o.color = col * sp * (0.16 + 0.84 * depth) * u.colorA.w / (1.0 + u.time.w * 1.5);
    return o;
}

fragment half4 coreFragment(PointOut in [[stage_in]], float2 pc [[point_coord]]) {
    float d = length(pc - 0.5) * 2.0;
    float a = saturate(1.0 - d); a *= a;
    return half4(half3(in.color * a), 1.0h);
}

struct QuadOut { float4 position [[position]]; float2 uv; };

vertex QuadOut quadVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    QuadOut o; o.position = float4(p * 2.0 - 1.0, 0.0, 1.0); o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

fragment half4 compositeFragment(QuadOut in [[stage_in]],
                                 texture2d<half> scene [[texture(0)]],
                                 texture2d<half> bloom [[texture(1)]],
                                 constant CoreUniforms &u [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 ndc = float2(in.uv.x * 2.0 - 1.0, 1.0 - in.uv.y * 2.0);
    float2 d = (ndc - u.place.xy) * float2(u.time.z, 1.0) / max(u.place.z, 0.001);
    // leichte Farbtrennung nach außen, wie bei einer Linse
    float2 ca = d * 0.0007 * (1.0 + u.time.w * 6.0);
    ca.y = -ca.y;
    float3 c;
    c.r = scene.sample(s, in.uv + ca).r;
    c.g = scene.sample(s, in.uv).g;
    c.b = scene.sample(s, in.uv - ca).b;
    c += float3(bloom.sample(s, in.uv).rgb) * 1.25;
    c += u.colorA.rgb * (haze(d) + slit(d, u.time.y)) * u.colorA.w;
    c = 1.0 - exp(-c * 1.15);
    // Dithering gegen Streifen im dunklen Verlauf
    float n = fract(sin(dot(in.uv * 917.0 + u.colorB.w, float2(12.9898, 78.233))) * 43758.5453);
    c += (n - 0.5) / 255.0;
    return half4(half3(c), 1.0h);
}
