/// Work on the flat layout of a coat. Added to the drawing shaders when somebody starts to paint.
let paintShaderSource = """

// ------------------------------------------------------------- where each texel lies on the cat
struct FlatV { float4 pos [[position]]; float3 at; float3 n; };
struct FlatOut { float4 at [[color(0)]]; float4 n [[color(1)]]; };
constant float REACH = 1.2;         // rest positions are stored divided by this

vertex FlatV flatVertex(uint id [[vertex_id]], const device Vert* v [[buffer(0)]]) {
    float2 uv = float2(v[id].uv);
    FlatV o; o.pos = float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1); o.at = float3(v[id].pos); o.n = float3(v[id].nrm);
    return o;
}
fragment FlatOut flatFragment(FlatV in [[stage_in]]) {
    FlatOut o; o.at = float4(in.at / REACH, 1); o.n = float4(normalize(in.n), 1);
    return o;
}

// texels between the pieces take the place of the nearest one that is on the cat: no seams, also in the small mip levels
kernel void seedStart(texture2d<float> at [[texture(0)]], texture2d<ushort, access::write> out [[texture(1)]], uint2 id [[thread_position_in_grid]]) {
    out.write(at.read(id).w > 0.5 ? ushort4(ushort2(id), 0, 0) : ushort4(65535), id);
}
kernel void seedJump(texture2d<ushort> in [[texture(0)]], texture2d<ushort, access::write> out [[texture(1)]], constant int& jump [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    int n = in.get_width(); ushort2 best = 65535; float near = INFINITY;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int2 q = int2(id) + int2(x, y) * jump;
        if (any(q < 0) || any(q >= n)) continue;
        ushort2 s = in.read(uint2(q)).xy;
        if (s.x == 65535) continue;
        float d = length_squared(float2(s) - float2(id));
        if (d < near) { near = d; best = s; }
    }
    out.write(ushort4(best, 0, 0), id);
}
kernel void seedTake(texture2d<ushort> seed [[texture(0)]], texture2d<float> at [[texture(1)]], texture2d<float> n [[texture(2)]],
                     texture2d<float, access::write> outAt [[texture(3)]], texture2d<float, access::write> outN [[texture(4)]], uint2 id [[thread_position_in_grid]]) {
    uint2 s = uint2(seed.read(id).xy);
    outAt.write(at.read(s), id); outN.write(n.read(s), id);
}

// ------------------------------------------------------------- brush
struct Dab { float4 a, b, na, nb; };             // ends of a piece of the stroke, and the skin's direction there
struct Stroke { float4 color, middle, extent; float radius, soft; int count, mirror, erase, pad0, pad1, pad2; };

static float dabs(float3 p, float3 n, constant Stroke& s, constant Dab* dab) {
    float best = 0;
    for (int i = 0; i < s.count; i++) {
        float3 a = dab[i].a.xyz, ab = dab[i].b.xyz - a;
        float t = saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9)), d = length(p - a - ab * t) - s.radius;
        float edge = max(0.0016, s.soft * s.radius * 0.7);
        float k = 1 - smoothstep(-edge, s.soft > 0 ? 0.0 : edge, d);
        // skin that looks the other way belongs to another side: the back of an ear, the other leg
        best = max(best, k * smoothstep(-0.10, 0.12, dot(n, normalize(mix(dab[i].na.xyz, dab[i].nb.xyz, t)))));
    }
    return best;
}

kernel void paintStroke(texture2d<float> at [[texture(0)]], texture2d<float> facing [[texture(1)]], texture2d<float> before [[texture(2)]],
                        texture2d<float> base [[texture(3)]], texture2d<float, access::write> out [[texture(4)]],
                        device uchar* mask [[buffer(0)]], constant Stroke& s [[buffer(1)]], constant Dab* dab [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
    float3 p = at.read(id).xyz * REACH;
    if (any(abs(p - s.middle.xyz) > s.extent.xyz) && !(s.mirror && all(abs(p * float3(-1, 1, 1) - s.middle.xyz) <= s.extent.xyz))) return;
    float3 n = facing.read(id).xyz;
    float k = dabs(p, n, s, dab);
    if (s.mirror) k = max(k, dabs(p * float3(-1, 1, 1), n * float3(-1, 1, 1), s, dab));
    uint i = id.y * at.get_width() + id.x;
    uchar now = uchar(k * 255 + 0.5);
    if (now <= mask[i]) return;
    mask[i] = now;
    float3 to = s.erase ? base.read(id).rgb : s.color.rgb;
    out.write(float4(mix(before.read(id).rgb, to, now / 255.0), 1), id);
}

// ------------------------------------------------------------- coats to start from
static float hash3(int3 i) {
    uint h = uint(i.x) * 374761393u + uint(i.y) * 668265263u + uint(i.z) * 2147483647u;
    h = (h ^ (h >> 13)) * 1274126177u; h ^= h >> 16;
    return float(h & 65535u) / 65535.0;
}
static float noise3(float3 p) {
    float3 f = floor(p), t = p - f; int3 i = int3(f); t = t * t * (3 - 2 * t);
    float v[4];
    for (int k = 0; k < 4; k++) { int3 o = i + int3(0, k & 1, k >> 1); v[k] = mix(hash3(o), hash3(o + int3(1, 0, 0)), t.x); }
    return mix(mix(v[0], v[1], t.y), mix(v[2], v[3], t.y), t.z);
}
static float cloud(float3 p) { return noise3(p) * 0.86 + noise3(p * 2.6 + 7.3) * 0.14; }

static float3 startCoat(int kind, float3 p) {
    const float w = 0.0009;
    const float3 white = float3(0.965, 0.953, 0.933), black = float3(0.020);
    float ax = abs(p.x), tail = dot(p - float3(0, 0.375, -0.31), float3(0, 0.8660, -0.5));
    bool onTail = tail > 0.03 && p.z < -0.30 && length(p - float3(0, 0.375, -0.31) - float3(0, 0.8660, -0.5) * tail) < 0.09;
    if (kind == 0) return white;
    if (kind == 1) return black;
    if (kind == 2) return mix(float3(0.922, 0.510, 0.188), float3(0.741, 0.345, 0.071), cover(tabby(p, 1, 1, 0), w));
    if (kind == 3) {
        float3 c = mix(float3(0.640, 0.625, 0.600), float3(0.235, 0.225, 0.220), cover(tabby(p, 1, 1, 0), w));
        // pale muzzle, chest and belly
        float pale = min(length((p - float3(0, 0.540, 0.47)) * float3(1, 1.35, 1)) - 0.078, 1.0);
        return mix(c, float3(0.880, 0.865, 0.835), cover(pale, w));
    }
    if (kind == 4) {
        float face = length((p - float3(0, 0.575, 0.47)) * float3(1, 1, 0.8)) - 0.150;
        float ear = p.z > -0.05 ? 0.800 - p.y + 0.25 * max(0.10 - ax, 0.0) : 1;
        float paw = p.z > -0.33 || p.y < 0.2 ? p.y - 0.105 : 1;
        float d = min(min(face, ear), min(paw, onTail ? 0.035 - tail : 1.0));
        return mix(float3(0.945, 0.890, 0.800), float3(0.235, 0.160, 0.125), 1 - smoothstep(-0.030, 0.030, d));
    }
    if (kind == 5) {
        float bib = length((p - float3(0, 0.335, 0.300)) * float3(1.15, 0.80, 0.85)) - 0.120;
        float muzzle = length((p - float3(0, 0.520, 0.470)) * float3(0.95, 1.25, 1)) - 0.080;
        float blaze = p.z > 0.25 && p.y > 0.5 ? ax - 0.030 * (1 - smoothstep(0.52, 0.745, p.y)) : 1;
        float paw = p.z > -0.33 || p.y < 0.2 ? p.y - (p.z > 0 ? 0.088 : 0.070) : 1;
        float tip = onTail ? 0.500 - tail : 1;
        return mix(black, white, cover(min(min(bib, min(muzzle, blaze)), min(paw, tip)), w));
    }
    if (kind == 6) {
        float high = smoothstep(0.16, 0.46, p.y), a = cloud(p * 4.6 + float3(3.1, 0.4, 9.2)), b = cloud(p * 4.4 + float3(11.7, 5.1, 2.6));
        float red = (0.60 - 0.13 * high - a) * 0.3, dark = (0.63 - 0.13 * high - b) * 0.3;
        if (p.z > 0.38 && p.y < 0.60) { red = 1; dark = 1; }
        float3 c = mix(white, float3(0.922, 0.510, 0.188), cover(red, w));
        return mix(c, float3(0.075, 0.068, 0.065), cover(dark, w));
    }
    return float3(0.498, 0.545, 0.600);
}

kernel void paintStart(texture2d<float> at [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], constant int& kind [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    out.write(float4(startCoat(kind, at.read(id).xyz * REACH), 1), id);
}
kernel void paintFill(texture2d<float, access::write> out [[texture(0)]], constant float4& color [[buffer(0)]], uint2 id [[thread_position_in_grid]]) { out.write(color, id); }
"""
