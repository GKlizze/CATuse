import simd

/// What stands and lies about on the cat's floor. There is one of each.
public enum ThingKind: String, CaseIterable, Codable, Sendable {
    case ball, mouse, bowl, box, post, plant

    /// Footprint on the floor and height, in units.
    public var radius: Float { switch self { case .ball: 0.14; case .mouse: 0.15; case .bowl: 0.25; case .box: 0.56; case .post: 0.30; case .plant: 0.19 } }
    public var height: Float { switch self { case .ball: 0.28; case .mouse: 0.17; case .bowl: 0.13; case .box: 0.36; case .post: 1.08; case .plant: 0.80 } }
    /// The cat runs around these and pushes the others along.
    public var isHeavy: Bool { self != .ball && self != .mouse }
}

public struct Thing {
    public let kind: ThingKind
    /// Place on the ground plane, in points, and height above it, in units.
    public var at: V2, y: Float = 0
    /// Units per second along the ground, and upwards.
    public var velocity = V2.zero, rise: Float = 0
    public var turn = identityQuat, heading: Float = 0, spin: Float = 0
    public internal(set) var held = false
    /// Food in the bowl, 0...1.
    public var fill: Float = 1
    /// Seconds the clockwork of the mouse still runs.
    public var wound: Float = 0
    /// How far the plant has tipped, in radians, and which way.
    public var lean = Spring1(), leanTo: Float = 0
    /// Earth on the floor, 0...1.
    public var spilled: Float = 0
    /// A little shudder when something bumps into it.
    public var wobble = Spring1()
    /// Seconds since a hand moved it.
    public var sinceTouched: Float = 999
    var righting = false

    public init(_ kind: ThingKind, at: V2) { self.kind = kind; self.at = at }
    public var isTipped: Bool { lean.x > 0.5 }
    public var speed: Float { simd_length(velocity) }
    /// Whether the picture of the thing changes without anybody touching it.
    public var isMoving: Bool { held || y > 0.001 || speed > 0.005 || wound > 0 || abs(lean.v) > 0.01 || abs(wobble.x) > 0.002 || abs(wobble.v) > 0.05 || (spilled > 0 && !isTipped) || (isTipped && spilled < 1) }
}

/// One screen seen as a floor: a rectangle of the ground plane, in points.
public struct Floor: Equatable {
    public var min, max: V2
    public init(min: V2, max: V2) { self.min = min; self.max = max }
    /// From a rectangle of the screen, y down.
    public init(screen lo: V2, _ hi: V2) { min = V2(lo.x, lo.y / Camera.sinP); max = V2(hi.x, hi.y / Camera.sinP) }

    /// The part where something of this footprint and height is seen whole.
    public func inner(radius r: Float, height h: Float, unit: Float) -> Floor {
        let side = V2(r + 0.06, h * Camera.cosP / Camera.sinP) * unit, a = min + side, b = max - V2(r + 0.06, r + 0.10) * unit
        return Floor(min: simd_min(a, (a + b) / 2), max: simd_max(b, (a + b) / 2))
    }
    public func nearest(_ p: V2) -> V2 { simd_clamp(p, min, max) }
    public var size: V2 { max - min }
}

/// The floor with everything on it, and the simple physics that moves it.
public final class Room {
    /// `hit`: a thing knocks against the floor, a wall or something else, at so many units per second.
    public enum Event { case taken(ThingKind), dropped(ThingKind, thrown: Bool), filled, wound, righted, fell, hit(ThingKind, Float) }

    /// Points per unit.
    public var unit: Float = 72
    public var floors: [Floor] = [] { didSet { if floors != oldValue { settle() } } }
    public private(set) var things: [ThingKind: Thing] = [:]
    /// Loose end of the yarn, starting in the middle of the ball: places on the ground plane, in points, and heights, in units.
    public private(set) var thread: [(at: V2, y: Float)] = []
    /// The same line on the screen, points, y down.
    public var threadOnScreen: [V2] { thread.map { V2($0.at.x, $0.at.y * Camera.sinP - $0.y * Camera.cosP * unit) } }
    /// Trunk and paws of the cat: circles that push small things along.
    public var cat: [(at: V2, radius: Float, velocity: V2)] = []
    public var onEvent: ((Event) -> Void)?
    var rng: Dice

