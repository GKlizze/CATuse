import CatCore
import simd

/// Patterns that the fragment shader draws on things.
enum Pattern: Float { case plain, yarn, sisal, print, kibble, soil }

/// Builds the things from simple solids. One unit is the height of the cat's ear tips, y is up, z faces the viewer.
struct ThingMesh {
    private(set) var data: [Float] = []           // position, normal, colour, pattern
    private(set) var count = 0

    private mutating func put(_ p: V3, _ n: V3, _ c: V3, _ k: Pattern) { data += [p.x, p.y, p.z, n.x, n.y, n.z, c.x, c.y, c.z, k.rawValue]; count += 1 }
    mutating func triangle(_ p: [V3], _ n: [V3], _ c: V3, _ k: Pattern = .plain) { for i in 0..<3 { put(p[i], n[i], c, k) } }
    mutating func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ color: V3, _ k: Pattern = .plain) {
        let n = simd_normalize(simd_cross(b - a, d - a))
        triangle([a, b, c], [n, n, n], color, k); triangle([a, c, d], [n, n, n], color, k)
    }

    /// A grid of points bent into a surface; normals follow from the neighbours.
    mutating func surface(_ nu: Int, _ nv: Int, _ c: V3, _ k: Pattern = .plain, flip: Bool = false, _ f: (Float, Float) -> V3) {
        func at(_ i: Int, _ j: Int) -> V3 { f(Float(i) / Float(nu), Float(j) / Float(nv)) }
        func normal(_ i: Int, _ j: Int) -> V3 {
            let u = Float(i) / Float(nu), v = clamp(Float(j) / Float(nv), 0.002, 0.998), h: Float = 1e-3
            let n = simd_cross(f(u + h, v) - f(u - h, v), f(u, v + h) - f(u, v - h)), m = simd_length(n)
            return m < 1e-12 ? V3(0, 1, 0) : (flip ? -n : n) / m
        }
        for i in 0..<nu { for j in 0..<nv {
            let p = [at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)], n = [normal(i, j), normal(i + 1, j), normal(i + 1, j + 1), normal(i, j + 1)]
            triangle([p[0], p[1], p[2]], [n[0], n[1], n[2]], c, k); triangle([p[0], p[2], p[3]], [n[0], n[2], n[3]], c, k)
        } }
    }
    /// Turns an outline (radius, height) round the upright axis, from the top down or the bottom up.
    mutating func lathe(_ line: [V2], _ c: V3, _ k: Pattern = .plain, n: Int = 40, at o: V3 = .zero) {
        for (a, b) in zip(line, line.dropFirst()) {
            let d = b - a, m = simd_length(d); if m < 1e-6 { continue }
            let side = V2(d.y, -d.x) / m
            for i in 0..<n {
                let g = [Float(i), Float(i + 1)].map { $0 / Float(n) * 2 * Float.pi }
                func p(_ q: V2, _ g: Float) -> V3 { o + V3(q.x * sin(g), q.y, q.x * cos(g)) }
                func nn(_ g: Float) -> V3 { V3(side.x * sin(g), side.y, side.x * cos(g)) }
                triangle([p(a, g[0]), p(a, g[1]), p(b, g[1])], [nn(g[0]), nn(g[1]), nn(g[1])], c, k)
                triangle([p(a, g[0]), p(b, g[1]), p(b, g[0])], [nn(g[0]), nn(g[1]), nn(g[0])], c, k)
            }
        }
    }
    mutating func ellipsoid(_ o: V3, _ r: V3, _ c: V3, _ k: Pattern = .plain, n: Int = 28, turn q: Quat = identityQuat) {
        surface(n, n / 2, c, k, flip: true) { u, v in
            let a = u * 2 * .pi, b = v * .pi
            return o + q.act(V3(sin(b) * sin(a), cos(b), sin(b) * cos(a)) * r)
        }
    }
    /// A round rod along a curve, thinner towards the end.
    mutating func rod(_ f: @escaping (Float) -> V3, _ r0: Float, _ r1: Float, _ c: V3, n: Int = 24) {
        surface(10, n, c) { u, v in
            let t = simd_normalize(f(v + 0.01) - f(v - 0.01)), side = simd_normalize(simd_cross(t, abs(t.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0))), up = simd_cross(side, t)
            let a = u * 2 * Float.pi, r = (r0 + (r1 - r0) * v) * (v > 0.97 ? max(0.02, (1 - v) / 0.03) : 1)
            return f(v) + (side * cos(a) + up * sin(a)) * r
        }
    }
    /// A block with its underside left out.
    mutating func block(_ lo: V3, _ hi: V3, _ c: V3, top: V3? = nil, _ k: Pattern = .plain) {
        let a = lo, b = hi
        quad(V3(a.x, a.y, b.z), V3(b.x, a.y, b.z), V3(b.x, b.y, b.z), V3(a.x, b.y, b.z), c, k)
        quad(V3(b.x, a.y, a.z), V3(a.x, a.y, a.z), V3(a.x, b.y, a.z), V3(b.x, b.y, a.z), c, k)
        quad(V3(b.x, a.y, b.z), V3(b.x, a.y, a.z), V3(b.x, b.y, a.z), V3(b.x, b.y, b.z), c, k)
        quad(V3(a.x, a.y, a.z), V3(a.x, a.y, b.z), V3(a.x, b.y, b.z), V3(a.x, b.y, a.z), c, k)
        quad(V3(a.x, b.y, b.z), V3(b.x, b.y, b.z), V3(b.x, b.y, a.z), V3(a.x, b.y, a.z), top ?? c, k)
    }
    /// A thin card, seen from both sides.
    mutating func card(_ a: V3, _ b: V3, _ c: V3, _ d: V3, front: V3, back: V3, thick: Float = 0.012, _ k: Pattern = .plain) {
        let n = simd_normalize(simd_cross(b - a, d - a)) * thick
        quad(a, b, c, d, front, k); quad(b - n, a - n, d - n, c - n, back)
        for (p, q) in [(a, b), (b, c), (c, d), (d, a)] { quad(p - n, q - n, q, p, front * 1.08) }
    }
}

