import simd

/// Takes the cat somewhere on its own feet: turns in curves, speeds up, brakes and stops where it should.
/// The same steps, taken in advance, tell Motion Matching where the cat is about to be.
public struct Walker {
    /// Place on the ground plane, in points.
    public var at: V2
    /// Direction of travel; the cat always looks where it goes.
    public var course: Float
    /// Units per second.
    public private(set) var speed: Float = 0
    public private(set) var turning: Float = 0
    /// Where to go, in points. nil: stand.
    public var goal: V2?
    /// Which way to look after arriving.
    public var facing: Float?
    /// Speed on open ground, units per second.
    public var pace: Float = 1

    public static let walk: Float = 1.0, brisk: Float = 1.7, trot: Float = 3.0, gallop: Float = 5.2, sprint: Float = 9.5

    public init(at: V2, course: Float) { self.at = at; self.course = course }

    /// Units left to the goal.
    public func distance(_ unit: Float) -> Float { goal.map { simd_distance($0, at) / unit } ?? 0 }
    public func arrived(_ unit: Float, within d: Float = 0.05) -> Bool {
        distance(unit) < d && speed < 0.25 && (facing.map { abs(wrapAngle($0 - course)) < 0.12 } ?? true)
    }
    public mutating func halt() { goal = nil; facing = nil }
    /// Stops at once; for a cat that sits, leaps or hangs in the air.
    public mutating func freeze() { halt(); speed = 0; turning = 0 }

    /// Slides to a stop while something else than walking goes on.
    public mutating func coast(_ dt: Float, unit: Float) {
        halt(); at += forward(course) * speed * unit * dt
        speed *= exp(-dt * 16); turning *= exp(-dt * 20); course = wrapAngle(course + turning * dt)
        if speed < 0.01 { speed = 0 }
    }

    public mutating func step(_ dt: Float, unit: Float) {
        let to = goal.map { ($0 - at) / unit } ?? .zero, far = simd_length(to), most = 3.4 + 0.75 * speed
        let near = far < 0.045, aim = near ? facing ?? course : atan2(to.x, to.y), err = wrapAngle(aim - course)
        // the turn swells and dies away instead of starting at full rate
        var t = Spring1(-err, turning).predict(0, halflife: 0.075, dt: dt)
        t.v = clamp(t.v, -most, most)
        turning += clamp(t.v - turning, -40 * dt, 40 * dt)
        course = wrapAngle(course + turning * dt)

        var want: Float = 0
        if !near {
            let brake = 5 + pace
            want = min(pace, (2 * brake * max(far - 0.02, 0)).squareRoot())
            want *= 1 - 0.9 * smooth(0.45, 1.5, abs(err))                                  // turn first, then go
            want = min(want, most * far / (2 * sin(min(abs(err), .pi / 2)) + 0.05))        // never circle around the goal
        }
        speed += clamp(want - speed, -(12 + 2 * speed) * dt, (4 + 2.2 * pace) * dt)
        if speed < 0.01, near { speed = 0 }
        at += forward(course) * speed * unit * dt
        if near, let g = goal { at += (g - at) * (1 - exp(-dt * 6)) }                      // the last finger's breadth
    }

    /// Places and directions `horizon` seconds from now, seen from the cat.
    public func ahead(_ horizon: [Float], unit: Float) -> [TrajectoryPoint] {
        var w = self, t: Float = 0
        let c = cos(course), s = sin(course), h: Float = 1 / 60
        return horizon.map { end in
            while t < end - 1e-4 { w.step(min(h, end - t), unit: unit); t += h }
            let d = (w.at - at) / unit
            return TrajectoryPoint(position: V2(d.x * c - d.y * s, d.x * s + d.y * c), facing: forward(w.course - course))
        }
    }
}
