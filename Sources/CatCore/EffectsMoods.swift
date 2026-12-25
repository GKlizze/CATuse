import simd

extension Effects {
    static func moodFace(_ clip: String, _ t: Float) -> Face? {
        switch clip {
        case "SpinAndFall":
            if t > 0.26, t < 2.70 { return (.dizzy, 1, 0) }
            if t >= 2.70, t < 2.92 { return (.asleep, 1, 0) }          // squeezed shut while it shakes its head
            return (.open, t < 1 ? 1 : 0.25 + 0.75 * smooth(2.92, 3.02, t), 0)
        case "PurrAndTurn":
            let shut = pop(t, 0.05, 2.02, fadeIn: 0.12, fadeOut: 0.12)
            return shut > 0.8 ? (.happy, 1, 0) : (.open, 1 - shut, 0)
        case "Meow":
            let m = pop(t, 0.11, 1.52, fadeIn: 0.12, fadeOut: 0.18)
            let voice = 0.86 + 0.14 * max(pop(t, 0.12, 0.42), pop(t, 0.60, 0.96))
            return m > 0.6 ? (.happy, 1, m * voice) : (.open, 1 - m, m * voice)
        default: return nil
        }
    }

    static func moodMarks(_ clip: String, _ t: Float, _ rig: Rig, _ w: WorldPose, _ loud: Bool) -> [Mark] {
        switch clip {
        case "SpinAndFall": return dizzyStars(t, Camera.project(w.pos[rig.head]))
        case "PurrAndTurn": return purrLines(t, rig, w) + hearts(t, Camera.project(w.pos[rig.head]))
        case "Meow": return bubble(t, rig, w, loud)
        default: return []
        }
    }

    /// Scale of a mark that pops up a little too large, then settles.
    private static func spring(_ t: Float, _ a: Float, _ seconds: Float) -> Float {
        let p = saturate((t - a) / seconds) - 1
        return 1 + p * p * (2.7 * p + 1.7)
    }

    /// Five stars on a flat ring above the head; those at the back are smaller and pass behind the paws.
    private static func dizzyStars(_ t: Float, _ head: V2) -> [Mark] {
        let a = pop(t, 1.42, 2.76, fadeIn: 0.14, fadeOut: 0.16)
        guard a > 0.01 else { return [] }
        return (0..<5).map { k in
            let g = Float(k) * 2 * .pi / 5 - t * 3.6, near = -sin(g)
            return Mark(.star, at: head + V2(0.04 + cos(g) * 0.30, 0.44 - near * 0.11), size: V2(repeating: (0.085 + 0.016 * near) * (0.6 + 0.4 * a)),
                        angle: 0.35 * sin(g + Float(k)), color: V4(1, 1, 1, a), behind: near < 0)
        }
    }

    /// Arcs that shiver on both sides of the cat, just outside its silhouette.
    private static func purrLines(_ t: Float, _ rig: Rig, _ w: WorldPose) -> [Mark] {
        let a = pop(t, 0.06, 2.06, fadeIn: 0.14, fadeOut: 0.16)
        guard a > 0.01 else { return [] }
        let wide: [(Int, Float)] = [(rig.head, 0.23), (rig.chest, 0.15), (rig.hips, 0.17)] + rig.legs.map { ($0.foot, 0.07) } + rig.tail.map { ($0, 0.03) }
        let y = Camera.project(w.pos[rig.chest]).y + 0.035, n = 6
        var out: [Mark] = []
        for side: Float in [-1, 1] {
            let edge = wide.map { side * w.pos[$0].x + $1 }.max()!
            for k in 0..<3 {
                let blink = 0.65 + 0.35 * sin(t * 34 - Float(k) * 1.9), strength: Float = [1, 1, 0.4][k]
                let grey = simd_mix(Ink.white, Ink.grey, V4(repeating: blink * strength)).alpha(a)     // opaque, or the joints would show
                let x = edge + 0.075 + 0.042 * Float(k) + 0.006 * sin(t * 94), tall = 0.100 + 0.010 * Float(k)
                let p = (0...n).map { i -> V2 in
                    let u = 2 * Float(i) / Float(n) - 1
                    return V2(side * (x + 0.022 * (1 - u * u)), y + u * tall)
                }
                for i in 0..<n {
                    out.append(Mark(.capsule(to: p[i + 1]), at: p[i], size: V2(0.014, 0), color: grey))
                }
            }
        }
        return out
    }

    /// Hearts leave the cheeks left and right in turn, grow, rise and fade.
    private static func hearts(_ t: Float, _ head: V2) -> [Mark] {
        let a = 1 - smooth(1.86, 2.08, t), life: Float = 1.0
        return (0..<6).compactMap { k in
            let p = (t - 0.14 - 0.27 * Float(k)) / life, side: Float = k % 2 == 0 ? 1 : -1
            guard p > 0, p < 1 else { return nil }
            let rise = 1 - (1 - p) * (1 - p), sway = 0.014 * sin(p * 7 + Float(k) * 2)
            return Mark(.heart, at: head + V2(side * (0.28 + 0.07 * p + 0.03 * Float(k / 2 % 2)) + sway, 0.14 + 0.40 * rise),
                        size: V2(repeating: 0.085 + 0.065 * spring(p, 0.02, 0.4)), angle: -side * 0.10 + sway * 6,
                        color: V4(1, 1, 1, a * smooth(0, 0.14, p) * (1 - smooth(0.68, 1, p))), behind: p < 0.3)
        }
    }

    /// Two small rings, then the bubble, each growing out of the one before.
    private static func bubble(_ t: Float, _ rig: Rig, _ w: WorldPose, _ loud: Bool) -> [Mark] {
        let out = smooth(1.40, 1.56, t), big: Float = loud ? 1 : 0.72, head = w.rot[rig.head]
        guard t > 0.1, out < 1 else { return [] }
        // beside the outer ear on the side the cat looks to, so that it never hides the tail
        let tips = [Float(-0.13), 0.13].map { Camera.project(w.pos[rig.head] + head.act(V3($0, 0.38, -0.06))) }
        let right = smooth(0.2, 0.6, head.act(V3(0, 0, 1)).x), side = V2(2 * right - 1, 1)
        let edge = min(tips[0].x, tips[1].x) * (1 - right) + max(tips[0].x, tips[1].x) * right
        let from = V2(edge, max(tips[0].y, tips[1].y)) + V2(0.112, -0.062) * side
        func ring(_ at: V2, _ r: V2, _ start: Float) -> [Mark] {
            let a = smooth(start, start + 0.06, t) * (1 - out), s = spring(t, start, 0.15) * (0.75 + 0.25 * big), at = from + at * side
            return [Mark(.ellipse(ring: 0), at: at, size: r * s + V2(repeating: 0.020), color: Ink.white.alpha(a)),
                    Mark(.ellipse(ring: 0.014), at: at, size: r * s, color: Ink.dark.alpha(a))]
        }
        let a = smooth(0.15, 0.21, t) * (1 - out), s = spring(t, 0.15, 0.17) * (1 - 0.22 * out) * big
        return ring(.zero, V2(0.034, 0.029), 0.10) + ring(V2(0.065, 0.085), V2(0.057, 0.045), 0.12)
            + [Mark(.meow(loud: loud), at: from + (V2(0.065, 0.135) + V2(0.156, 0.188) * s) * side, size: V2(1, 0.42) * s, color: V4(1, 1, 1, a))]
    }
}