enum ThingPart: Int, CaseIterable {
    case ball, mouse, key, bowl, food, box, post, plant

    var mesh: ThingMesh {
        var m = ThingMesh()
        switch self {
        case .ball:
            m.ellipsoid(.zero, V3(repeating: 0.14), V3(0.910, 0.365, 0.400), .yarn, n: 40)
        case .mouse:
            let fur = V3(0.640, 0.630, 0.680), pink = V3(0.940, 0.640, 0.660), dark = V3(0.10, 0.09, 0.10)
            // a drop: round behind, pointed at the nose, flat below
            m.surface(32, 24, fur) { u, v in
                let a = u * 2 * .pi, z = 0.175 - 0.345 * v, w = 0.092 * pow(sin(.pi * pow(max(v, 1e-4), 0.62)), 0.72)
                return V3(w * cos(a), max(0.012, 0.074 + w * 0.92 * sin(a)), z)
            }
            m.ellipsoid(V3(0, 0.074, 0.176), V3(repeating: 0.017), pink, n: 14)
            for s: Float in [-1, 1] {
                m.ellipsoid(V3(0.062 * s, 0.150, 0.035), V3(0.046, 0.050, 0.016), fur, n: 20, turn: Quat(angle: 0.45 * s, axis: V3(0, 1, 0)))
                m.ellipsoid(V3(0.066 * s, 0.150, 0.047), V3(0.029, 0.033, 0.010), pink, n: 16, turn: Quat(angle: 0.45 * s, axis: V3(0, 1, 0)))
                m.ellipsoid(V3(0.050 * s, 0.098, 0.112), V3(repeating: 0.0135), dark, n: 14)
            }
            m.rod({ t in V3(0.055 * sin(t * 5), 0.045 + 0.05 * t * t, -0.150 - 0.24 * t) }, 0.014, 0.007, pink)
        case .key:
            let brass = V3(0.905, 0.720, 0.290)
            m.rod({ t in V3(0, 0.055 * t, 0) }, 0.011, 0.011, brass, n: 4)
            for s: Float in [-1, 1] { m.ellipsoid(V3(0.036 * s, 0.072, 0), V3(0.034, 0.026, 0.010), brass, n: 18) }
        case .bowl:
            let glaze = V3(0.330, 0.600, 0.720), rim = V3(0.560, 0.770, 0.850)
            m.lathe([V2(0.250, 0), V2(0.243, 0.030), V2(0.213, 0.112)], glaze, .print, n: 56)
            m.lathe([V2(0.213, 0.112), V2(0.207, 0.124), V2(0.196, 0.128), V2(0.186, 0.122)], rim, n: 56)
            m.lathe([V2(0.186, 0.122), V2(0.165, 0.060), V2(0.0001, 0.045)], glaze * 0.80, n: 56)
        case .food:
            m.lathe((0...8).map { k in let t = Float(k) / 8; return V2(max(1 - t, 0.0001), 0.5 * sin(t * .pi / 2)) }, V3(0.560, 0.350, 0.200), .kibble, n: 40)
        case .box:
            let w = Crate.half.x, d = Crate.half.y, h = Crate.high, out = V3(0.820, 0.635, 0.430), side = V3(0.735, 0.550, 0.360), within = V3(0.610, 0.440, 0.285)
            m.card(V3(-w, 0, d), V3(w, 0, d), V3(w, h, d), V3(-w, h, d), front: out, back: within, .print)
            m.card(V3(w, 0, -d), V3(-w, 0, -d), V3(-w, h, -d), V3(w, h, -d), front: out, back: within * 1.06)
            m.card(V3(w, 0, d), V3(w, 0, -d), V3(w, h, -d), V3(w, h, d), front: side, back: within)
            m.card(V3(-w, 0, -d), V3(-w, 0, d), V3(-w, h, d), V3(-w, h, -d), front: side, back: within * 1.12)
            // flaps
            let light = V3(0.880, 0.700, 0.490)
            m.card(V3(w, h, d - 0.02), V3(w + 0.13, h - 0.085, d - 0.05), V3(w + 0.13, h - 0.085, -d + 0.05), V3(w, h, -d + 0.02), front: light, back: side)
            m.card(V3(-w, h, -d + 0.02), V3(-w - 0.13, h - 0.085, -d + 0.05), V3(-w - 0.13, h - 0.085, d - 0.05), V3(-w, h, d - 0.02), front: light, back: side)
            m.card(V3(-w + 0.03, h, -d), V3(w - 0.03, h, -d), V3(w - 0.07, h + 0.115, -d - 0.075), V3(-w + 0.07, h + 0.115, -d - 0.075), front: light, back: out)
            m.card(V3(-w + 0.02, h, d), V3(-w + 0.05, h - 0.085, d + 0.045), V3(w - 0.05, h - 0.085, d + 0.045), V3(w - 0.02, h, d), front: light, back: out)
            // a cushion
            m.surface(36, 10, V3(0.475, 0.560, 0.745)) { u, v in
                let a = u * 2 * Float.pi, r = pow(v, 0.8), c = cos(a), s = sin(a), k = pow(pow(abs(c), 4) + pow(abs(s), 4), -0.25)
                return V3((w - 0.03) * r * k * s, 0.02 + 0.085 * (1 - pow(v, 5)), (d - 0.03) * r * k * c)
            }
        case .post:
            let plush = V3(0.560, 0.625, 0.560), rope = V3(0.870, 0.755, 0.560)
            m.lathe([V2(0.300, 0), V2(0.300, 0.045), V2(0.288, 0.060), V2(0.085, 0.060)], plush, n: 56)
            m.lathe([V2(0.082, 0.060), V2(0.082, 0.980)], rope, .sisal, n: 40)
            m.lathe([V2(0.082, 0.965), V2(0.125, 0.975), V2(0.140, 1.010), V2(0.125, 1.050), V2(0.080, 1.070), V2(0.0001, 1.075)], plush, n: 40)
        case .plant:
            let clay = V3(0.800, 0.440, 0.290), leaf = V3(0.330, 0.590, 0.330), young = V3(0.450, 0.690, 0.370)
            m.lathe([V2(0.115, 0), V2(0.153, 0.190)], clay, n: 44)
            m.lathe([V2(0.153, 0.184), V2(0.176, 0.184), V2(0.182, 0.246), V2(0.156, 0.250), V2(0.150, 0.215)], clay * V3(1.07, 1.1, 1.12), n: 44)
            m.lathe([V2(0.154, 0.222), V2(0.0001, 0.236)], V3(0.300, 0.205, 0.150), n: 40)
            let leaves: [(way: Float, out: Float, up: Float, wide: Float)] = [(0.3, 0.24, 0.40, 0.052), (1.5, 0.27, 0.34, 0.050), (2.7, 0.23, 0.43, 0.050), (3.9, 0.26, 0.37, 0.052), (5.2, 0.27, 0.35, 0.052), (0.9, 0.10, 0.55, 0.046), (4.4, 0.09, 0.57, 0.046)]
            for (i, l) in leaves.enumerated() {
                let f = V3(sin(l.way), 0, cos(l.way)), side = V3(f.z, 0, -f.x), c = i % 2 == 0 ? leaf : young
                func mid(_ t: Float) -> V3 { V3(0, 0.215, 0) + f * (0.03 + l.out * pow(t, 1.5)) + V3(0, l.up * (1.25 * t - 0.42 * t * t * t), 0) }
                for back in [false, true] {
                    m.surface(8, 14, back ? c * 0.86 : c, flip: back) { u, v in
                        let w = l.wide * pow(sin(.pi * min(pow(v, 0.62), 0.999)), 0.8) + 0.004 * (1 - v), x = (u * 2 - 1)
                        return mid(v) + side * (w * x) + (V3(0, 1, 0) - f * 0.5) * (abs(x) * w * 0.55) - (back ? V3(0, 0.004, 0) : .zero)
                    }
                }
            }
        }
        return m
    }
}

