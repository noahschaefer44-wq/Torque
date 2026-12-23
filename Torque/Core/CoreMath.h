// Lebendige Energie: Hunderte Fäden, die sich je Bereich umformen.
// Wird von Metal UND von der Browser-Vorschau (tools/core) gelesen, deshalb nur die Schnittmenge beider Sprachen.
#ifdef __METAL_VERSION__
#define FN static inline
#define vec2 float2
#define vec3 float3
#define vec4 float4
#else
#define FN
#endif
#define TAU 6.28318530718

struct Bead { vec3 p; vec3 c; float size; };

FN float h1(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
FN float h2(float n) { return fract(sin(n * 78.233 + 1.7) * 24634.6345); }
FN float h3(float n) { return fract(sin(n * 39.425 + 4.1) * 13758.1453); }
FN vec3 rotX(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(p.x, c * p.y - s * p.z, s * p.y + c * p.z); }
FN vec3 rotY(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z); }
FN vec3 rotZ(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z); }
FN vec3 onSphere(float a, float b) { float z = 1.0 - 2.0 * a; float r = sqrt(max(0.0, 1.0 - z * z)); return vec3(r * cos(TAU * b), z, r * sin(TAU * b)); }
// Weiches Rauschen in einer Dimension, je Faden verschieden
FN float wob(float x, float seed) { float i = floor(x); float f = x - i; f = f * f * (3.0 - 2.0 * f); return mix(h1(i + seed * 37.0), h1(i + 1.0 + seed * 37.0), f) * 2.0 - 1.0; }
// Billige, glatte Strömung: gibt den Fäden Leben, ohne sie zu zerreißen
FN vec3 flow(vec3 p, float t) {
    vec3 q = p * 2.1;
    vec3 a = vec3(sin(q.y + t * 0.9) + cos(q.z * 1.3 - t * 0.6), sin(q.z + t * 0.7) + cos(q.x * 1.2 + t * 0.5), sin(q.x - t * 0.8) + cos(q.y * 1.4 + t * 0.4));
    q = p * 4.7 + a * 0.6;
    return a * 0.5 + 0.28 * vec3(sin(q.y - t * 1.7), sin(q.z + t * 1.5), sin(q.x + t * 1.9));
}

