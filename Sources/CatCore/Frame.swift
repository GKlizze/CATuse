import simd

public enum Coat: Int, CaseIterable, Sendable { case black, orange }
public enum Eyes: Int, Sendable { case open, asleep, happy, dizzy, focused }
public enum MouseButton: Sendable { case left, right, middle }

/// A flat mark drawn with the cat. Coordinates are cat units on screen: x right, y up, origin at the root.
public struct Mark {
    public enum Shape: Equatable, Sendable {
        case capsule(to: V2)                 // from `at` to `to`; size.x is the thickness
        case ellipse(ring: Float)            // size = radii, ring = 0 filled, else line width
        case heart, star, letterZ, meow(loud: Bool)
    }
    public var shape: Shape
    public var at: V2
    public var size: V2
    public var angle: Float = 0
    public var color: SIMD4<Float>
    public var behind = false

    public init(_ shape: Shape, at: V2, size: V2, angle: Float = 0, color: SIMD4<Float>, behind: Bool = false) {
        self.shape = shape; self.at = at; self.size = size; self.angle = angle; self.color = color; self.behind = behind
    }
}

/// Everything the renderer needs for one picture of the cat.
public struct CatFrame {
    public var skin: [DualQuat] = []
    public var world = WorldPose(rot: [], pos: [])
    public var eyes: Eyes = .open
    public var eyeOpen: Float = 1
    public var mouth: Float = 0
    public var time: Float = 0
    public var marks: [Mark] = []
    /// Opacity of the dot that stands for the real pointer while the cat is catching up.
    public var dot: Float = 0
    /// How strongly the body is pulled onto a ball, for rolling.
    public var ball: Float = 0
    public static let ballRadius: Float = 0.33, fullBall: Float = 0.80
    /// Strength of the strokes on the forehead of the orange coat; the loading ring takes their place.
    public var brow: Float = 1
    public init() {}
}

extension Rig {
    /// The cushion of a sitting cat. While all four feet stand in one row, close together and on the floor,
    /// their flesh is pulled into one flat base from `a` to `b`, bowed by `bend` in the middle; `amount` says how far (0 for every other pose).
    public func seat(_ w: WorldPose) -> (a: V3, b: V3, bend: V3, amount: Float) {
        let p = legs.map { w.pos[$0.foot] + w.rot[$0.foot].act(V3(0, 0, $0.isFront ? 0.020 : 0.038)) }
        let lift = zip(legs, p).map { $1.y - rest[$0.foot].y }.max()!
        var a = 0, b = 1, far: Float = 0
        for i in 0..<4 { for j in (i + 1)..<4 where simd_distance(p[i], p[j]) > far { (a, b, far) = (i, j, simd_distance(p[i], p[j])) } }
        let along = (p[b] - p[a]) / max(far, 1e-4)
        var off: Float = 0, bend = V3.zero, weight: Float = 1e-4
        for q in p {
            let t = simd_dot(q - p[a], along), away = q - p[a] - along * t, s = 4 * t / max(far, 1e-4) * (1 - t / max(far, 1e-4))
            off = max(off, simd_length(away)); bend += V3(away.x, 0, away.z) * s; weight += s * s
        }
        let row = p.map { simd_dot($0 - p[a], along) }.sorted(), gap = zip(row.dropFirst(), row).map { $0 - $1 }.max()!
        let amount = (1 - smooth(0.13, 0.16, gap)) * (1 - smooth(0.075, 0.115, off)) * (1 - smooth(0.36, 0.46, far)) * (1 - smooth(0.01, 0.06, lift))
        return (V3(p[a].x, 0, p[a].z), V3(p[b].x, 0, p[b].z), bend / weight, amount)
    }
}

public enum Camera {
    /// Measured from the turntable ellipse in the reference video.
    public static let pitch: Float = 21.4 * .pi / 180
    public static let sinP = sin(pitch), cosP = cos(pitch)
    /// Model space to screen units (x right, y up).
    public static func project(_ p: V3) -> V2 { V2(p.x, p.y * cosP - p.z * sinP) }
}

public enum Ink {
    public static let gold = SIMD4<Float>(0.898, 0.659, 0.180, 1)
    public static let grey = SIMD4<Float>(0.45, 0.45, 0.45, 1)
    public static let dark = SIMD4<Float>(0.13, 0.13, 0.13, 1)
    public static let white = SIMD4<Float>(0.97, 0.97, 0.97, 1)
}

extension SIMD4 where Scalar == Float {
    func alpha(_ a: Float) -> SIMD4<Float> { SIMD4(x, y, z, w * a) }
}
