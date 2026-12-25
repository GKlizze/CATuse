/// Compiled at launch, so the package builds without the separate Metal toolchain.
let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Vert { packed_float3 pos; packed_float3 nrm; packed_float2 uv; ushort4 joint; float4 weight; };
struct Uni {
    float2 center, half_;       // visible region, cat units
    float sinP, cosP;
    float shadow;               // 1: flatten onto the floor
    float texel;                // cat units per texel of the cat texture
    float2 used;                // part of the texture in use
    float2 target;              // target size in pixels
    float2 root;                // root position in the target, pixels, y down
    float scale;                // pixels per unit
    float eyeOpen, mouth, time;
    int eyes, coat;
    float outline, opacity;
    float4 ball;                // centre and radius of the rolled up cat
    float round_;               // 0..1, how much the body is pulled onto that ball
    float brow;                 // 0: no strokes on the forehead
    float4 seatA, seatB, bend;  // row of feet that forms the base of a sitting cat; seatA.w: how much
    float4 eyeL, eyeR;          // colours of the eyes on a painted coat
    float4 brushAt, brushN;     // place and radius of the brush, direction of the skin there; brushN.w: mirrored too
};
struct V2F { float4 pos [[position]]; float3 rest; float3 rn; float depth; float upright; float2 uv; };

vertex V2F catVertex(uint id [[vertex_id]], const device Vert* v [[buffer(0)]],
                     constant float4* skin [[buffer(1)]], constant Uni& u [[buffer(2)]]) {
    float3 r = float3(v[id].pos);
    float4 a = 0, b = 0, first = skin[v[id].joint[0] * 2];
    for (int i = 0; i < 4; i++) {
        float4 q = skin[v[id].joint[i] * 2], e = skin[v[id].joint[i] * 2 + 1];
        float w = v[id].weight[i] * (dot(q, first) < 0 ? -1.0 : 1.0);
        a += q * w; b += e * w;
    }
    float len = length(a); a /= len; b /= len;
    float3 p = r + 2 * cross(a.xyz, cross(a.xyz, r) + a.w * r)
             + 2 * (a.w * b.xyz - b.w * a.xyz + cross(a.xyz, b.xyz));
    if (u.round_ > 0.001) {
        float3 d = p - u.ball.xyz;
        float l = max(length(d), 1e-4);
        // the ears stay outside the ball
        float ear = smoothstep(0.72, 0.86, r.y) * step(-0.1, r.z);
        p = u.ball.xyz + d / l * mix(l, u.ball.w, u.round_ * (1 - ear));
    }
    if (u.seatA.w > 0.001) {
        // seen from above, paws and gaps between them get one common outline; it fades out up the legs
        const float r = 0.084;
        float2 a0 = u.seatA.xz, row = u.seatB.xz - a0;
        float t = saturate(dot(p.xz - a0, row) / dot(row, row));
        float2 c = a0 + row * t + u.bend.xz * 4 * t * (1 - t), d = p.xz - c;
        float l = max(length(d), 1e-4), edge = r * (0.66 + 0.34 * smoothstep(0.0, 0.10, p.y));
        float k = u.seatA.w * (1 - smoothstep(1.3 * r, 2.0 * r, l)) * (1 - smoothstep(0.05, 0.20, p.y));
        p.xz = c + d / l * mix(l, edge, k);
        if (p.y < 0.095) p.y = mix(p.y, max(p.y - 0.04, min(p.y, 0.0)) * (0.095 / 0.055), k);     // one flat sole
    }
    if (u.shadow > 0.5) p = float3(p.x + max(p.y, 0.0) * 0.20, 0, p.z - max(p.y, 0.0) * 0.10);
    float2 s = float2(p.x, p.y * u.cosP - p.z * u.sinP);
    V2F o;
    o.depth = p.y * u.sinP + p.z * u.cosP;
    float2 n = (s - u.center) / u.half_;
    // the used part of the texture is its top left corner
    n = float2((n.x * 0.5 + 0.5) * u.used.x * 2 - 1, 1 - (0.5 - n.y * 0.5) * u.used.y * 2);
    o.pos = float4(n, 0.5 - o.depth * 0.2, 1);
    o.rest = r;
    o.rn = float3(v[id].nrm);
    o.uv = float2(v[id].uv);
    o.upright = 1 - 2 * (a.x * a.x + a.z * a.z);       // -1 where the limb points up
    return o;
}