// Torque: Feldlinien eines Dynamos. Aus der Achse heraus, in weitem Bogen zurück, vom Drehmoment verdrillt.
FN vec3 shapeEnergy(float k, float v, float t, float lv, float heat) {
    float a = h1(k); float b = h2(k); float c = h3(k);
    float th = 0.10 + v * 2.94159;
    float s = sin(th);
    float burst = pow(max(0.0, sin(t * (0.25 + b * 0.35 + heat * 0.5) + a * TAU)), 14.0) * step(0.74, c);
    float big = 0.34 + 0.70 * b + burst * 0.62 + lv * 0.42 * (0.3 + a) * (0.6 + 0.4 * sin(t * 9.0 + a * 17.0 + v * 7.0));
    big *= 1.0 - heat * 0.16;
    float r = big * s * s;
    float twist = (2.3 + heat * 3.4) * (0.4 + 0.6 * c) * (v - 0.5) + 0.35 * sin(t * 0.5 + a * 6.0);
    float ph = TAU * a + twist + t * (0.42 + 0.34 * (1.0 - b));
    vec3 p = vec3(r * s * cos(ph), r * cos(th) * 1.28, r * s * sin(ph));
    return p + flow(p, t * (1.0 + heat)) * (0.035 + 0.075 * b + lv * 0.10) * s;
}
// Entladung: ein Blitz schlägt vom Kern nach außen und verästelt sich.
FN vec4 shapeBolt(float k, float v, float t, float heat, float lv) {
    float grp = floor(k / 9.0);
    float rate = 0.55 + h2(grp) * 0.9 + heat * 1.6 + lv * 1.2;
    float x = t * rate + h1(grp) * 9.0;
    float n = floor(x); float f = x - n;
    float seed = grp * 3.1 + n * 7.7;
    vec3 d = onSphere(0.18 + 0.64 * h1(seed), h2(seed));
    vec3 e = onSphere(h3(seed), h1(seed + 2.0));
    float fork = step(5.0, k - grp * 9.0);           // vier der neun Fäden zweigen ab
    float cut = 0.35 + 0.3 * h3(seed + k);
    float w = fork * max(0.0, v - cut);
    float len = 1.05 + 0.30 * h2(seed + 5.0);
    vec3 side = normalize(cross(d, e) + vec3(0.001, 0.0, 0.0));
    vec3 up = cross(side, d);
    float j = v * 11.0;
    float zig = (wob(j, seed) * 0.6 + wob(j * 2.7, seed + 1.0) * 0.28) * 0.20 * v;
    float zag = (wob(j, seed + 3.0) * 0.6 + wob(j * 2.7, seed + 4.0) * 0.28) * 0.20 * v;
    vec3 p = d * (0.10 + v * len) + side * (zig + w * (h1(seed + k) - 0.5) * 1.5) + up * (zag + w * (h2(seed + k) - 0.5) * 1.5);
    float glow = step(v, f * 9.0) * exp(-f * 7.5) * (0.6 + 0.4 * sin(t * 90.0 + grp)) * (1.0 - fork * 0.45);
    return vec4(p, glow);
}
// Funken fliegen weg, werden langsamer und verglühen.
// Jeder Faden zieht vier Funken mit kurzem Schweif.
// inflow: sie kommen von außen und fallen in den Kern, das ist der Abgleich.
FN vec4 shapeSpark(float k, float v, float t, float heat, float lv, float inflow) {
    float four = floor(v * 4.0); float tail = fract(v * 4.0); float id = k * 4.0 + four;
    float x = t * (0.30 + 0.5 * h1(id) + heat * 0.4) + h2(id) * 5.0 - tail * 0.035;
    float n = floor(x); float f = x - n; float s = id * 0.731 + n * 3.3;
    vec3 d = onSphere(h1(s), h2(s));
    if (inflow > 0.5) {
        float g = 1.0 - f; g = g * g;
        return vec4(rotY(d * (0.12 + 1.9 * g), 2.2 * f), smoothstep(0.0, 0.25, f) * step(f, 0.97) * (1.0 - tail) * 2.2);
    }
    float far = 0.55 + (0.35 + 0.95 * h3(s) + lv * 0.5) * (1.0 - exp(-f * 3.0));
    vec3 p = d * far + flow(d * far, t * 0.6) * 0.10 * f + vec3(0.0, -0.12 * f * f, 0.0);
    return vec4(p, (1.0 - f) * (1.0 - f) * smoothstep(0.0, 0.05, f) * (1.0 - tail) * step(f, 0.96));
}
// Tag: alle Fäden liegen als Kabel im Kreis, 24 Stunden, Mitternacht oben.
FN vec3 shapeRing(float k, float v, float t, float bulge) {
    float a = h1(k); float b = h2(k);
    float ang = TAU * v;
    float turn = TAU * a + ang * (5.0 + floor(b * 4.0)) + t * 0.7;
    float thick = (0.010 + 0.016 * b) * (1.0 + bulge * 1.5);
    float r = 0.92 + cos(turn) * thick + 0.010 * sin(ang * 5.0 + t + a * 9.0) * (1.0 - bulge);
    return vec3(sin(ang) * r, cos(ang) * r, sin(turn) * thick);
}
// Linux: der Strich, bevor die Bildröhre aufgeht.
FN vec3 shapeLine(float k, float v, float t) {
    float a = h1(k) - 0.5;
    return vec3((v - 0.5) * 2.0, a * 0.010 + 0.004 * sin(v * 60.0 + t * 30.0 + a * 40.0), 0.0);
}
// Post: gefaltete Briefe hintereinander. Ein Faden zeichnet Umriss und Klappe in einem Zug.
FN vec3 shapeLetters(float k, float v, float t) {
    float n = floor(h1(k) * 5.0);
    float x = v * 6.0; vec2 q = vec2(0.0);
    if (x < 1.4) { q = vec2(mix(-1.0, 1.0, x / 1.4), -0.62); }
    else if (x < 2.3) { q = vec2(1.0, mix(-0.62, 0.62, (x - 1.4) / 0.9)); }
    else if (x < 3.4) { q = mix(vec2(1.0, 0.62), vec2(0.0, -0.10), (x - 2.3) / 1.1); }
    else if (x < 4.5) { q = mix(vec2(0.0, -0.10), vec2(-1.0, 0.62), (x - 3.4) / 1.1); }
    else if (x < 5.1) { q = vec2(mix(-1.0, 1.0, (x - 4.5) / 0.6), 0.62); }
    else { q = vec2(-1.0, mix(0.62, -0.62, (x - 5.1) / 0.9)); }
    float j = (h2(k) - 0.5) * 0.030;
    vec3 p = vec3(q * (0.74 + j), 0.0);
    p.x += j * 0.4; p.y += (h3(k) - 0.5) * 0.018;
    float lag = n - 2.0;
    p = rotZ(p, lag * 0.10 + 0.03 * sin(t * 0.7 + n));
    p += vec3(lag * 0.10, lag * 0.17 + 0.02 * sin(t * 0.9 + n * 1.3), -lag * 0.34);
    return rotX(rotY(p, -0.42 + 0.06 * sin(t * 0.4)), 0.24);
}
FN vec3 star(float i, float t) {
    vec3 p = onSphere((i + 0.5) / 30.0, h1(i * 1.7)) * (0.42 + 0.55 * h2(i));
    return p + 0.035 * vec3(sin(t * 0.5 + i), cos(t * 0.43 + i * 2.0), sin(t * 0.37 + i * 3.0));
}
// Gedächtnis: jeder Faden spannt sich zwischen zwei Knoten eines Netzes.
FN vec3 shapeNet(float k, float v, float t) {
    float e = floor(h1(k) * 54.0);
    float i = floor(h1(e + 0.3) * 30.0);
    float j = floor(h2(e + 0.7) * 30.0);
    vec3 a = star(i, t); vec3 b = star(j, t);
    float knot = step(0.80, h3(k));
    if (knot > 0.5) { float s = h2(k * 3.1 + v * 91.0); return a + onSphere(h1(k + v * 53.0), h3(k + v * 17.0)) * 0.055 * s; }
    vec3 m = (a + b) * 0.5; m *= 1.25;
    vec3 p = mix(mix(a, m, v), mix(m, b, v), v);
    float w = sin(v * 3.14159) * 0.012;
    return p + vec3(h2(k) - 0.5, h3(k) - 0.5, h1(k + 9.0) - 0.5) * w;
}
// Tagebuch: Tonspur aus Linien, in der Mitte am lautesten.
FN vec3 shapeWave(float k, float v, float t, float lv) {
    float row = h1(k) - 0.5; float x = (v - 0.5) * 2.5;
    float env = exp(-x * x * 1.9);
    float amp = (0.10 + lv * 0.75) * env;
    float y = sin(x * 9.0 - t * 3.2 + row * 2.6) * 0.55 + sin(x * 21.0 + t * 5.1 + row * 5.0) * 0.30 + sin(x * 43.0 - t * 8.3) * 0.15 * (0.3 + lv);
    return vec3(x, y * amp * (0.35 + 1.3 * abs(row)) * sign(row + 0.0001) + row * 0.05, row * 0.9 * env + 0.04 * sin(x * 6.0 + t));
}
// Fokus: aufgezogene Feder. left ist die Restzeit, sie entspannt sich mit.
FN vec3 shapeSpring(float k, float v, float t, float left) {
    float a = h1(k); float b = h2(k);
    float turns = 3.0 + 6.0 * left;
    float ang = v * turns * TAU + t * 0.25;
    float r = 0.16 + 0.80 * v;
    float w = 0.012 + 0.018 * b;
    float q = TAU * a + v * 40.0;
    return vec3(cos(ang) * (r + cos(q) * w), sin(ang) * (r + cos(q) * w), sin(q) * w + (v - 0.5) * (0.25 + 0.55 * (1.0 - left)));
}
// Impulse laufen die Fäden entlang
FN float pulse(float k, float v, float t, float heat) {
    float x = fract(v * 0.8 - t * (0.16 + 0.22 * h2(k) + heat * 0.35) + h3(k));
    return pow(x, 18.0) * 3.0 + pow(x, 4.0) * 0.35;
}