    private struct Hand { var kind: ThingKind, offset: V2, from: V2, moved: Float = 0, velocity = V2.zero }
    private var hand: Hand?
    public var inHand: ThingKind? { hand?.kind }

    public init(seed: UInt64 = .random(in: 1 ... .max)) { rng = Dice(seed) }

    public subscript(_ k: ThingKind) -> Thing? { things[k] }
    public func edit(_ k: ThingKind, _ f: (inout Thing) -> Void) { if var t = things[k] { f(&t); things[k] = t } }

    // MARK: places

    public func floor(at p: V2) -> Floor? { floors.min { simd_distance($0.nearest(p), p) < simd_distance($1.nearest(p), p) } }
    /// The nearest place to `p` where a thing of this size is seen whole.
    public func inside(_ p: V2, radius: Float, height: Float) -> V2 {
        floor(at: p)?.inner(radius: radius, height: height, unit: unit).nearest(p) ?? p
    }
    /// The same for the cat.
    public func forCat(_ p: V2) -> V2 { inside(p, radius: 0.42, height: 0.80) }

    public func put(_ k: ThingKind, at p: V2) {
        var t = Thing(k, at: inside(p, radius: k.radius, height: k.height))
        t.heading = k == .box ? -0.42 : k == .mouse ? -0.9 : 0
        if k == .ball { thread = Array(repeating: (t.at, Room.threadLow), count: Room.threadNodes) }
        things[k] = t
    }
    public func remove(_ k: ThingKind) { if hand?.kind == k { hand = nil }; things[k] = nil; if k == .ball { thread = [] } }

    /// Where a thing goes on a fresh floor: along the lower edge, out of the way.
    public func home(_ k: ThingKind) -> V2 {
        guard let f = floors.first else { return .zero }
        let (x, up): (Float, Float) = switch k { case .bowl: (0.07, 0.3); case .plant: (0.155, 0.9); case .mouse: (0.30, 0.6); case .ball: (0.70, 0.5); case .post: (0.835, 1.0); case .box: (0.93, 0.5) }
        return V2(f.min.x + f.size.x * x, f.max.y - up * unit)
    }
    /// After a change of the screens everything has to be on one of them.
    private func settle() { for k in ThingKind.allCases { edit(k) { $0.at = inside($0.at, radius: k.radius, height: k.height) } } }

    /// What is kept between two runs of the program.
    public struct Saved: Codable, Equatable { public var kind: ThingKind, x, y, fill: Float, tipped: Float? }
    public var saved: [Saved] {
        ThingKind.allCases.compactMap { k in things[k].map { Saved(kind: k, x: $0.at.x, y: $0.at.y, fill: $0.fill, tipped: $0.isTipped ? $0.leanTo : nil) } }
    }
    public func restore(_ list: [Saved]) {
        for s in list where s.x.isFinite && s.y.isFinite {
            put(s.kind, at: V2(s.x, s.y))
            edit(s.kind) { $0.fill = saturate(s.fill); if let t = s.tipped { $0.lean.x = 1.42; $0.leanTo = t; $0.spilled = 1 } }
        }
    }

    // MARK: the hand of the user

    /// Screen place of a thing, points, y down.
    public func screen(_ t: Thing) -> V2 { V2(t.at.x, t.at.y * Camera.sinP - t.y * Camera.cosP * unit) }

