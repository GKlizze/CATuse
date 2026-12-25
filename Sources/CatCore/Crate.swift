import simd

/// The cardboard box: its measures, and its walls as the cat inside feels them.
public enum Crate {
    /// Half of its width and depth, its height, and how thick the cardboard is, in units.
    public static let half = V2(0.52, 0.38), high: Float = 0.33, wall: Float = 0.012

    /// The two ways a cat fits in: across, looking out at the front, and lengthwise, for lying down.
    static func facings(_ heading: Float) -> (across: Float, along: Float) { (wrapAngle(heading), wrapAngle(heading + .pi / 2)) }
}

/// Changes between the space of the cat (units from its root, y up) and that of the box it is in.
struct Walls {
    let from: V3, turn: Quat
    /// `at`: the middle of the box seen from the root of the cat on the ground plane, `lift`: height of the cat above the bottom of the box; units.
    init(at: V2, heading: Float, lift: Float) { from = V3(at.x, -lift, at.y); turn = yawQuat(heading) }

    func local(_ p: V3) -> V3 { turn.inverse.act(p - from) }
    func world(_ p: V3) -> V3 { from + turn.act(p) }
    /// Space on either side of the middle for something `r` thick.
    static func room(_ r: Float) -> V2 { Crate.half - V2(repeating: Crate.wall + r) }

    /// The nearest place that is not in or behind a wall. Above the rim everything is free.
    func inside(_ p: V3, _ r: Float) -> V3 {
        var q = local(p); guard q.y < Crate.high + r else { return p }
        let m = Walls.room(r); q.x = clamp(q.x, -m.x, m.x); q.z = clamp(q.z, -m.y, m.y)
        return world(q)
    }

    /// Lays a tail that would go through a wall along it instead. `ahead`: where the cat looks, that is the way round a corner.
    func wrap(_ line: [V3], _ r: Float, ahead: V3) -> [V3] {
        let m = V3(Walls.room(r).x, 0, Walls.room(r).y), f = turn.inverse.act(ahead)
        let old = line.map(local); var out = [old[0]], way: Float = 0
        for i in 1..<old.count {
            let d = old[i] - old[i - 1]; var p = out[i - 1] + d
            if p.y < Crate.high + r {
                for (a, b) in [(0, 2), (2, 0)] where abs(p[a]) > m[a] {
                    let lost = abs(p[a]) - m[a]; p[a] = p[a] > 0 ? m[a] : -m[a]
                    if way == 0 || abs(p[b] + way * lost) > m[b] { way = abs(d[b]) > 0.012 ? (d[b] > 0 ? 1 : -1) : abs(f[b]) > 0.3 ? (f[b] > 0 ? 1 : -1) : (p[b] > 0 ? -1 : 1) }
                    p[b] += way * lost
                    if abs(p[b]) > m[b] { p.y += abs(p[b]) - m[b]; p[b] = p[b] > 0 ? m[b] : -m[b] }         // in the corner, upwards
                }
            }
            out.append(p)
        }
        return out.map(world)
    }
}