/// Coverage of a shape at distance d, for a pixel that is w wide on the fur.
static float cover(float d, float w) { return saturate(0.5 - d / w); }

/// Brush stroke along s = -1..1, pointed at both ends, r thick in the middle; v is the distance across.
static float brush(float v, float s, float r) { return abs(v) - r * (1 - s * s); }

/// Distance to the nearest dark mark of the tabby coat, in the rest pose.
static float tabby(float3 p, float upright, float brow, float seat) {
    float ax = abs(p.x), d = 1;
    // three strokes on the forehead, three on the back of the head
    bool front = p.z > 0.24;
    if (p.y > 0.6 && p.z > -0.05) {
        float y = p.y - (front ? 0.748 : 0.725);
        for (int i = -1; i <= 1; i++) d = min(d, brush(p.x - i * (0.060 + 0.10 * y), y / (front ? 0.050 : 0.045), front ? 0.0180 : 0.0125) + (front ? 0.03 * (1 - brow) : 0));
    }
    // two short ones on each cheek, closing in towards the back
    if (ax > 0.10 && p.y > 0.45) {
        float s = (p.z - 0.290) / 0.050;
        d = min(d, brush(p.y - 0.612 - 0.008 * s + 0.006 * s * s, s, 0.0125));
        d = min(d, brush(p.y - 0.562 + 0.006 * s + 0.004 * s * s, s, 0.0125));
    }
    // back and flanks, evenly from the shoulders to the tail: widest halfway down, pointed below
    if (p.y > 0.2 && p.y < 0.56 && p.z < 0.26) {
        const float top[5] = { 0.60, 0.60, 0.60, 0.50, 0.42 }, low[5] = { 0.300, 0.265, 0.275, 0.290, 0.320 };
        for (int i = 0; i < 5; i++) {
            float t = (0.52 - p.y) / (0.52 - low[i]);
            float z = p.z + 0.240 - i * 0.083 + 0.018 * t * t;
            d = min(d, abs(z) - 0.0190 * (0.50 + 1.15 * t) * (1 - t * t) * min((top[i] - p.y) / 0.06, 1.0));
        }
    }
    // two bands on the outer and back side of every leg; a raised leg, its inside and the belly are plain
    if (p.y < 0.24 && ax > 0.02 && upright > 0) {
        float2 q = float2(ax - 0.094, p.z - (p.z > 0 ? 0.165 : -0.180));
        float s = (atan2(-q.y, q.x) - 0.60) / 0.95;
        float bold = min(upright * 2.5, 1.0);
        float upper = brush(p.y - (p.z > 0 ? 0.156 : 0.150) - 0.012 * s, s, 0.0135 * bold);
        float lower = brush(p.y - (p.z > 0 ? 0.098 : 0.090) - 0.012 * s, s, 0.0130 * bold);
        d = min(d, max(min(upper, lower), length(q) - 0.100) + 0.03 * seat);
    }
    // tail: rings and a dark tip
    float3 along = float3(0, 0.8660, -0.5), root = float3(0, 0.375, -0.31);
    float t = dot(p - root, along);
    if (t > 0.05 && length(p - root - along * t) < 0.09) {
        float ring = (t - 0.112) / 0.116;
        d = min(d, ring < 3.5 ? abs(ring - round(ring)) * 0.116 - 0.0145 : 0.570 - t);
    }
    return d;
}

/// Distance to a bow of a ring of radius r around o; end: sine and cosine of half its angle. Opens downwards.
static float bow(float2 q, float2 o, float r, float2 end) {
    float2 a = float2(abs(q.x - o.x), q.y - o.y);
    return end.y * a.x > end.x * a.y ? length(a - end * r) : abs(length(a) - r);
}