    /// The thing under a point of the screen, the one in front first.
    public func hit(_ p: V2) -> ThingKind? {
        things.values.sorted { $0.at.y > $1.at.y }.first { t in
            let q = (p - screen(t)) / unit * V2(1, -1), k = t.kind, r = k.radius, c = Camera.cosP, s = Camera.sinP
            func oval(_ x: Float, _ y: Float, _ a: Float, _ b: Float) -> Bool { let d = (q - V2(x, y)) / V2(a, b); return simd_dot(d, d) < 1 }
            switch k {
            case .ball: return oval(0, r * c, r + 0.03, r + 0.03)
            case .mouse: return oval(0, 0.07, 0.22, 0.14)
            case .bowl: return oval(0, 0.05, r + 0.02, 0.15)
            case .box: return abs(q.x) < 0.62 && q.y > -0.24 && q.y < 0.50
            case .post: return oval(0, 0.02, 0.33, 0.15) || (abs(q.x) < 0.14 && q.y > 0 && q.y < k.height * c + 0.04)
            case .plant:
                if !t.isTipped { return oval(0, 0.12, 0.20, 0.19) || oval(0, 0.48, 0.25, 0.30) }
                let d = forward(t.leanTo), tip = V2(d.x, -d.y * s) * 0.42
                return oval(tip.x, tip.y + 0.12, 0.16 + 0.34 * abs(d.x), 0.18 + 0.12 * abs(d.y))
            }
        }?.kind
    }

    public func grab(_ k: ThingKind, at p: V2) {
        guard let t = things[k] else { return }
        hand = Hand(kind: k, offset: screen(t) - p, from: p)
    }
    public func drag(to p: V2) {
        guard var h = hand, let t = things[h.kind] else { return }
        h.moved = max(h.moved, simd_distance(p, h.from)); hand = h; pointer = p
        if h.moved > 4, !t.held {
            edit(h.kind) { $0.held = true; $0.velocity = .zero; $0.rise = 0; $0.wound = 0; $0.sinceTouched = 0 }
            onEvent?(.taken(h.kind))
        }
    }
    private var pointer = V2.zero

    /// Lets go: throws what was moving, or counts as a click when nothing moved.
    public func letGo() {
        guard let h = hand else { return }
        hand = nil
        guard things[h.kind]?.held == true else { tap(h.kind); return }
        edit(h.kind) {
            $0.held = false; $0.sinceTouched = 0
            let v = h.velocity, m = simd_length(v), most: Float = $0.kind.isHeavy ? 0 : 11
            $0.velocity = m > 0.3 ? v / m * min(m, most) : .zero
        }
        let v = things[h.kind]?.speed ?? 0
        onEvent?(.dropped(h.kind, thrown: v > 1.2))
    }

    /// A click fills the bowl, winds the mouse up, kicks the ball and puts the plant back on its foot.
    public func tap(_ k: ThingKind) {
        guard let t = things[k] else { return }
        edit(k) { $0.sinceTouched = 0; $0.wobble.v += 1.2 }
        switch k {
        case .bowl: edit(k) { $0.fill = 1 }; onEvent?(.filled)
        case .mouse: wind(4.5); onEvent?(.wound)
        case .ball: let a = rng.float(-1.2, 1.2) + (t.at.x > (floor(at: t.at).map { ($0.min.x + $0.max.x) / 2 } ?? t.at.x) ? -.pi / 2 : .pi / 2)
            kick(k, forward(a) * rng.float(3.5, 5.5)); onEvent?(.dropped(k, thrown: true))
        case .plant: if t.isTipped { edit(k) { $0.righting = true }; onEvent?(.righted) } else { onEvent?(.hit(k, 1)) }
        case .box, .post: onEvent?(.hit(k, 1.6))
        }
    }

    // MARK: what the cat does to them

