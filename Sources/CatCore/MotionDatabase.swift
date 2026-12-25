import simd

/// Feature vector: 4 foot positions, 4 foot velocities, hip velocity, 3 trajectory points, 3 trajectory facings.
public typealias Feature = (SIMD16<Float>, SIMD16<Float>, SIMD8<Float>)

public struct TrajectoryPoint {
    public var position: V2      // ground plane, relative to the root, in the root's facing frame
    public var facing: V2
    public init(position: V2, facing: V2) { self.position = position; self.facing = facing }
}

public final class MotionDatabase {
    public static let horizon: [Float] = [0.1, 0.2, 0.35]
    static let size = 40

    public struct Range {
        public let clip: Int, start: Int, count: Int, searchable: Int
        /// Played only while the cat sprints; all other clips only while it does not.
        public let sprint: Bool
    }

    public let rig: Rig
    public let clips: [Clip]
    public let ranges: [Range]
    public let frameCount: Int
    /// Root speed of each frame in units per second.
    public private(set) var speed: [Float] = []
    /// Turn rate of each frame in radians per second.
    public private(set) var turn: [Float] = []
    /// How flat the ears lie in each frame, 0 to 1: the sign of a sprint.
    public private(set) var pinned: [Float] = []
    /// The cat is on its way in this frame, neither standing nor coming to a stop.
    public private(set) var goes: [Bool] = []
    /// Foot is on the ground.
    public private(set) var contact: [SIMD4<UInt8>] = []
    public let topSpeed: Float
    private var features: [SIMD8<Float>] = []     // 5 per frame, normalised and weighted
    private var mean = [Float](repeating: 0, count: size), scale = [Float](repeating: 1, count: size)
    private let rangeOf: [Int]

    public init(rig: Rig, clips: [Clip]) {
        self.rig = rig; self.clips = clips
        var rs: [Range] = [], n = 0, owner: [Int] = []
        let tail = Int((MotionDatabase.horizon.last! * Clip.fps).rounded(.up))
        for (i, c) in clips.enumerated() {
            rs.append(Range(clip: i, start: n, count: c.frames, searchable: max(1, c.frames - tail - 1), sprint: c.name.hasPrefix("mm_sprint")))
            owner += Array(repeating: i, count: c.frames); n += c.frames
        }
        ranges = rs; frameCount = n; rangeOf = owner
        var raw = [[Float]](); raw.reserveCapacity(n)
        var top: Float = 0
        for c in clips {
            let j = c.joints
            func root(_ f: Int) -> (V2, Float) {
                let g = min(max(f, 0), c.frames - 1) * j + rig.root
                let p = c.pos[g], d = c.rot[g].act(V3(0, 0, 1))
                return (V2(p.x, p.z), atan2(d.x, d.z))
            }
            // foot positions in clip space
            var feet = [[V3]](), hips = [V3]()
            for f in 0..<c.frames {
                let w = rig.world(Pose(rot: Array(c.rot[f * j..<(f + 1) * j]), pos: Array(c.pos[f * j..<(f + 1) * j])))
                feet.append(rig.legs.map { w.pos[$0.foot] }); hips.append(w.pos[rig.hips])
                pinned.append(MotionDatabase.pinned(w, rig))
            }
            for f in 0..<c.frames {
                let (p, h) = root(f), inv = yawQuat(-h)
                let a = max(f - 1, 0), b = min(f + 1, c.frames - 1), dt = Float(max(b - a, 1)) / Clip.fps
                var v = [Float](), con = SIMD4<UInt8>()
                for k in 0..<4 { let q = inv.act(feet[f][k] - V3(p.x, 0, p.y)); v += [q.x, q.y, q.z] }
                for k in 0..<4 {
                    let q = inv.act((feet[b][k] - feet[a][k]) / dt); v += [q.x, q.y, q.z]
                    let ground = rig.rest[rig.legs[k].foot].y
                    // still on either side of this frame: counts the first and the last frame of a step too
                    let still = min(simd_distance(feet[f][k], feet[a][k]), simd_distance(feet[b][k], feet[f][k])) * Clip.fps
                    con[k] = (still < 0.45 && f > 0 && f < c.frames - 1 || simd_length(q) < 0.45) && feet[f][k].y < ground + 0.02 ? 1 : 0
                }
                let hv = inv.act((hips[b] - hips[a]) / dt); v += [hv.x, hv.y, hv.z]
                for t in MotionDatabase.horizon {
                    let (q, _) = root(f + Int((t * Clip.fps).rounded()))
                    let l = inv.act(V3(q.x - p.x, 0, q.y - p.y)); v += [l.x, l.z]
                }
                for t in MotionDatabase.horizon {
                    let (_, g) = root(f + Int((t * Clip.fps).rounded())); let d = forward(g - h); v += [d.x, d.y]
                }
                goes.append(MotionDatabase.goes((0..<3).map { k in
                    TrajectoryPoint(position: V2(v[27 + k * 2], v[28 + k * 2]), facing: V2(v[33 + k * 2], v[34 + k * 2]))
                }))
                v.append(0)
                raw.append(v); contact.append(con)
                let s = simd_distance(root(b).0, root(a).0) / dt
                speed.append(s); turn.append(wrapAngle(root(b).1 - root(a).1) / dt); top = max(top, s)
            }
        }
        topSpeed = top
        // Normalise per group so that every group counts by its weight, not its units. The sprint is left out:
        // it is searched by itself, and next to its speeds a slow walk would pass for standing still.
        let usual = rs.filter { !$0.sprint }.flatMap { raw[$0.start..<$0.start + $0.count] }
        let groups: [(Swift.Range<Int>, Float)] = [(0..<12, 0.7), (12..<24, 0.7), (24..<27, 0.8), (27..<33, 2.4), (33..<39, 1.5)]
        for (r, weight) in groups {
            var dev: Float = 0
            for k in r {
                mean[k] = usual.reduce(0) { $0 + $1[k] } / Float(usual.count)
                dev += (usual.reduce(0) { $0 + ($1[k] - mean[k]) * ($1[k] - mean[k]) } / Float(usual.count)).squareRoot()
            }
            dev = max(dev / Float(r.count), 1e-4)
            for k in r { scale[k] = weight / dev / Float(r.count).squareRoot() }
        }
        features.reserveCapacity(n * 5)
        for v in raw { features += pack(v) }
    }