// Ein Punkt auf einem Faden, fertig mit Farbe.
// w0 = Torque, Tag, Linux, Post   w1 = Gedächtnis, Tagebuch, Fokus, Notfall
// live = Zeit, Pegel, Aufbau 0..1, Denken   more = jetzt 0..1, Rest Fokus, Funken 0..2, Helligkeit   ev = Termin an dieser Stelle
FN Bead bead(float id, float k, float v, vec4 w0, vec4 w1, vec4 live, vec4 more, vec3 rot, float ev, vec3 deep, vec3 warm, vec3 cold) {
    float t = live.x; float lv = live.y; float heat = live.w;
    float a = h1(k); float d = h3(k) * 0.75;
    vec4 e = vec4(1.0 + d * 2.2);
    vec4 g0 = pow(max(w0, vec4(0.0)), e);
    vec4 g1 = pow(max(vec4(w1.xyz, 0.0), vec4(0.0)), e);
    float sum = dot(g0, vec4(1.0)) + dot(g1, vec4(1.0)) + 0.0001;
    g0 /= sum; g1 /= sum;
    Bead o;
    float kind = h2(k + 0.37);                      // 5 % Blitze, 5 % Funken, Rest Fäden
    float extra = max(more.z, rot.z);
    float isBolt = step(kind, 0.05 * min(extra, 1.5)); float isSpark = step(0.95 - rot.z * 0.13, kind) * step(0.01, extra);
    float un = 1.0 - smoothstep(0.60, 0.99, max(max(max(g0.x, g0.y), max(g0.z, g0.w)), max(g1.x, max(g1.y, g1.z))));
    vec3 p = vec3(0.0);
    float P = pulse(k, v, t, heat);
    float lit = 0.0;
    if ((isBolt > 0.5 || isSpark > 0.5) && g0.x > 0.5) {
        vec4 q = isBolt > 0.5 ? shapeBolt(floor(kind * 1400.0), v, t, heat, lv) : shapeSpark(k, v, t, heat, lv, rot.z);
        p = q.xyz; lit = q.w * extra;
        p = rotZ(rotX(rotY(p, rot.x * 0.4), rot.y * 0.4), 0.30);
        o.p = p;
        o.c = (isBolt > 0.5 ? mix(cold, vec3(1.0), 0.45) * 5.5 : mix(mix(warm, vec3(1.0, 0.95, 0.85), 0.35), cold, rot.z * 0.6) * 1.7) * lit * g0.x * more.w * smoothstep(0.6, 1.0, live.z);
        o.size = isBolt > 0.5 ? 1.15 : 1.0;
        return o;
    }
    if (g0.x > 0.001) { p += shapeEnergy(k, v, t, lv, heat) * g0.x; }
    if (g0.y > 0.001) { p += shapeRing(k, v, t, ev) * g0.y; }
    if (g0.z > 0.001) { p += shapeLine(k, v, t) * g0.z * vec3(1.05, 1.0, 1.0); }
    if (g0.w > 0.001) { p += shapeLetters(k, v, t) * g0.w; }
    if (g1.x > 0.001) { p += rotY(shapeNet(k, v, t), t * 0.12) * g1.x; }
    if (g1.y > 0.001) { p += shapeWave(k, v, t, lv) * g1.y; }
    if (g1.z > 0.001) { p += rotX(shapeSpring(k, v, t, more.y), 0.5) * g1.z; }
    p += flow(p * 1.4, t * 1.6) * 0.22 * un;
    p = rotZ(p, un * (a - 0.5) * 0.9);
    float turn = g0.x + g1.x;
    p = rotY(p, rot.x * turn);
    p = rotX(p, (rot.y + 0.32) * turn);
    p = rotZ(p, 0.30 * g0.x);
    float axis = exp(-length(vec2(p.x, p.z)) * 3.2);
    float r = length(p);
    vec3 en = mix(deep, warm, smoothstep(0.15, 0.6, r));
    en = mix(en, cold, smoothstep(0.50, 0.92, r) * 0.95);
    en = mix(en, vec3(1.0, 0.93, 0.82), clamp(P * 0.30, 0.0, 0.85));
    vec3 ri = mix(cold * 0.30, deep * 1.5, min(ev, 1.0));
    ri = mix(ri, vec3(1.0, 0.93, 0.85), clamp(P * 0.25 * (0.2 + ev), 0.0, 0.8));
    ri *= mix(0.42, 1.0, step(more.x, v) + ev * 0.3);
    vec3 pa = mix(warm, cold, smoothstep(-0.7, 0.9, p.z)); pa = mix(pa, vec3(1.0, 0.95, 0.88), clamp(P * 0.3, 0.0, 0.8));
    float node = g1.x * step(0.80, h3(k));
    vec3 c = en * g0.x * (0.40 + P * 1.5 + axis * 0.10) * (1.0 + lv * 0.9 + heat * 0.25)
           + ri * g0.y * (0.62 + ev * 1.5 + P * 0.6)
           + mix(warm, vec3(1.0), 0.3) * g0.z * 2.2
           + pa * g0.w * (0.55 + P * 0.9)
           + (pa * (0.30 + P * 1.0) + node * mix(cold, vec3(1.0), 0.4) * 0.7) * g1.x
           + mix(warm, cold, smoothstep(0.1, 0.5, abs(p.y))) * g1.y * (0.55 + P * 0.7 + lv)
           + mix(deep, warm, v) * g1.z * (0.60 + P * 1.3);
    c = mix(c, vec3(dot(c, vec3(0.45))) * vec3(1.9, 0.22, 0.12), clamp(w1.w, 0.0, 1.0));
    float depth = smoothstep(-1.2, 0.9, p.z) * 0.8 + 0.2;
    float born = smoothstep(0.0, 0.12, live.z * 1.25 - v * 0.55 - a * 0.7);
    float soft = abs(p.z - 0.25) * 1.5;
    o.p = p;
    o.c = c * depth * born * more.w / (1.0 + soft * soft * 7.0);
    o.size = (0.85 + soft * 1.5) * step(0.01, born);
    return o;
}
// Glut im Inneren. d = Punkt relativ zum Kern, in Kernradien.
FN float n2(vec2 p) { vec2 i = floor(p); vec2 f = p - i; f = f * f * (3.0 - 2.0 * f); float k = dot(i, vec2(1.0, 57.0)); return mix(mix(h1(k), h1(k + 1.0), f.x), mix(h1(k + 57.0), h1(k + 58.0), f.x), f.y); }
FN float fbm(vec2 p) { float s = 0.0; float m = 0.5; for (int i = 0; i < 4; i++) { s += m * n2(p); p = vec2(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y); m *= 0.5; } return s; }
FN float ember(vec2 d, float t) { float r = length(d); float w = fbm(d * 2.6 + vec2(fbm(d * 3.1 + t * 0.5), fbm(d * 2.7 - t * 0.4)) * 1.7); return exp(-r * r * 7.0) * w * 1.7 + exp(-r * 2.6) * w * 0.24; }
// Belichtung, die den Farbton hält: Helles Bernstein bleibt Bernstein und wird erst ganz oben weiß.
FN vec3 expose(vec3 c) { float m = max(c.x, max(c.y, c.z)) + 0.0001; return mix(1.0 - exp(-c), c * ((1.0 - exp(-m)) / m), 0.62 * exp(-m * 0.22)); }