/// One solid part of a thing, placed relative to the root of the picture.
public struct Piece {
    var part: ThingPart
    var at = V3.zero, turn = identityQuat, size = V3(1, 1, 1)
}

/// How to draw a thing: its parts, marks on the floor, and the room the picture needs.
public struct ThingPicture {
    public var pieces: [Piece] = [], marks: [Mark] = []
    /// Middle and half the side of a square that holds everything, in units on the screen (y up), relative to the place of the thing.
    public var middle: V2, half: Float

    public init(_ t: Thing, clock: Float = 0) {
        let k = t.kind, sway = Quat(angle: t.wobble.x * (k == .box ? 0.10 : 0.16), axis: V3(0, 0, 1)), up = V3(0, t.y, 0)
        let base = sway * yawQuat(t.heading)
        switch k {
        case .ball: pieces = [Piece(part: .ball, at: up + V3(0, 0.14, 0), turn: t.turn)]
        case .mouse:
            let tremble = t.wound > 0 ? Quat(angle: 0.05 * sin(t.wound * 60), axis: V3(0, 0, 1)) : identityQuat
            let q = base * tremble
            pieces = [Piece(part: .mouse, at: up, turn: q), Piece(part: .key, at: up + q.act(V3(0, 0.158, -0.035)), turn: q * yawQuat(t.wound * 9))]
        case .bowl:
            pieces = [Piece(part: .bowl, at: up, turn: sway)]
            if t.fill > 0.02 { let r = lerp(0.115, 0.180, t.fill); pieces.append(Piece(part: .food, at: up + V3(0, lerp(0.046, 0.088, t.fill), 0), turn: sway, size: V3(r, lerp(0.05, 0.135, t.fill), r))) }
        case .box: pieces = [Piece(part: .box, at: up, turn: base)]
        case .post: pieces = [Piece(part: .post, at: up, turn: base)]
        case .plant:
            // it turns over the edge of the pot
            let f = forward(t.leanTo), d = V3(f.x, 0, f.y), r = lerp(0.115, 0.176, smooth(0.9, 1.4, t.lean.x)), q = Quat(angle: t.lean.x, axis: V3(d.z, 0, -d.x))
            pieces = [Piece(part: .plant, at: up + d * r - q.act(d * r), turn: sway * q)]
            if t.spilled > 0.02 {
                let at = V2(d.x * 0.42, -d.z * 0.42 * Camera.sinP), s = t.spilled
                for (o, r) in [(V2(0, 0), Float(0.150)), (V2(0.11, 0.035), 0.075), (V2(-0.10, -0.045), 0.085), (V2(0.05, -0.065), 0.060), (V2(-0.17, 0.015), 0.024), (V2(0.19, -0.03), 0.020), (V2(0.02, 0.085), 0.026)] {
                    let p = at + o * V2(1, 0.8) * s, size = V2(r, r * 0.45) * (0.4 + 0.6 * s)
                    marks.append(Mark(.ellipse(ring: 0), at: p, size: size + V2(repeating: 0.022), color: SIMD4(0.961, 0.961, 0.961, 1), behind: true))
                }
                for m in marks { marks.append(Mark(.ellipse(ring: 0), at: m.at, size: m.size - V2(repeating: 0.022), color: SIMD4(0.300, 0.205, 0.150, 1), behind: true)) }
            }
        }
        let reach: Float = switch k { case .ball: 0.26; case .mouse: 0.46; case .bowl: 0.38; case .box: 0.80; case .post: 0.68; case .plant: t.lean.x > 0.05 ? 0.98 : 0.56 }
        middle = V2(0.03, (k == .post ? 0.46 : k == .plant ? (t.lean.x > 0.05 ? 0.22 : 0.40) : k == .box ? 0.10 : k == .ball ? 0.13 : 0.07) + t.y * Camera.cosP / 2)
        half = reach + t.y * 0.5
    }

    /// The same parts seen from another root, `by` units away on the floor.
    public func moved(_ by: V2) -> [Piece] { pieces.map { var p = $0; p.at += V3(by.x, 0, by.y); return p } }
}
