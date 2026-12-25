import simd

/// Faces, contacts and marks of the clips in Art/anim/life.py, whose distances and times are repeated here.
extension Effects {
    /// How far in front of the root the bowl, the post and the plant stand.
    static let bowlAt: Float = 0.58, postAt: Float = 0.42, potAt: Float = 0.50

    /// When a paw comes down, and how hard.
    static func contacts(_ clip: String) -> [(time: Float, force: Float)] {
        switch clip {
        case "LeftPaw", "RightPaw", "BothPaws": [(hit(clip)!, 1)]
        case "Push": [(0.34, 0.3), (0.58, 0.4), (1.24, 2.6)]
        case "Pounce": [(0.46, 1)]
        default: []
        }
    }
    /// When a leaping clip leaves the floor and lands.
    static func flight(_ clip: String) -> (off: Float, land: Float)? {
        switch clip { case "Pounce": (0.20, 0.46); case "Jump": (0.26, 0.60); default: nil }
    }

    static func lifeFace(_ clip: String, _ t: Float) -> Face? {
        switch clip {
        case "Eat": let u = t.truncatingRemainder(dividingBy: 3.2); return u > 2.05 && u < 2.95 ? (.happy, 1, 0) : (.open, 0.72, 0)
        case "Groom": return (.asleep, 1, 0)
        case "Sniff": return (.open, 1 - 0.25 * pop(t, 0.3, 1.1), 0)
        case "Scratch": return (.happy, 1, 0)
        case "Pounce": return (t < 0.5 ? .focused : .open, 1, 0)
        default: return nil
        }
    }

    static func lifeMarks(_ clip: String, _ t: Float, _ rig: Rig, _ w: WorldPose) -> [Mark] {
        guard clip == "Scratch" else { return [] }
        // three short strokes fly off below each paw while it is drawn down
        return (0..<2).flatMap { k -> [Mark] in
            let u = (t / 0.9 + Float(k) / 2 + 0.75).truncatingRemainder(dividingBy: 1), a = pop(u, 0, 0.42, fadeIn: 0.06, fadeOut: 0.2)
            guard a > 0.02 else { return [] }
            let foot = w.pos[rig.legs[k].foot] + w.rot[rig.legs[k].foot].act(V3(0, 0, 0.05)), p = Camera.project(foot)
            return (-1...1).map { i in
                let s = p + V2(Float(i) * 0.036, -0.045 - 0.16 * u)
                return Mark(.capsule(to: s + V2(Float(i) * 0.010, -0.050)), at: s, size: V2(0.012, 0), color: Ink.white.alpha(a))
            }
        }
    }

    /// Hearts that rise for as long as the cat is stroked.
    static func affection(_ t: Float, _ a: Float, _ head: V2) -> [Mark] {
        (0..<3).map { k in
            let q = t / 1.5 + Float(k) / 3, n = q.rounded(.down), p = q - n, side: Float = (Int(n) + k) % 2 == 0 ? 1 : -1
            let rise = 1 - (1 - p) * (1 - p)
            return Mark(.heart, at: head + V2(side * (0.24 + 0.08 * p) + 0.014 * sin(p * 7 + Float(k)), 0.16 + 0.42 * rise), size: V2(repeating: 0.075 + 0.055 * smooth(0, 0.35, p)),
                        angle: -side * 0.1, color: V4(1, 1, 1, a * smooth(0, 0.14, p) * (1 - smooth(0.68, 1, p))), behind: p < 0.25)
        }
    }
}
