import simd

public typealias V2 = SIMD2<Float>
public typealias V3 = SIMD3<Float>
public typealias Quat = simd_quatf

public let identityQuat = Quat(ix: 0, iy: 0, iz: 0, r: 1)

@inlinable public func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float { min(max(x, lo), hi) }
@inlinable public func saturate(_ x: Float) -> Float { min(max(x, 0), 1) }
@inlinable public func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inlinable public func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = saturate((x - a) / (b - a)); return t * t * (3 - 2 * t)
}
@inlinable public func wrapAngle(_ a: Float) -> Float {
    var r = a.truncatingRemainder(dividingBy: 2 * .pi)
    if r > .pi { r -= 2 * .pi } else if r < -.pi { r += 2 * .pi }
    return r
}

/// Heading 0 faces the viewer (+z); positive turns towards the cat's left (+x).
@inlinable public func yawQuat(_ a: Float) -> Quat { Quat(angle: a, axis: V3(0, 1, 0)) }
@inlinable public func forward(_ heading: Float) -> V2 { V2(sin(heading), cos(heading)) }

/// Normalised lerp along the shorter arc.
@inlinable public func nlerp(_ a: Quat, _ b: Quat, _ t: Float) -> Quat {
    let bv = simd_dot(a.vector, b.vector) < 0 ? -b.vector : b.vector
    return Quat(vector: simd_normalize(a.vector + (bv - a.vector) * t))
}

@inlinable public func toScaledAxis(_ q: Quat) -> V3 {
    let v = q.real < 0 ? -q.vector : q.vector
    let im = V3(v.x, v.y, v.z)
    let n = simd_length(im)
    return n < 1e-6 ? 2 * im : im / n * 2 * atan2(n, v.w)
}

@inlinable public func fromScaledAxis(_ v: V3) -> Quat {
    let a = simd_length(v)
    return a < 1e-6 ? identityQuat : Quat(angle: a, axis: v / a)
}

/// Shortest rotation taking unit vector a to unit vector b.
public func arc(_ a: V3, _ b: V3) -> Quat {
    let d = simd_dot(a, b)
    if d > 0.99999 { return identityQuat }
    if d < -0.99999 { return Quat(angle: .pi, axis: abs(a.x) < 0.9 ? simd_normalize(simd_cross(a, V3(1, 0, 0))) : V3(0, 1, 0)) }
    return Quat(vector: simd_normalize(SIMD4<Float>(simd_cross(a, b), 1 + d)))
}

@inlinable public func dampingFor(halflife: Float) -> Float { 2 * 0.6931472 / max(halflife, 1e-5) }

/// Critically damped spring, exact for any time step.
public struct Spring<T: SIMD> where T.Scalar == Float {
    public var x: T, v: T
    public init(_ x: T, _ v: T = .zero) { self.x = x; self.v = v }

    public func predict(_ goal: T, halflife: Float, dt: Float) -> Spring {
        let y = dampingFor(halflife: halflife)
        let j0 = x - goal, j1 = v + j0 * y, e = exp(-y * dt)
        return Spring(goal + (j0 + j1 * dt) * e, (v - j1 * y * dt) * e)
    }
    public mutating func update(_ goal: T, halflife: Float, dt: Float) { self = predict(goal, halflife: halflife, dt: dt) }

    /// Where the spring will be if the goal keeps moving at `velocity`: it settles into a constant lag behind it.
    public func predict(_ goal: T, movingAt velocity: T, halflife: Float, dt: Float) -> Spring {
        let behind = goal - velocity * (2 / dampingFor(halflife: halflife))
        let s = Spring(x - behind, v - velocity).predict(.zero, halflife: halflife, dt: dt)
        return Spring(behind + velocity * dt + s.x, velocity + s.v)
    }
}

public struct Spring1 {
    public var x: Float, v: Float
    public init(_ x: Float = 0, _ v: Float = 0) { self.x = x; self.v = v }
    public func predict(_ goal: Float, halflife: Float, dt: Float) -> Spring1 {
        let y = dampingFor(halflife: halflife)
        let j0 = x - goal, j1 = v + j0 * y, e = exp(-y * dt)
        return Spring1(goal + (j0 + j1 * dt) * e, (v - j1 * y * dt) * e)
    }
    public mutating func update(_ goal: Float, halflife: Float, dt: Float) { self = predict(goal, halflife: halflife, dt: dt) }
    /// Under-damped version for wobbly secondary motion.
    public mutating func wobble(_ goal: Float, frequency: Float, damping: Float, dt: Float) {
        let w = 2 * Float.pi * frequency, steps = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Float(steps)
        for _ in 0..<steps { v += (w * w * (goal - x) - 2 * damping * w * v) * h; x += v * h }
    }
}
