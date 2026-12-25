import simd

/// A place on the cat's skin, measured in the rest pose, so that it stays put when the cat moves.
public struct SkinPoint: Sendable {
    public var at, normal: V3
    public var uv: V2
    public init(at: V3, normal: V3, uv: V2) { self.at = at; self.normal = normal; self.uv = uv }
}

/// Finds the skin under a point of the picture.
public final class Picker {
    private let mesh: CatMesh
    private var screen: [V3]                    // x right, y up, z towards the viewer
    private var low = V2.zero, cell: Float = 1
    private var starts = [Int32](repeating: 0, count: Picker.n * Picker.n + 1), list: [Int32] = []
    private static let n = 96

    public init(mesh: CatMesh) { self.mesh = mesh; screen = mesh.positions }

    /// Takes the pose and the camera of the picture that is on screen.
    public func pose(_ skin: [DualQuat], pitch: Float) {
        let s = sin(pitch), c = cos(pitch)
        var lo = V2(repeating: .infinity), hi = V2(repeating: -.infinity)
        for i in screen.indices {
            let p = Picker.bend(mesh.positions[i], skin, mesh.joints[i], mesh.weights[i])
            let q = V3(p.x, p.y * c - p.z * s, p.y * s + p.z * c)
            screen[i] = q; lo = min(lo, V2(q.x, q.y)); hi = max(hi, V2(q.x, q.y))
        }
        low = lo; cell = max((hi - lo).max() / Float(Picker.n) * 1.0001, 1e-6)
        // triangles sorted into the squares of a grid, so that a pick looks at a few of them
        var count = [Int32](repeating: 0, count: Picker.n * Picker.n + 1)
        eachSquare { k, _ in count[k + 1] += 1 }
        for k in 1..<count.count { count[k] += count[k - 1] }
        starts = count; list = [Int32](repeating: 0, count: Int(count.last!))
        eachSquare { k, t in list[Int(count[k])] = Int32(t); count[k] += 1 }
    }

    private func eachSquare(_ f: (Int, Int) -> Void) {
        let n = Picker.n
        for t in 0..<mesh.indices.count / 3 {
            let (a, b, c) = corners(t)
            let lo = (min(min(a, b), c) - V3(low, 0)) / cell, hi = (max(max(a, b), c) - V3(low, 0)) / cell
            for y in Int(max(lo.y, 0))...min(Int(max(hi.y, 0)), n - 1) { for x in Int(max(lo.x, 0))...min(Int(max(hi.x, 0)), n - 1) { f(y * n + x, t) } }
        }
    }
    private func corners(_ t: Int) -> (V3, V3, V3) {
        (screen[Int(mesh.indices[t * 3])], screen[Int(mesh.indices[t * 3 + 1])], screen[Int(mesh.indices[t * 3 + 2])])
    }

    /// `s`: cat units on screen, origin at the root, y up.
    public func pick(_ s: V2) -> SkinPoint? {
        let g = (s - low) / cell
        guard g.x >= 0, g.y >= 0, g.x < Float(Picker.n), g.y < Float(Picker.n) else { return nil }
        let k = Int(g.y) * Picker.n + Int(g.x)
        var best: (t: Int, w: V3)?, near = -Float.infinity
        for i in starts[k]..<starts[k + 1] {
            let t = Int(list[Int(i)]), (a, b, c) = corners(t)
            func cross(_ p: V3, _ q: V3) -> Float { (p.x - s.x) * (q.y - s.y) - (p.y - s.y) * (q.x - s.x) }
            let w = V3(cross(b, c), cross(c, a), cross(a, b)), sum = w.x + w.y + w.z
            guard abs(sum) > 1e-14, w.min() >= 0 || w.max() <= 0 else { continue }
            let z = (w.x * a.z + w.y * b.z + w.z * c.z) / sum
            if z > near { near = z; best = (t, w / sum) }
        }
        guard let (t, w) = best else { return nil }
        let i = (0..<3).map { Int(mesh.indices[t * 3 + $0]) }
        func mix<T: SIMD>(_ v: [T]) -> T where T.Scalar == Float { v[i[0]] * w.x + v[i[1]] * w.y + v[i[2]] * w.z }
        return SkinPoint(at: mix(mesh.positions), normal: simd_normalize(mix(mesh.normals)), uv: mix(mesh.uvs))
    }

    /// Points under a straight line of the picture, without its start. Neighbours lie closer than `reach` on the skin;
    /// where they do not, the line leaps from one part of the body to another.
    public func line(from a: V2, to b: V2, reach: Float) -> [SkinPoint?] {
        var out: [SkinPoint?] = []
        func fill(_ s: Float, _ p: SkinPoint?, _ t: Float, _ q: SkinPoint?) {
            let wide = (t - s) * simd_distance(a, b)
            let apart = p.flatMap { p in q.map { simd_distance(p.at, $0.at) > reach } } ?? ((p == nil) != (q == nil))
            if wide > reach || (apart && wide > 0.0008) {
                let m = (s + t) / 2, r = pick(a + (b - a) * m)
                fill(s, p, m, r); fill(m, r, t, q)
            } else { out.append(q) }
        }
        fill(0, pick(a), 1, pick(b))
        return out
    }

    /// The same blend as in the vertex shader.
    /// The whole skin in a pose.
    public static func skinned(_ m: CatMesh, _ skin: [DualQuat]) -> [V3] { m.positions.indices.map { bend(m.positions[$0], skin, m.joints[$0], m.weights[$0]) } }
    static func bend(_ r: V3, _ skin: [DualQuat], _ joints: SIMD4<UInt16>, _ weights: SIMD4<Float>) -> V3 {
        var a = SIMD4<Float>.zero, b = a
        let first = skin[Int(joints[0])].real
        for k in 0..<4 {
            let q = skin[Int(joints[k])], w = simd_dot(q.real, first) < 0 ? -weights[k] : weights[k]
            a += q.real * w; b += q.dual * w
        }
        let l = simd_length(a); a /= l; b /= l
        let u = V3(a.x, a.y, a.z), v = V3(b.x, b.y, b.z)
        return r + 2 * simd_cross(u, simd_cross(u, r) + a.w * r) + 2 * (a.w * v - b.w * u + simd_cross(u, v))
    }
}