/// Larger of two distances with the corner rounded.
static float smax(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return max(a, b) + h * h * h * k / 6;
}

/// Colour for lines on fur of colour c: a lighter shade on dark fur, a darker one on light fur.
static float3 lineOn(float3 c, float dark, float light) {
    return mix(c * light, c + dark, 1 - smoothstep(0.10, 0.26, dot(c, float3(0.299, 0.587, 0.114))));
}

/// Outline of the brush at p: x inner white line, y dark line around it.
static float2 brushLine(float3 p, float3 n, float4 at, float3 dir, float w) {
    float d = length(p - at.xyz) - at.w, k = step(0.0, dot(n, dir));
    return float2(cover(abs(d) - w * 1.3, w), cover(abs(d) - w * 2.8, w)) * k;
}

struct Gbuf { float4 color [[color(0)]]; float2 depth [[color(1)]]; };

fragment Gbuf catFragment(V2F in [[stage_in]], constant Uni& u [[buffer(0)]], texture2d<float> coat [[texture(0)]]) {
    float3 p = in.rest;
    float w = max(length(fwidth(p)) * 0.75, 1e-5);
    bool black = u.coat == 0, painted = u.coat == 2;
    float3 c = black ? float3(0.020) : mix(float3(0.922, 0.510, 0.188), float3(0.741, 0.345, 0.071), cover(tabby(p, in.upright, u.brow, u.seatA.w), w));
    if (painted) {
        constexpr sampler fine(filter::linear, mip_filter::linear, address::clamp_to_edge);
        c = coat.sample(fine, in.uv).rgb;
    }
    if (in.rn.z > 0.05 && p.z > 0.27 && p.y > 0.42) {
        bool pupils = u.eyes == 0 || u.eyes == 4;
        float3 gold = float3(0.878, 0.659, 0.239), white = float3(0.99, 0.98, 0.95);
        if (painted) gold = p.x > 0 ? u.eyeL.rgb : u.eyeR.rgb;
        bool dim = painted && dot(c, float3(0.299, 0.587, 0.114)) < 0.30;       // lines have to stand out on any fur
        float3 ink = black || (dim && !(pupils && u.eyeOpen > 0.4)) ? gold : pupils ? float3(0.075, 0.045, 0.030) : float3(0.24, 0.11, 0.04);
        // eyes are drawn on the plane that touches the face there: x outwards, y up
        float2 q = float2((abs(p.x) - 0.097) * 0.932 - (p.z - 0.445) * 0.363, p.y - 0.607);
        float line = max(0.0080, 0.5 / u.scale);                                 // never thinner than a pixel
        float shut = bow(float2(q.x, -q.y), float2(0, -0.032), 0.066, float2(0.766, 0.643));
        if (pupils) {
            // the lid comes down in a soft curve while the eye gets wider, and ends as the closed bow
            float open = u.eyeOpen, R = 0.0525, up = u.mouth > 0.01 ? -1 : 1;    // a meow squints from below
            float2 e = float2(q.x / (1 + 0.22 * (1 - open)), q.y);
            float lid = up * e.y - mix(-0.034, 0.090, open) + 3.5 * e.x * e.x;
            float eye = length(e) - R;
            if (open < 0.999) eye = smax(eye, lid, 0.045);
            if (u.eyes == 4) eye = smax(eye, e.y - 0.040 - e.x * 0.13 + 2.5 * e.x * e.x, 0.030);   // flat out: slightly slanted
            float closing = u.mouth > 0.01 ? 0 : 1 - smoothstep(0.16, 0.34, open);
            float rim = mix(mix(abs(eye), eye, saturate(closing * 3)), shut, closing) - line;    // the ring fills up first
            if (black) c = mix(c, gold, cover(rim, w));
            else if (painted) {
                float bare = smoothstep(0.25, 0.55, open);
                if (!dim) c = mix(c, c * 0.42, cover(eye - 0.0105, w) * bare);
                c = mix(c, gold, cover(eye - 0.0045, w) * bare);                 // a coloured iris with a large pupil
                c = mix(c, mix(ink, float3(0.045, 0.035, 0.032), bare), cover(mix(eye + 0.0150 * bare, shut - line, closing), w));
            }
            else {
                float bare = smoothstep(0.25, 0.55, open);                       // the white is gone before the eye is
                c = mix(c, white, cover(eye - 0.004, w) * bare);
                c = mix(c, ink, cover(mix(eye + 0.0105 * bare, shut - line, closing), w));
            }
        } else if (u.eyes == 3) {
            float r = length(q), side = p.x > 0 ? 1.0 : -1.0;
            float turns = r / 0.0185 - side * atan2(q.y, q.x) / (2 * M_PI_F) - u.time * 1.6;
            c = mix(c, ink, cover((abs(fract(turns) - 0.5) - 0.23) * 0.0185, w) * cover(r - 0.052, w));
        } else {
            // closed eyes hang in a shallow bow, happy eyes arch up
            c = mix(c, ink, cover((u.eyes == 1 ? shut : bow(q, float2(0, -0.034), 0.058, float2(0.946, 0.326))) - line, w));
        }
        if (u.mouth > 0.02) {
            float mo = u.mouth, h = 0.114 * mo, half_ = 0.070 * (0.55 + 0.45 * mo);
            float2 m = float2(p.x, 0.560 - p.y);                                 // y down from the upper lip
            float2 k = float2(abs(m.x) / half_, max(m.y, 0.0) / h);
            float jaw = max((pow(pow(k.x, 2.7) + pow(k.y, 2.7), 1 / 2.7) - 1) * min(half_, h), -m.y);
            float tongue = (length((m - float2(0, h * 0.98)) / float2(0.046, 0.036 * mo)) - 1) * 0.036 * mo;
            float fang = max(abs(abs(m.x) - 0.040) - 0.0125 * (1 - m.y / (0.044 * mo)), -m.y);
            float3 inside = mix(float3(0.62, 0.13, 0.20), float3(0.93, 0.45, 0.52), cover(tongue, w));
            c = mix(c, mix(inside, float3(0.98), cover(fang, w)), cover(jaw, w));
        }
    }
    // no contour in the hollow between the front legs and beside the nape, it would only show crumbs
    float seen = 1;
    if (p.z > 0 && p.y > 0.05 && p.y < 0.28) seen = smoothstep(0.0, 0.03, abs(p.x) - mix(0.025, 0.050, saturate((p.y - 0.09) / 0.04)));
    if (p.y > 0.44 && p.y < 0.62) seen = 1 - smoothstep(0.055, 0.095, abs(p.x)) * smoothstep(0.15, 0.45, -in.rn.z);
    if (u.brushAt.w > 0) {
        float2 a = brushLine(p, in.rn, u.brushAt, u.brushN.xyz, w);
        if (u.brushN.w > 0) a = max(a, brushLine(p * float3(-1, 1, 1), in.rn * float3(-1, 1, 1), u.brushAt, u.brushN.xyz, w) * 0.55);
        c = mix(mix(c, float3(0.10), a.y * 0.75), float3(1), a.x);
    }
    Gbuf g; g.color = float4(c, 1); g.depth = float2(in.depth, seen);
    return g;
}

