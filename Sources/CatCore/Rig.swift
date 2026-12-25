import Foundation
import simd

/// Local pose. Every joint's rest rotation is identity, so `rot` is the change from rest.
public struct Pose {
    public var rot: [Quat]
    public var pos: [V3]
    public init(rot: [Quat], pos: [V3]) { self.rot = rot; self.pos = pos }
}

public struct DualQuat {
    public var real, dual: SIMD4<Float>
}

public struct WorldPose {
    public var rot: [Quat]
    public var pos: [V3]
}

public struct Leg {
    public let upper, lower, foot: Int
    public let isFront: Bool
}

public final class Rig {
    public let names: [String]
    public let parents: [Int]
    public let rest: [V3]              // model-space rest positions
    public let restPose: Pose
    public let legs: [Leg]             // front L, front R, hind L, hind R
    public let tail: [Int]
    public let root, hips, spine, chest, neck, head: Int
    public let earsLower: [Int], earsUpper: [Int]
    public var count: Int { names.count }
    /// End points of the last bone in each chain, for drawing the skeleton.
    public var tips: [(joint: Int, tip: V3)] {
        var t = [(tail[11], rest[tail[11]] * 2 - rest[tail[10]])]
        for (k, x) in [(0, Float(1)), (1, Float(-1))] { t.append((earsUpper[k], V3(0.154 * x, 0.970, 0.215))) }
        if let m = names.firstIndex(of: "muzzle") { t.append((m, rest[m] + V3(0, 0, 0.04))) }
        for l in legs { t.append((l.foot, rest[l.foot] + V3(0, -0.05, 0.06))) }
        return t
    }

    init(names: [String], parents: [Int], rest: [V3]) {
        self.names = names; self.parents = parents; self.rest = rest
        let index = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
        func f(_ n: String) -> Int { index[n]! }
        root = f("root"); hips = f("hips"); spine = f("spine"); chest = f("chest"); neck = f("neck"); head = f("head")
        legs = [("front", "L"), ("front", "R"), ("hind", "L"), ("hind", "R")].map { k, s in
            Leg(upper: f("\(k)1.\(s)"), lower: f("\(k)2.\(s)"), foot: f("\(k)3.\(s)"), isFront: k == "front")
        }
        tail = (1...12).map { f(String(format: "tail%02d", $0)) }
        earsLower = [f("ear1.L"), f("ear1.R")]; earsUpper = [f("ear2.L"), f("ear2.R")]
        restPose = Pose(rot: Array(repeating: identityQuat, count: names.count),
                        pos: names.indices.map { parents[$0] < 0 ? rest[$0] : rest[$0] - rest[parents[$0]] })
    }

    public func world(_ p: Pose) -> WorldPose {
        var w = WorldPose(rot: p.rot, pos: p.pos)
        for i in names.indices where parents[i] >= 0 {
            let q = parents[i]
            w.rot[i] = w.rot[q] * p.rot[i]
            w.pos[i] = w.pos[q] + w.rot[q].act(p.pos[i])
        }
        return w
    }

    /// Rewrites the local transforms of the joints in `idx` (parents first) from a world pose.
    public func localize(_ w: WorldPose, into p: inout Pose, _ idx: [Int]) {
        for i in idx {
            let q = parents[i]
            let inv = w.rot[q].inverse
            p.rot[i] = inv * w.rot[i]
            p.pos[i] = inv.act(w.pos[i] - w.pos[q])
        }
    }

    /// Dual quaternions keep the volume of bent legs and tail, unlike blended matrices.
    public func skin(_ w: WorldPose) -> [DualQuat] {
        names.indices.map { i in
            let q = w.rot[i], t = w.pos[i] - q.act(rest[i])
            return DualQuat(real: q.vector, dual: (Quat(ix: t.x, iy: t.y, iz: t.z, r: 0) * q).vector * 0.5)
        }
    }