    /// A path that moves or turns from the start and still does at its end.
    static func goes(_ t: [TrajectoryPoint]) -> Bool {
        simd_length(t[0].position) > 0.012 && simd_distance(t[2].position, t[1].position) > 0.018
            || abs(t[0].facing.x) > 0.04 && abs(t[2].facing.x - t[1].facing.x) > 0.06
    }

    static func pinned(_ w: WorldPose, _ rig: Rig) -> Float {
        saturate((simd_length(toScaledAxis(w.rot[rig.head].inverse * w.rot[rig.earsUpper[0]])) - 0.35) / 0.85)
    }

    private func pack(_ v: [Float]) -> [SIMD8<Float>] {
        (0..<5).map { b in
            var s = SIMD8<Float>()
            for k in 0..<8 { let i = b * 8 + k; s[k] = (v[i] - mean[i]) * scale[i] }
            return s
        }
    }

    /// Pose features are taken from `current`; trajectory features from `trajectory`.
    public func query(current: Int, trajectory: [TrajectoryPoint]) -> [SIMD8<Float>] {
        var q = Array(features[current * 5..<current * 5 + 5])
        func put(_ i: Int, _ x: Float) { q[i / 8][i % 8] = (x - mean[i]) * scale[i] }
        for (k, t) in trajectory.enumerated() {
            put(27 + k * 2, t.position.x); put(28 + k * 2, t.position.y)
            put(33 + k * 2, t.facing.x); put(34 + k * 2, t.facing.y)
        }
        return q
    }

