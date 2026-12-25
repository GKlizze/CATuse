import simd

/// Tells a gentle wiggle of the pointer from a hard shake.
public struct ShakeDetector {
    public enum Shake { case gentle, hard }
    private var turns: [(time: Double, travel: Float)] = []
    private var anchor = V2.zero, last = V2.zero, direction = V2.zero
    private var started = false, reported = false
    public private(set) var isShaking = false

    public init() {}

    /// Returns a shake once per gesture: a hard one at once, a gentle one when the wiggle ends.
    public mutating func update(pointer: V2, time: Double) -> Shake? {
        defer { last = pointer }
        guard started else { started = true; anchor = pointer; return nil }
        let step = pointer - last
        if simd_length(step) > 0.5 {
            if simd_dot(step, direction) < 0 {
                let travel = simd_distance(last, anchor)
                if travel > 28 { turns.append((time, travel)) }
                anchor = last; direction = simd_normalize(step)
            } else {
                direction = simd_normalize(direction * 0.8 + simd_normalize(step) * 0.2 + V2(1e-5, 0))
            }
        }
        turns.removeAll { time - $0.time > 1.0 }
        let quiet = turns.last.map { time - $0.time > 0.22 } ?? true
        if turns.count >= 4 { isShaking = true }
        if isShaking, !reported, turns.count >= 6, let f = turns.first {
            let pace = turns.reduce(0) { $0 + $1.travel } / Float(max(turns.last!.time - f.time, 0.05))
            if pace > 1400 { reported = true; return .hard }
        }
        if isShaking, quiet {
            isShaking = false; turns.removeAll()
            let was = reported; reported = false
            return was ? nil : .gentle
        }
        return nil
    }
}