    public func kick(_ k: ThingKind, _ v: V2) {
        edit(k) {
            guard !$0.held else { return }
            $0.velocity = v
            if k == .ball { $0.rise = simd_length(v) * 0.22 } else if k == .mouse { $0.rise = 1.1; $0.spin = simd_length(v) * 2.2 }
        }
        onEvent?(.hit(k, simd_length(v) * 0.5))
    }
    /// Starts the clockwork.
    public func wind(_ seconds: Float) { edit(.mouse) { guard !$0.held else { return }; $0.wound = seconds; $0.spin = 0 } }
    /// Bumps against the plant from the side `from`; about 2.4 is enough to throw it over.
    public func push(_ force: Float, from p: V2) {
        edit(.plant) {
            guard !$0.held, !$0.isTipped else { return }
            let d = $0.at - p
            if abs($0.lean.x) < 0.05 { $0.leanTo = atan2(d.x, d.y) }
            $0.lean.v += force; $0.righting = false
        }
    }
    public func eat(_ amount: Float) { edit(.bowl) { $0.fill = max(0, $0.fill - amount); if $0.wobble.v == 0 { $0.wobble.v = 0.3 } } }
    public func bump(_ k: ThingKind, _ v: Float) { edit(k) { $0.wobble.v += v } }

    // MARK: physics

    private var fell = false, hits: [(ThingKind, Float)] = []
    static let threadNodes = 16, threadStep: Float = 0.11, threadLow: Float = 0.02
    private static let gravity: Float = 17

    public func update(_ dt: Float) {
        if let h = hand, things[h.kind]?.held == true { carry(h, dt) }
        for k in ThingKind.allCases { if var t = things[k] { if !t.held { move(&t, dt) }; t.sinceTouched += dt; things[k] = t } }
        keepApart(dt)
        pullThread(dt)
        if fell { fell = false; onEvent?(.fell) }
        let all = hits; hits.removeAll(keepingCapacity: true)
        for (k, v) in all { onEvent?(.hit(k, v)) }
    }

    private func carry(_ h: Hand, _ dt: Float) {
        var t = things[h.kind]!
        let was = t.at
        t.y += (0.24 - t.y) * (1 - exp(-dt * 14))
        let s = pointer + h.offset
        t.at = inside(V2(s.x, (s.y + t.y * Camera.cosP * unit) / Camera.sinP), radius: t.kind.radius, height: t.kind.height)
        let v = (t.at - was) / (unit * dt)
        hand!.velocity += (v - h.velocity) * (1 - exp(-dt * 22))
        t.wobble.wobble(clamp(-hand!.velocity.x * 0.03, -0.35, 0.35), frequency: 2.2, damping: 0.4, dt: dt)
        t.lean.x *= exp(-dt * 12); t.lean.v = 0; t.spilled = 0; t.sinceTouched = 0
        roll(&t, v * 0.35, dt)
        things[h.kind] = t
    }

    private func roll(_ t: inout Thing, _ v: V2, _ dt: Float) {
        let m = simd_length(v)
        guard t.kind == .ball, m > 1e-3 else { return }
        t.turn = simd_normalize(Quat(angle: m * dt / t.kind.radius, axis: V3(v.y, 0, -v.x) / m) * t.turn)
    }