fragment float4 shadowFragment(V2F in [[stage_in]]) { return float4(1); }

// ------------------------------------------------------------- things
struct ThingVert { packed_float3 pos, nrm, color; float pattern; };
struct PieceIn { float4 at, turn, size; };
struct ThingV { float4 pos [[position]]; float3 rest, nrm; float3 color [[flat]]; float depth; int pattern [[flat]]; };

static float3 rotate(float4 q, float3 v) { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

vertex ThingV thingVertex(uint id [[vertex_id]], const device ThingVert* v [[buffer(0)]], constant PieceIn& t [[buffer(1)]], constant Uni& u [[buffer(2)]]) {
    float3 r = float3(v[id].pos), p = t.at.xyz + rotate(t.turn, r * t.size.xyz);
    if (u.shadow > 0.5) p = float3(p.x + max(p.y, 0.0) * 0.20, 0, p.z - max(p.y, 0.0) * 0.10);
    float2 s = float2(p.x, p.y * u.cosP - p.z * u.sinP);
    ThingV o;
    o.depth = p.y * u.sinP + p.z * u.cosP;
    float2 n = (s - u.center) / u.half_;
    n = float2((n.x * 0.5 + 0.5) * u.used.x * 2 - 1, 1 - (0.5 - n.y * 0.5) * u.used.y * 2);
    o.pos = float4(n, 0.5 - o.depth * 0.2, 1);
    o.rest = r; o.nrm = rotate(t.turn, float3(v[id].nrm) / t.size.xyz);
    o.color = float3(v[id].color); o.pattern = int(v[id].pattern);
    return o;
}

static float hash21(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }

/// Distance to the print of a paw, r wide.
static float pawPrint(float2 q, float r) {
    q /= r;
    float d = length((q - float2(0, -0.22)) / float2(1.25, 1)) - 0.36;
    for (int i = 0; i < 4; i++) { float a = (i - 1.5) * 0.52; d = min(d, length(q - float2(sin(a), cos(a)) * 0.72 + float2(0, 0.14)) - 0.165); }
    return d * r;
}

fragment Gbuf thingFragment(ThingV in [[stage_in]], constant Uni& u [[buffer(0)]]) {
    float3 p = in.rest, c = in.color;
    float w = max(length(fwidth(p)) * 0.75, 1e-5);
    if (in.pattern == 1) {
        // threads wound round the ball in bundles that cross each other
        float3 n = normalize(p);
        const float3 way[4] = { float3(0.86, 0.36, 0.36), float3(-0.45, 0.80, 0.40), float3(0.25, -0.45, 0.86), float3(0.10, 0.62, -0.78) };
        float best = -1; int k = 0;
        for (int i = 0; i < 4; i++) { float3 a = normalize(cross(way[i], float3(0.31, 0.52, 0.80))); float s = abs(dot(n, a)); if (s > best) { best = s; k = i; } }
        float t = dot(n, normalize(way[k])) * 7.5;
        float line = (abs(fract(t) - 0.5) - 0.085) / 7.5 * 0.14;
        c = mix(c, c * float3(0.74, 0.62, 0.66), cover(line, w));
    } else if (in.pattern == 2) {
        float t = p.y * 26 + atan2(p.x, p.z) / (2 * M_PI_F);
        c = mix(c, c * float3(0.80, 0.76, 0.70), cover((abs(fract(t) - 0.5) - 0.13) / 26, w));
    } else if (in.pattern == 3) {
        bool round_ = p.z * p.z + p.x * p.x < 0.075 && p.y < 0.12;                       // the bowl, else the front of the box
        float2 q = round_ ? float2(atan2(p.x, p.z) * 0.235, p.y - 0.055) : float2(p.x + 0.17, p.y - 0.118);
        c = mix(c, round_ ? float3(0.93, 0.95, 0.95) : c * float3(0.70, 0.62, 0.55), cover(pawPrint(q, round_ ? 0.036 : 0.072), w));
        if (!round_ && p.y > 0.0) c = mix(c, c * 0.90, cover(abs(p.x - 0.30) - 0.030, w));      // tape
    } else if (in.pattern == 4) {
        float2 g = p.xz * 5.5, cell = floor(g); float d = 1; float tint = 0;
        for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++) {
            float2 o = cell + float2(i, j); float2 at = o + 0.5 + 0.55 * (float2(hash21(o), hash21(o + 7.7)) - 0.5);
            float l = length(g - at); if (l < d) { d = l; tint = hash21(o + 3.1); }
        }
        c = mix(c * 0.66, c * (0.92 + 0.42 * tint), cover((d - 0.40) / 5.5, w));
    }
    // two flat tones: light from the upper left, like the shadow on the floor says
    float3 n = normalize(in.nrm);
    float lit = dot(n, normalize(float3(-0.55, 0.75, 0.40)));
    c *= mix(0.86, 1.0, smoothstep(-0.02, 0.02, lit - 0.02));
    Gbuf g; g.color = float4(c, 1); g.depth = float2(in.depth, 3);               // 2 and more: not the cat
    return g;
}