    /// Two-bone IK with a little stretch, bending in the plane the leg already has.
    public func solveLeg(_ leg: Leg, _ w: inout WorldPose, target: V3) {
        let a = w.pos[leg.upper], b = w.pos[leg.lower], c = w.pos[leg.foot]
        var la = simd_distance(a, b), lb = simd_distance(b, c)
        var d = simd_distance(target, a)
        guard d > 1e-4 else { return }
        let k = max(1, d / ((la + lb) * 0.998)); la *= k; lb *= k
        d = clamp(d, abs(la - lb) + 0.01, la + lb)
        let u = (target - a) / simd_distance(target, a)
        var pole = (b - a) - u * simd_dot(b - a, u)
        if simd_length(pole) < 1e-3 {
            let f = w.rot[leg.upper].act(V3(0, 0, leg.isFront ? -1 : 1)); pole = f - u * simd_dot(f, u)
        }
        pole = simd_normalize(pole)
        let ca = clamp((la * la + d * d - lb * lb) / (2 * la * d), -1, 1)
        let nb = a + u * la * ca + pole * la * (max(0, 1 - ca * ca)).squareRoot()
        w.rot[leg.upper] = arc(simd_normalize(b - a), simd_normalize(nb - a)) * w.rot[leg.upper]
        w.rot[leg.lower] = arc(simd_normalize(c - b), simd_normalize(target - nb)) * w.rot[leg.lower]
        w.pos[leg.lower] = nb; w.pos[leg.foot] = target
    }
}

public final class Clip {
    public static let fps: Float = 60
    public let name: String
    public let loops: Bool
    public let frames: Int
    public let joints: Int
    public let rot: [Quat]          // frames * joints
    public let pos: [V3]
    public var duration: Float { Float(frames - 1) / Clip.fps }

    init(name: String, loops: Bool, frames: Int, joints: Int, rot: [Quat], pos: [V3]) {
        self.name = name; self.loops = loops; self.frames = frames; self.joints = joints; self.rot = rot; self.pos = pos
    }

    /// Samples at `time`. The root joint keeps the clip's own root motion.
    public func sample(_ time: Float) -> Pose {
        var t = time
        if loops, duration > 0 { t = t.truncatingRemainder(dividingBy: duration); if t < 0 { t += duration } }
        let f = clamp(t * Clip.fps, 0, Float(frames - 1))
        let i = min(Int(f), max(frames - 2, 0)), a = f - Float(i)
        let p = i * joints, q = min(i + 1, frames - 1) * joints
        var out = Pose(rot: Array(rot[p..<p + joints]), pos: Array(pos[p..<p + joints]))
        for j in 0..<joints {
            out.rot[j] = nlerp(out.rot[j], rot[q + j], a)
            out.pos[j] += (pos[q + j] - out.pos[j]) * a
        }
        return out
    }
}

public struct CatMesh {
    public var positions: [V3] = []
    public var normals: [V3] = []
    public var joints: [SIMD4<UInt16>] = []
    public var weights: [SIMD4<Float>] = []
    /// Place of every vertex on a painted coat, y down.
    public var uvs: [V2] = []
    public var indices: [UInt32] = []

    /// Tells coats painted for this model from those made for another one.
    public var layout: String {
        var h: UInt64 = 0xcbf29ce484222325
        for u in uvs { for k in [u.x.bitPattern, u.y.bitPattern] { h = (h ^ UInt64(k)) &* 0x100000001b3 } }
        return String(h, radix: 16)
    }
}

/// Everything loaded from cat.glb.
public final class CatAsset {
    public let rig: Rig
    public let mesh: CatMesh
    public let actions: [String: Clip]
    public let motions: [Clip]

    public static func bundled() throws -> CatAsset {
        // inside CATuse.app the model sits next to the other resources
        guard let url = Bundle.main.url(forResource: "cat", withExtension: "glb")
            ?? Bundle.module.url(forResource: "cat", withExtension: "glb") else { throw GLBError.missing }
        return try CatAsset(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(data: Data) throws {
        let glb = try GLB(data)
        let (rig, order) = try glb.rig()
        self.rig = rig
        mesh = try glb.mesh()
        var a: [String: Clip] = [:], m: [Clip] = []
        for c in try glb.clips(rig: rig, order: order) {
            if c.name.hasPrefix("mm_") { m.append(c) } else { a[c.name] = c }
        }
        actions = a; motions = m.sorted { $0.name < $1.name }
    }

    /// A still of one action, for the Mechanism window.
    public func frame(_ clip: Clip, at t: Float, heading: Float) -> CatFrame {
        var p = clip.sample(t)
        p.rot[rig.root] = yawQuat(heading) * p.rot[rig.root]
        p.pos[rig.root] = .zero
        let w = rig.world(p)
        var f = CatFrame()
        f.world = w; f.skin = rig.skin(w); f.time = t
        f.ball = clip.name.hasPrefix("Roll") ? CatFrame.fullBall : 0
        f.brow = clip.name == "Loading" ? 0 : 1
        (f.eyes, f.eyeOpen, f.mouth) = Effects.face(clip.name, t)
        f.marks = Effects.marks(clip.name, t, rig: rig, world: w, heading: heading)
        return f
    }
}