    private func move(_ t: inout Thing, _ dt: Float) {
        // up and down
        if t.y > 0 || t.rise > 0 {
            t.rise -= Room.gravity * dt; t.y += t.rise * dt
            if t.y <= 0 {
                t.y = 0; hits.append((t.kind, -t.rise))
                let back = -t.rise * (t.kind == .ball ? 0.52 : t.kind == .mouse ? 0.25 : 0.12)
                if t.kind.isHeavy { t.wobble.v += min(-t.rise * 0.25, 0.9) }
                t.rise = back > 0.35 ? back : 0
            }
        }
        // along the floor
        if t.kind == .mouse, t.wound > 0, t.y == 0 {
            t.wound -= dt
            let phase = t.wound * 5
            t.heading += (sin(phase) * 2.6 + sin(phase * 0.37 + 1) * 1.9) * dt
            if let f = floor(at: t.at)?.inner(radius: t.kind.radius + 0.25, height: 0.2, unit: unit) {
                let off = f.nearest(t.at) - t.at                                   // steers away from the walls
                if simd_length(off) > 1 { t.heading += clamp(wrapAngle(atan2(off.x, off.y) - t.heading), -1, 1) * dt * 9 }
            }
            let v = forward(t.heading) * 2.7 * smooth(0, 0.7, t.wound)
            t.velocity += (v - t.velocity) * (1 - exp(-dt * 9))
        } else if t.speed > 0 {
            let drag: Float = t.kind == .ball ? 0.55 : 1.4, grip: Float = t.kind == .ball ? 0.55 : 5, m = t.speed
            if t.y == 0 { t.velocity *= max(0, m - (drag * m + grip) * dt) / m }
            if t.speed < 0.02 { t.velocity = .zero }
        }
        if t.wound < 0 { t.wound = 0 }
        if t.spin != 0 { t.heading += t.spin * dt; t.spin *= exp(-dt * 3.5); if abs(t.spin) < 0.1 { t.spin = 0 } }
        t.at += t.velocity * unit * dt
        roll(&t, t.velocity, dt)
        let q = inside(t.at, radius: t.kind.radius, height: min(t.kind.height, 0.4))
        if q != t.at {
            let n = t.at - q
            let hard = max(n.x * t.velocity.x > 0 ? abs(t.velocity.x) : 0, n.y * t.velocity.y > 0 ? abs(t.velocity.y) : 0)
            if hard > 0.6 { hits.append((t.kind, hard)) }
            if n.x * t.velocity.x > 0 { t.velocity.x *= -0.62 }
            if n.y * t.velocity.y > 0 { t.velocity.y *= -0.62 }
            t.at = q
        }
        t.wobble.wobble(0, frequency: 5, damping: 0.16, dt: dt)
        if abs(t.wobble.x) < 0.001, abs(t.wobble.v) < 0.02 { t.wobble = Spring1() }
        if t.kind == .plant { tip(&t, dt) }
    }

    /// The plant rocks on the edge of its pot; past the balance it falls and spills some earth.
    private func tip(_ t: inout Thing, _ dt: Float) {
        let flat: Float = 1.42, edge: Float = 0.36
        if t.righting {
            t.lean.update(0, halflife: 0.09, dt: dt)
            t.spilled = max(0, t.spilled - dt * 3)
            if t.lean.x < 0.01, t.spilled == 0 { t.lean = Spring1(); t.righting = false; t.wobble.v += 0.6; hits.append((t.kind, 1.5)) }
            return
        }
        guard t.lean.x != 0 || t.lean.v != 0 else { return }
        let was = t.lean.x
        t.lean.v += (t.lean.x < edge ? -7.5 * smooth(0, 0.03, t.lean.x) : 9 * min((t.lean.x - edge) * 4, 1)) * dt
        t.lean.x += t.lean.v * dt
        if t.lean.x < 0 { t.lean.x = 0; hits.append((t.kind, -t.lean.v * 1.5)); t.lean.v *= -0.35; if abs(t.lean.v) < 0.25 { t.lean.v = 0 } }
        if t.lean.x > flat { t.lean.x = flat; t.lean.v *= -0.22; if abs(t.lean.v) < 0.5 { t.lean.v = 0 } }
        if t.lean.x > 1.2 { t.spilled = min(1, t.spilled + dt * 4) }
        if was <= 1.2, t.lean.x > 1.2, t.spilled < 0.3 { fell = true }
    }