fragment float4 thingShadowFragment(ThingV in [[stage_in]]) { return float4(1); }

// ------------------------------------------------------------- composite
struct Quad { float4 pos [[position]]; float2 uv; };

vertex Quad regionVertex(uint id [[vertex_id]], constant Uni& u [[buffer(0)]]) {
    float2 k = float2(id & 1, id >> 1);
    float2 s = u.center + (k * 2 - 1) * u.half_;
    float2 px = u.root + float2(s.x, -s.y) * u.scale;
    Quad o;
    o.pos = float4(px / u.target * float2(2, -2) + float2(-1, 1), 0, 1);
    o.uv = float2(k.x, 1 - k.y) * u.used;
    return o;
}

constexpr sampler lin(filter::linear, address::clamp_to_zero);
constexpr sampler near_(filter::nearest, address::clamp_to_edge);

fragment float4 shadowComposite(Quad in [[stage_in]], constant Uni& u [[buffer(0)]], texture2d<float> tex [[texture(0)]]) {
    return float4(0, 0, 0, tex.sample(lin, in.uv).r * 0.19 * u.opacity * smoothstep(0.05, 0.25, u.sinP));      // no floor when seen from below
}

fragment float4 catComposite(Quad in [[stage_in]], constant Uni& u [[buffer(0)]],
                             texture2d<float> color [[texture(0)]], texture2d<float> depth [[texture(1)]]) {
    float2 px = 1.0 / float2(color.get_width(), color.get_height());
    float2 f = px / (u.scale * u.texel) * 0.25;
    float4 c = 0.25 * (color.sample(lin, in.uv + f) + color.sample(lin, in.uv - f)
                     + color.sample(lin, in.uv + float2(f.x, -f.y)) + color.sample(lin, in.uv + float2(-f.x, f.y)));
    // cracks thinner than a line belong to the cat, wider gaps show the border
    float crack = 0.016 / u.texel;
    float4 ring = 0;
    for (int i = 0; i < 16; i++) {
        float a = i * M_PI_F / 8;
        ring += color.sample(lin, in.uv + float2(cos(a), sin(a)) * crack * px) / 16;
    }
    float around = ring.a;
    bool thing = depth.sample(near_, in.uv).g > 1.5;
    c += float4(thing ? ring.rgb / max(around, 0.01) : u.coat == 0 ? float3(0.020) : u.coat == 1 ? float3(0.922, 0.510, 0.188) : ring.rgb / max(around, 0.01), 1) * (1 - c.a) * smoothstep(0.72, 0.90, around);
    // white sticker border: dilate the silhouette by a disc, its rim one pixel soft
    float near = around > 0.01 ? 1 : 0;
    if (near < 1) {
        float R = u.outline / u.texel, soft = 0.25 / (u.scale * u.texel), rim = 0;
        for (int i = 0; i < 40; i++) {
            float a = (i + 0.5) * 2 * M_PI_F / 40;
            float2 q = float2(cos(a), sin(a)) * px;
            near = max(near, color.sample(lin, in.uv + q * (R - soft)).a);
            rim = max(rim, color.sample(lin, in.uv + q * (R + soft)).a);
        }
        near = (near + rim) * 0.5;
    }
    // thin contour where one part of the body passes in front of another: the depth jumps there,
    // while on a slope or in a crease it climbs evenly
    float3 body = c.rgb;
    if (c.a > 0.5) {
        float2 sub = px / (u.scale * u.texel);
        float w = clamp(0.0080, 0.8 / u.scale, 6.5 / u.scale) / u.texel, line = 0, rim = 0;
        for (int k = 0; k < 6; k++) {
            float2 at = in.uv + (float2(k + 0.5, (k * 5 + 2) % 6 + 0.5) / 6 - 0.5) * sub;
            float2 here = depth.sample(near_, at).rg;
            float d0 = here.x, jump = 0;
            for (int i = 0; i < 8; i++) {
                float a = (i + (k & 1) * 0.5) * M_PI_F / 4;
                float2 q = float2(cos(a), sin(a)) * w * px;
                float front = depth.sample(near_, at + q).r, back = depth.sample(near_, at - q).r;
                float mid = depth.sample(near_, at + q * 0.5).r - d0, rest = front - d0 - mid;
                if (front < -9 || back < -9) rim += 1.0 / 48;
                if (front > -9 && back > -9) jump = max(jump, max(mid, rest) - max(min(mid, rest), 0.0) - max(d0 - back, 0.0));
            }
            line += smoothstep(0.016, 0.045, jump) * (here.y > 1.5 ? here.y - 2 : here.y) / 6;
        }
        float3 fur = c.rgb / c.a, ink = thing ? lineOn(fur, 0.20, 0.62) : u.coat == 0 ? float3(0.25) : u.coat == 1 ? float3(0.70, 0.33, 0.08) : lineOn(fur, 0.23, 0.68);
        // white fur would melt into the white border
        if (u.coat == 2 && !thing) line = max(line, smoothstep(0.0, 0.25, rim) * smoothstep(0.72, 0.90, dot(fur, float3(0.299, 0.587, 0.114))) * 0.55);
        body = mix(body, ink * c.a, line * mix(0.85, 0.15, saturate(u.round_ * 2)));      // a ball hides its folded legs
    }
    float3 rgb = float3(0.961) * near * (1 - c.a) + body;
    return float4(rgb, max(near, c.a)) * u.opacity;
}

