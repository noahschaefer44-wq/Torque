#include <metal_stdlib>
using namespace metal;
#include "CoreMath.h"

// Aufbau muss zu CoreUniforms in CoreDriver.swift passen: nur float4, damit nichts verrutscht.
struct CoreUniforms {
    float4 w0;       // Torque, Tag, Linux, Post
    float4 w1;       // Gedächtnis, Tagebuch, Fokus, Notfall
    float4 live;     // Zeit, Pegel, Aufbau, Denken
    float4 more;     // Uhrzeit 0..1, Rest Fokus, Funken, Helligkeit
    float4 place;    // xy Mitte (NDC), z Radius (Anteil der halben Höhe), w Punktgröße in Pixeln
    float4 view;     // Höhe/Breite, Drehung y, Drehung x, Glut
    float4 flow;     // x Abgleich 0..1
    float4 deep, warm, cold;   // rgb; deep.w = Fäden, warm.w = Termine, cold.w = Korn
};
constant float kBeads = 240.0;

struct PointOut { float4 position [[position]]; float size [[point_size]]; float3 color; };

vertex PointOut coreVertex(uint vid [[vertex_id]], constant CoreUniforms &u [[buffer(0)]], constant float4 *events [[buffer(1)]]) {
    float id = float(vid), k = floor(id / kBeads);
    float v = (id - k * kBeads + h3(id * 0.013)) / kBeads;
    float ev = 0.0;
    if (u.w0.y > 0.01) {
        for (int i = 0; i < int(u.warm.w); i++) {
            float4 e = events[i];
            ev = max(ev, smoothstep(e.x - 0.004, e.x + 0.004, v) * (1.0 - smoothstep(e.y - 0.004, e.y + 0.004, v)) * (0.75 + e.z * 0.6));
        }
    }
    Bead b = bead(id, k, v, u.w0, u.w1, u.live, u.more, float3(u.view.yz, u.flow.x), ev, u.deep.rgb, u.warm.rgb, u.cold.rgb);
    float z = 3.1 / (3.1 - b.p.z);
    PointOut o;
    o.position = float4(u.place.x + b.p.x * z * u.place.z * u.view.x, u.place.y + b.p.y * z * u.place.z, 0.0, 1.0);
    o.size = b.size > 0.0 ? clamp(b.size * u.place.w, 1.0, 40.0) : 0.0;
    o.color = b.c;
    return o;
}
fragment half4 coreFragment(PointOut in [[stage_in]], float2 pc [[point_coord]]) {
    float d = length(pc - 0.5) * 2.0, a = saturate(1.0 - d * d);
    return half4(half3(in.color * a * a), 1.0h);
}

struct QuadOut { float4 position [[position]]; float2 uv; };
vertex QuadOut quadVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    QuadOut o; o.position = float4(p * 2.0 - 1.0, 0.0, 1.0); o.uv = float2(p.x, 1.0 - p.y);
    return o;
}
fragment half4 compositeFragment(QuadOut in [[stage_in]], texture2d<half> scene [[texture(0)]], texture2d<half> bloom [[texture(1)]],
                                 texture2d<half> wide [[texture(2)]], constant CoreUniforms &u [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 ndc = float2(in.uv.x * 2.0 - 1.0, 1.0 - in.uv.y * 2.0);
    float2 d = (ndc - u.place.xy) / float2(u.view.x, 1.0) / max(u.place.z, 0.001);
    float3 c = float3(scene.sample(s, in.uv).rgb) + float3(bloom.sample(s, in.uv).rgb) * 0.95 + float3(wide.sample(s, in.uv).rgb) * 0.7;
    if (u.w0.x > 0.01 && dot(d, d) < 9.0) {
        float3 hot = mix(u.deep.rgb * float3(1.0, 0.86, 0.75), float3(1.0, 0.1, 0.05), u.w1.w);
        c += hot * ember(d, u.live.x) * u.w0.x * u.view.w * (0.62 + u.live.w * 0.5 + u.live.y * 0.9) * smoothstep(0.2, 0.9, u.live.z);
    }
    c = expose(c * 1.15);
    // Korn gegen Streifen im dunklen Verlauf
    c += (fract(sin(dot(in.uv * 917.0 + u.cold.w, float2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
    return half4(half3(c), 1.0h);
}
