import simd

extension Effects {
    /// How far the eyes are open: (time, openness), eased in between. Below 0.16 they are shut.
    private static let lids: [String: [(Float, Float)]] = [
        "LieDown": [(1.15, 1), (1.42, 0.35), (1.62, 0.8), (1.95, 0.55), (2.36, 0)],
        "Sleep": [(0, 0)],
        "WakeUp": [(0.05, 0), (0.24, 0.6), (0.38, 1), (0.44, 1), (0.52, 0), (0.62, 1), (0.92, 0.9), (1.14, 0), (1.60, 0), (1.78, 0.75),
                   (1.88, 0.75), (1.96, 0), (2.24, 0), (2.40, 1)],
        "Stretch": [(0.60, 1), (0.82, 0), (1.52, 0), (1.72, 0.8), (1.82, 0.8), (1.94, 0), (2.12, 0), (2.28, 1)],
    ]

    static func restFace(_ clip: String, _ t: Float) -> Face? {
        guard let keys = lids[clip] else { return nil }
        var open = keys[0].1
        for (a, b) in zip(keys, keys.dropFirst()) where t > a.0 { open = a.1 + (b.1 - a.1) * smooth(a.0, b.0, t) }
        return open < 0.16 ? (.asleep, 1, 0) : (.open, open, 0)
    }

    static func restMarks(_ clip: String, _ t: Float, _ rig: Rig, _ w: WorldPose) -> [Mark] {
        switch clip {
        case "Sleep": return snore(t, 1, rig, w)
        case "LieDown": return snore(t - 2.8, smooth(2.3, 2.8, t), rig, w)      // carries on in Sleep
        case "WakeUp": return snore(t, 1 - smooth(0, 0.25, t), rig, w)
        case "Loading": return spinner(t, rig: rig, world: w)
        default: return []
        }
    }

    /// Letters that rise from the back, away from the head. Three are in the air at a time; Sleep (6.4 s) sees six of them leave.
    private static func snore(_ t: Float, _ alpha: Float, _ rig: Rig, _ w: WorldPose) -> [Mark] {
        guard alpha > 0.01 else { return [] }
        let back = Camera.project((w.pos[rig.hips] + w.pos[rig.chest]) / 2)
        let side = clamp((back.x - Camera.project(w.pos[rig.head]).x) / 0.12, -1, 1)
        return (0..<3).map { k in
            let q = t / 3.2 + Float(k) / 3, p = q - q.rounded(.down)
            let fade = smooth(0, 0.14, p) * (1 - smooth(0.70, 1, p))
            let drift = 0.04 + 0.085 * p + 0.075 * p * p * p * p
            return Mark(.letterZ, at: back + V2(side * drift, 0.225 + 0.365 * p), size: V2(0.92, 1) * (0.10 + 0.12 * p),
                        angle: 0.10 + 0.05 * sin(2 * .pi * p), color: V4(1, 1, 1, alpha * fade))
        }
    }

    /// Eight strokes in a ring that lies flat on the forehead, midway between the eyes and the dip between the ears.
    static func spinner(_ t: Float, rig: Rig, world w: WorldPose) -> [Mark] {
        let n = 8, step = Int(t * 10) % n, lean: Float = 1.02
        let q = w.rot[rig.head], centre = w.pos[rig.head] + q.act(V3(0, 0.170, 0.160))
        let right = q.act(V3(1, 0, 0)), up = q.act(V3(0, cos(lean), -sin(lean)))
        let facing = simd_dot(simd_cross(right, up), V3(0, Camera.sinP, Camera.cosP))
        guard facing > 0.1 else { return [] }
        return (0..<n).map { k in
            let g = Float(k) / Float(n) * 2 * .pi, ray = right * sin(g) + up * cos(g)
            let age = Float((step - k + n) % n) / Float(n)
            return Mark(.capsule(to: Camera.project(centre + ray * 0.074)), at: Camera.project(centre + ray * 0.050), size: V2(0.023, 0),
                        color: V4(0.95, 0.95, 0.95, (1 - 0.85 * age) * smooth(0.1, 0.4, facing)))
        }
    }
}
