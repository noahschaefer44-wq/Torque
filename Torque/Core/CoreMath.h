// Gemeinsame Mathematik des Partikelkerns. Wird von Metal UND von der
// Browser-Vorschau (tools/preview.py, GLSL) gelesen. Deshalb nur Schnittmenge beider Sprachen.
#ifdef __METAL_VERSION__
#define FN static inline
#define vec2 float2
#define vec3 float3
#define vec4 float4
#define ATAN(y, x) atan2(y, x)
#define FMOD(x, y) ((x) - (y) * floor((x) / (y)))
#else
#define FN
#define ATAN(y, x) atan(y, x)
#define FMOD(x, y) mod(x, y)
#endif

#define TAU 6.28318530718

FN float h1(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
FN float h2(float n) { return fract(sin(n * 78.233 + 1.7) * 24634.6345); }
FN float h3(float n) { return fract(sin(n * 39.425 + 4.1) * 13758.1453); }

FN vec3 rotX(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(p.x, c * p.y - s * p.z, s * p.y + c * p.z); }
FN vec3 rotY(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(c * p.x + s * p.z, p.y, -s * p.x + c * p.z); }
FN vec3 rotZ(vec3 p, float a) { float c = cos(a); float s = sin(a); return vec3(c * p.x - s * p.y, s * p.x + c * p.y, p.z); }

FN vec3 sphereAt(float a, float b) {
    float z = 1.0 - 2.0 * a; float r = sqrt(max(0.0, 1.0 - z * z));
    return vec3(r * cos(TAU * b), z, r * sin(TAU * b));
}

// Ruhe: Kreiselinstrument. Drei kardanisch gelagerte Ringe um eine ruhige Kugel mit Breitengraden.
FN vec3 shapeIdle(float a, float b, float c, float t) {
    if (c < 0.42) {
        float lat = (floor(a * 15.0) + 0.5) / 15.0;
        vec3 p = sphereAt(lat, b) * (0.50 + 0.012 * sin(t * 1.3 + lat * 9.0));
        return rotY(p, t * 0.35);
    }
    float k = floor((c - 0.42) / 0.58 * 3.0);
    float ang = TAU * b;
    // Messring: dünne Doppellinie plus kurze Teilstriche, jeder sechste ist länger
    float teeth = 120.0 - k * 24.0;
    float rad = 0.72 + k * 0.135;
    float pick = fract(c * 977.0);
    if (pick < 0.50) {
        rad += pick < 0.36 ? 0.0 : 0.052;
    } else {
        float n = floor(b * teeth);
        ang = TAU * n / teeth;
        rad += a * (FMOD(n, 6.0) < 0.5 ? 0.052 : 0.020);
    }
    vec3 p = vec3(rad * cos(ang), 0.0, rad * sin(ang));
    float dir = k == 1.0 ? -1.0 : 1.0;
    p = rotY(p, dir * t * (0.5 - k * 0.12));
    if (k == 0.0) { p = rotX(p, 1.15 + 0.35 * sin(t * 0.41)); }
    if (k == 1.0) { p = rotZ(p, 0.95 + 0.30 * sin(t * 0.33 + 1.0)); }
    if (k == 2.0) { p = rotX(p, 0.28 + 0.12 * sin(t * 0.27 + 2.0)); p = rotZ(p, 0.16); }
    return p;
}

// Zuhören: die Kugel klappt zur Schale auf, Schall läuft als Welle nach außen.
FN vec3 shapeListen(float a, float b, float c, float t, float lv) {
    float ringN = floor(sqrt(a) * 26.0) / 26.0;
    float r = 0.10 + ringN * 1.02;
    float ang = TAU * b + ringN * 0.6 + t * 0.10;
    float wave = sin(ringN * 17.0 - t * 7.0) * (0.03 + lv * 0.26) * (1.0 - ringN * 0.45);
    float spike = pow(abs(sin(ang * 6.0 + t * 0.7)), 10.0) * lv * 0.22 * ringN;
    vec3 p = vec3(r * cos(ang), wave + spike + ringN * ringN * 0.16 + (c - 0.5) * 0.012, r * sin(ang));
    return rotX(p, 0.62);
}

// Denken: gegenläufige Stränge auf einem Torusknoten, wie ein laufendes Getriebe.
FN vec3 shapeThink(float a, float b, float c, float t) {
    float s = floor(c * 5.0);
    float dir = FMOD(s, 2.0) < 0.5 ? 1.0 : -1.0;
    float u = TAU * b + dir * t * 0.9;
    float q = 3.0; float pk = 2.0;
    float off = s / 5.0 * TAU;
    float rr = 0.66 + 0.27 * cos(q * u + off);
    vec3 p = vec3(rr * cos(pk * u), 0.36 * sin(q * u + off), rr * sin(pk * u));
    float th = TAU * a;
    p += vec3(cos(th), sin(th), cos(th + 1.6)) * (0.010 + 0.022 * h1(a * 33.0 + s));
    p = rotX(p, 0.85 + 0.2 * sin(t * 0.5));
    return rotY(p, t * 0.4);
}

// Sprechen: Kugel, deren Oberfläche mit der Stimme schwingt.
FN vec3 shapeSpeak(float a, float b, float c, float t, float lv) {
    float lon = floor(b * 72.0) / 72.0;
    vec3 p = sphereAt(a, lon);
    float n = sin(p.y * 9.0 + t * 5.0) * sin(ATAN(p.z, p.x) * 5.0 + t * 2.1)
            + 0.6 * sin(p.x * 7.0 - t * 3.7) * sin(p.y * 13.0 - t * 4.0);
    float r = 0.70 + n * (0.025 + lv * 0.20);
    if (c > 0.86) { r = 0.98 + lv * 0.18 + 0.02 * sin(TAU * a * 8.0 + t * 3.0); p = vec3(cos(TAU * b), 0.0, sin(TAU * b)); p = rotX(p, 0.35 + 0.1 * sin(t)); }
    return rotY(p * r, t * 0.45);
}

// Achtung: Schale zieht sich zu einem kantigen Körper zusammen und pulst.
FN vec3 shapeAlert(float a, float b, float c, float t) {
    vec3 p = sphereAt(a, b);
    float m = abs(p.x) + abs(p.y) + abs(p.z);
    p = p / m * (0.92 + 0.05 * sin(t * 6.0));
    float layer = floor(c * 3.0);
    p *= 1.0 - layer * 0.24;
    return rotY(rotX(p, 0.3), t * (0.5 + layer * 0.35) * (layer == 1.0 ? -1.0 : 1.0));
}

// Gewicht eines Zustands je Partikel: manche kommen früher an als andere.
FN float wgt(float w, float h) { return pow(max(w, 0.0), 1.0 + h * 2.4); }

// Position eines Partikels. w = Gewichte der ersten vier Zustände, w4 = Achtung.
FN vec3 particle(float id, float count, float t, float lv, vec4 w, float w4, float burst) {
    float a = h1(id + 0.5); float b = h2(id + 0.5); float c = h3(id + 0.5);
    float g0 = wgt(w.x, c); float g1 = wgt(w.y, a); float g2 = wgt(w.z, b); float g3 = wgt(w.w, a); float g4 = wgt(w4, c);
    float sum = g0 + g1 + g2 + g3 + g4 + 0.0001;
    vec3 p = vec3(0.0);
    if (g0 > 0.0005) { p += shapeIdle(a, b, c, t) * g0; }
    if (g1 > 0.0005) { p += shapeListen(a, b, c, t, lv) * g1; }
    if (g2 > 0.0005) { p += shapeThink(a, b, c, t) * g2; }
    if (g3 > 0.0005) { p += shapeSpeak(a, b, c, t, lv) * g3; }
    if (g4 > 0.0005) { p += shapeAlert(a, b, c, t) * g4; }
    p = p / sum;
    // Mitten im Wechsel verwirbeln die Partikel, am Ziel stehen sie still
    float top = max(max(max(g0, g1), max(g2, g3)), g4) / sum;
    float mixing = 1.0 - smoothstep(0.55, 0.98, top);
    float sw = mixing * (0.7 + 1.1 * h1(id * 0.37));
    p = rotY(p, sw * 1.6);
    p += vec3(sin(p.y * 7.0 + t * 2.0 + a * 6.0), cos(p.x * 6.0 + b * 6.0), sin(p.z * 6.0 + c * 6.0)) * 0.10 * mixing;
    // Impuls beim Antippen und beim Start
    p *= 1.0 + burst * (0.25 + 1.9 * a * a);
    return p;
}

// Rasch abfallende Helligkeit, einzelne Funken sind heller.
FN float sparkle(float id, float t) {
    float s = h1(id * 1.31);
    return 0.45 + 0.55 * s + step(0.985, s) * (1.6 + 1.2 * sin(t * 2.0 + id));
}

// Hintergrund: Dunst um den Kern und ein dünner Lichtschnitt. d = Punkt relativ zum Kern, in Kernradien.
FN float haze(vec2 d) { float r = length(d); return exp(-r * 1.55) * 0.20 + exp(-r * r * 9.0) * 0.28; }
FN float slit(vec2 d, float lv) { return exp(-abs(d.y) * 60.0) * exp(-abs(d.x) * (1.7 - lv * 0.8)) * (0.10 + lv * 0.5); }