// ------------------------------------------------------------- marks
struct MarkIn { float2 at, size, to; float2 uv0, uv1; float4 color; float angle; int kind; float ring, pad; };
struct MarkV { float4 pos [[position]]; float2 p; float2 size; float2 len; float2 uv; float4 color [[flat]]; int kind [[flat]]; float ring [[flat]]; };

vertex MarkV markVertex(uint id [[vertex_id]], uint inst [[instance_id]], const device MarkIn* marks [[buffer(0)]], constant Uni& u [[buffer(1)]]) {
    MarkIn m = marks[inst];
    float2 k = float2(id & 1, id >> 1) * 2 - 1;
    MarkV o; o.color = m.color; o.kind = m.kind; o.ring = m.ring; o.size = m.size; o.len = 0;
    float2 s;
    float pad = 2.0 / u.scale;
    if (m.kind == 0) {
        float2 d = m.to - m.at; float L = length(d); float2 x = L > 1e-6 ? d / L : float2(1, 0), y = float2(-x.y, x.x);
        float r = m.size.x * 0.5 + pad;
        o.p = float2(k.x * (L * 0.5 + r), k.y * r); o.len = float2(L * 0.5, m.size.x * 0.5);
        s = (m.at + m.to) * 0.5 + x * o.p.x + y * o.p.y;
    } else {
        float2 e = m.kind == 1 ? m.size + m.ring + pad : m.size * 0.5;
        o.p = k * e;
        float c = cos(m.angle), n = sin(m.angle);
        s = m.at + float2(o.p.x * c - o.p.y * n, o.p.x * n + o.p.y * c);
    }
    o.uv = mix(m.uv0, m.uv1, float2(k.x * 0.5 + 0.5, 0.5 - k.y * 0.5));
    float2 px = u.root + float2(s.x, -s.y) * u.scale;
    o.pos = float4(px / u.target * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}

fragment float4 markFragment(MarkV in [[stage_in]], constant Uni& u [[buffer(0)]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear);
    float4 tex = atlas.sample(s, in.uv);
    if (in.kind == 2) return tex * in.color * float4(float3(in.color.a), 1);
    float d;
    if (in.kind == 0) d = length(float2(max(abs(in.p.x) - in.len.x, 0.0), in.p.y)) - in.len.y;
    else {
        float k = length(in.p / in.size), g = length(in.p / (in.size * in.size));
        d = k < 1e-4 ? -min(in.size.x, in.size.y) : k * (k - 1) / g;
        if (in.ring > 0) d = abs(d) - in.ring * 0.5;
    }
    float a = saturate(0.5 - d * u.scale) * in.color.a;
    return float4(in.color.rgb * a, a);
}
"""
