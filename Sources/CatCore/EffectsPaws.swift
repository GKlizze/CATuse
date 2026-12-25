import simd

extension Effects {
    static func pawFace(_ clip: String, _ t: Float) -> Face? { nil }

    static func pawMarks(_ clip: String, _ t: Float, _ heading: Float) -> [Mark] {
        guard let hit = hit(clip) else { return [] }
        return slap(age: t - hit, at: forward(heading) * reach, heading: heading, wide: clip == "BothPaws")
    }

    /// Clip time at which the paw touches the floor; HIT in Art/anim/paws.py.
    public static func hit(_ clip: String) -> Float? {
        switch clip {
        case "LeftPaw", "RightPaw": 0.25
        case "BothPaws": 0.30
        default: nil
        }
    }

    /// Distance from the root to the point struck by a paw; REACH in Art/anim/paws.py.
    public static let reach: Float = 0.50

    /// Five dashes fanning out from the strike point and a soft disc spreading on the floor.
    /// Sizes and times are measured from the video; two paws throw the dashes further.
    public static func slap(age: Float, at ground: V2, heading: Float, wide: Bool = false) -> [Mark] {
        guard age >= 0, age < 0.5 else { return [] }
        var out: [Mark] = []
        let o = V3(ground.x, 0, ground.y), c = Camera.project(o)
        let r = 0.10 + 0.32 * (1 - exp(-age / 0.07)), fade = 1 - smooth(0.12, 0.5, age)
        for (r, color) in [(r + 0.025, Ink.white.alpha(0.25 * fade)), (r, V4(0, 0, 0, 0.065 * fade))] {
            out.append(Mark(.ellipse(ring: 0), at: c, size: V2(r, r * Camera.sinP), color: color, behind: true))
        }
        if age < 0.18 {
            let a = 1 - smooth(0.07, 0.18, age), inner = (wide ? 0.22 : 0.135) + 0.05 * smooth(0, 0.09, age), outer: Float = wide ? 0.34 : 0.26
            for (width, ink) in [(Float(0.046), Ink.white), (0.024, Ink.dark)] {
                for k in -2...2 {
                    let g = heading + Float(k) * 0.62, d = V3(sin(g), 0, cos(g)), outer = outer - (abs(k) == 1 ? 0.03 : 0)
                    out.append(Mark(.capsule(to: Camera.project(o + d * outer)), at: Camera.project(o + d * inner), size: V2(width, 0),
                                    color: ink.alpha(a), behind: d.z < -0.01))     // the cat hides what lies beyond its paw
                }
            }
        }
        return out
    }
}