    /// Nothing stands inside anything else: small things bounce off heavy ones and off the cat.
    private func keepApart(_ dt: Float) {
        let list = ThingKind.allCases.filter { things[$0] != nil }
        for (i, a) in list.enumerated() {
            for b in list.dropFirst(i + 1) {
                let p = things[a]!, q = things[b]!
                guard !p.held, !q.held, min(p.y, q.y) < 0.2, max(p.y, q.y) < 0.36 else { continue }
                let d = q.at - p.at, m = max(simd_length(d) / unit, 1e-3), gap = a.radius + b.radius - m
                guard gap > 0 else { continue }
                let n = simd_length(d) < 1e-3 ? V2(1, 0) : d / (m * unit)
                let share: Float = a.isHeavy == b.isHeavy ? 0.5 : a.isHeavy ? 0 : 1     // what part of the way `a` gives
                let step = min(gap, (a.isHeavy && b.isHeavy ? 1.2 : 6) * dt) * unit
                edit(a) { $0.at -= n * step * share; bounce(&$0, -n) }
                edit(b) { $0.at += n * step * (1 - share); bounce(&$0, n) }
                if a.isHeavy != b.isHeavy {
                    let hard = max(-simd_dot(p.velocity, -n), -simd_dot(q.velocity, n))
                    if hard > 0.9 { hits.append((a.isHeavy ? b : a, hard)) }
                    if hard > 1.5 { let big = a.isHeavy ? a : b, small = a.isHeavy ? q : p; if big == .plant { push(hard * 0.42, from: small.at) } else { bump(big, hard * 0.15) } }
                }
            }
        }
        for k in list where !k.isHeavy {
            for c in cat {
                let t = things[k]!, d = t.at - c.at, m = simd_length(d) / unit
                guard !t.held, t.y < 0.3, m < c.radius + k.radius else { continue }
                let n = m < 1e-3 ? V2(0, 1) : d / (m * unit), closing = simd_dot(c.velocity - t.velocity, n)
                edit(k) { $0.at += n * min(c.radius + k.radius - m, 5 * dt) * unit; if closing > 0 { $0.velocity += n * closing * 1.15 } }
            }
        }
    }
    private func bounce(_ t: inout Thing, _ n: V2) {
        let into = simd_dot(t.velocity, n)
        if into < 0, !t.kind.isHeavy { t.velocity -= n * into * 1.55 }
    }

    /// The loose end hangs from the ball when that is in the air, and trails after it on the floor.
    private func pullThread(_ dt: Float) {
        guard let b = things[.ball] else { return }
        if thread.count != Room.threadNodes { thread = Array(repeating: (b.at, Room.threadLow), count: Room.threadNodes) }
        thread[0] = (b.at, b.y + ThingKind.ball.radius)
        for i in 1..<thread.count {
            var (p, y) = thread[i]; let up = thread[i - 1]
            y = max(Room.threadLow, y - 3.5 * dt)
            let d = V3((p.x - up.at.x) / unit, y - up.y, (p.y - up.at.y) / unit), m = simd_length(d)
            if m > Room.threadStep { let q = d * (Room.threadStep / m); p = up.at + V2(q.x, q.z) * unit; y = max(Room.threadLow, up.y + q.y) }
            thread[i] = (p, y)
        }
    }

    // MARK: ways

    /// Next point on the way from `a` to `b` around the heavy things, except those the cat is after. `keep`: the cat's own width.
    public func way(from a: V2, to b: V2, ignoring: Set<ThingKind> = [], keep: Float = 0.26) -> V2 {
        let d = b - a, len = simd_length(d)
        guard len > 1 else { return b }
        let u = d / len
        var first: (t: Float, p: V2)?
        for t in things.values where t.kind.isHeavy && !ignoring.contains(t.kind) && !t.held {
            let r = (t.kind.radius + keep) * unit, to = t.at - a, along = simd_dot(to, u)
            guard along > 0, along < len, simd_length(to) > 1 else { continue }
            let side = V2(-u.y, u.x), off = simd_dot(to, side)
            guard abs(off) < r, simd_distance(t.at, b) > r * 0.8, along < first?.t ?? .infinity else { continue }
            // past it on the nearer side; at a wall, on the other one
            var k: Float = off > 0 ? -1 : 1
            func spot(_ k: Float) -> V2 { t.at + side * k * (r + 0.10 * unit) }
            if simd_distance(forCat(spot(k)), spot(k)) > 0.2 * unit { k = -k }
            first = (along, spot(k))
        }
        return first.map { forCat($0.p) } ?? b
    }
}

/// Repeatable chance.
public struct Dice: RandomNumberGenerator {
    private var s: UInt64
    public init(_ seed: UInt64) { s = seed &+ 0x9E37_79B9_7F4A_7C15 }
    public mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    public mutating func float(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &self) }
    public mutating func chance(_ p: Float) -> Bool { float(0, 1) < p }
}