    @inline(__always) private func cost(_ f: UnsafePointer<SIMD8<Float>>, _ q: UnsafePointer<SIMD8<Float>>, _ limit: Float) -> Float {
        // trajectory lives in the last two blocks: test them first and bail out early
        var d = f[4] - q[4], c = (d * d).sum()
        d = f[3] - q[3]; c += (d * d).sum()
        if c >= limit { return c }
        d = f[0] - q[0]; c += (d * d).sum()
        d = f[1] - q[1]; c += (d * d).sum()
        d = f[2] - q[2]; c += (d * d).sum()
        return c
    }

    public func cost(of frame: Int, _ q: [SIMD8<Float>]) -> Float {
        features.withUnsafeBufferPointer { f in q.withUnsafeBufferPointer { cost(f.baseAddress! + frame * 5, $0.baseAddress!, .infinity) } }
    }

    /// Exhaustive nearest neighbour search, through all clips or only those of a sprint or of the other gaits,
    /// through all frames or only those that go somewhere or that do not.
    public func search(_ q: [SIMD8<Float>], startingFrom best0: Int? = nil, bias: Float = 0, sprint: Bool? = nil, going: Bool? = nil) -> (frame: Int, cost: Float) {
        var best = best0 ?? 0
        var bc = best0.map { cost(of: $0, q) - bias } ?? Float.infinity
        features.withUnsafeBufferPointer { fp in
            q.withUnsafeBufferPointer { qp in
                let f = fp.baseAddress!, p = qp.baseAddress!
                for r in ranges where sprint == nil || r.sprint == sprint {
                    for i in r.start..<r.start + r.searchable where going == nil || goes[i] == going {
                        let c = cost(f + i * 5, p, bc)
                        if c < bc { bc = c; best = i }
                    }
                }
            }
        }
        return (best, bc)
    }

    public func range(of frame: Int) -> Range { ranges[rangeOf[frame]] }

    /// Local pose at a fractional frame, with the root joint removed.
    public func pose(frame: Int, fraction: Float) -> Pose {
        let r = range(of: frame), c = clips[r.clip]
        var p = c.sample((Float(frame - r.start) + fraction) / Clip.fps)
        p.rot[rig.root] = identityQuat; p.pos[rig.root] = .zero
        return p
    }
}

/// Removes pops when the source animation changes: keeps the difference to the new
/// source and lets it decay like a critically damped spring.
public struct Inertializer {
    private var rot: [V3], rotV: [V3], pos: [V3], posV: [V3]
    private var last: Pose?, before: Pose?, lastDt: Float = 1 / 60
    public var halflife: Float = 0.07

    public init(count: Int) {
        rot = Array(repeating: .zero, count: count); rotV = rot; pos = rot; posV = rot
    }

    /// Call when the source jumps. `source` and `next` are the new source now and a moment later.
    public mutating func transition(to source: Pose, next: Pose, step: Float) {
        guard let l = last, let b = before else { return }
        for i in rot.indices {
            let sv = toScaledAxis(next.rot[i] * source.rot[i].inverse) / step
            let ov = toScaledAxis(l.rot[i] * b.rot[i].inverse) / lastDt
            rot[i] = toScaledAxis(l.rot[i] * source.rot[i].inverse)
            rotV[i] = simd_clamp(ov - sv, V3(repeating: -25), V3(repeating: 25))
            pos[i] = l.pos[i] - source.pos[i]
            posV[i] = simd_clamp((l.pos[i] - b.pos[i]) / lastDt - (next.pos[i] - source.pos[i]) / step, V3(repeating: -4), V3(repeating: 4))
        }
    }

    public mutating func apply(_ source: Pose, dt: Float) -> Pose {
        let y = dampingFor(halflife: halflife), e = exp(-y * dt)
        var out = source
        for i in rot.indices {
            let jr = rotV[i] + rot[i] * y; rot[i] = (rot[i] + jr * dt) * e; rotV[i] = (rotV[i] - jr * y * dt) * e
            let jp = posV[i] + pos[i] * y; pos[i] = (pos[i] + jp * dt) * e; posV[i] = (posV[i] - jp * y * dt) * e
            out.rot[i] = (fromScaledAxis(rot[i]) * source.rot[i]).normalized
            out.pos[i] = source.pos[i] + pos[i]
        }
        before = last ?? out; last = out; lastDt = max(dt, 1e-4)
        return out
    }
}
