import simd

/// The living cat: follows the pointer, picks motion, reacts to input.
///
/// The root moves on the ground plane, measured in points: x to the right, y towards the
/// viewer. A screen offset (dx, dy) is the ground offset (dx, dy / sin(pitch)).
public final class CatSim {
    public enum Mode: Equatable { case motion, action(String), rest(String), drag, roll }

    public struct Input {
        public var pointer: V2            // screen points, y down
        public var overMenu = false
        public var loading = false
        public init(pointer: V2, overMenu: Bool = false, loading: Bool = false) {
            self.pointer = pointer; self.overMenu = overMenu; self.loading = loading
        }
    }

    // life of its own
    /// Carries the cat about while it lives its own life; nil while the cat is the pointer.
    public var walker: Walker?
    /// What the free cat looks at: a place on the ground plane, in points, and a height in units.
    public var gaze: (at: V2, y: Float)?
    /// 1 while it is being stroked, 1 while it creeps close to the floor.
    public var love: Float = 0, low: Float = 0
    /// Height of what it stands on.
    public var perch: Float = 0
    /// The box it sits in: its middle on the ground plane, in points, its heading and its height above the floor, in units.
    public var crate: (at: V2, heading: Float, y: Float)?
    private var snug = V3.zero
    /// Some points of the skin, without the tail: enough to know where the body ends.
    private let feelers: [(i: Int, paw: Bool)]
    /// Clip, place on the ground plane and force whenever a paw comes down.
    public var onStrike: ((String, V2, Float) -> Void)?
    /// Called with everything the cat lets hear.
    public var onNoise: ((Cue) -> Void)?
    private var heardTo: Float = 0, treading = SIMD4<UInt8>(repeating: 1)
    public private(set) var held = false
    private var flight: (from: V2, to: V2, low: Float, high: Float, top: Float, off: Float, land: Float)?
    private var shape: [(at: V2, r: Float)] = []
    private var hits = 0, above: Float = 0, rise: Float = 0, dip = Spring1(), warm = Spring1(), swing = Spring1()

    // settings
    public var size: Float = 72           // points per unit: the height of the ear tips
    public var alwaysShowDot = false
    public var sitAfter: Float = 6, sleepAfter: Float = 16

    public let asset: CatAsset
    public let db: MotionDatabase
    public private(set) var mode: Mode = .motion
    public private(set) var unit: Float = 72
    public private(set) var searches = 0

    private var root = Spring<V2>(.zero), heading = Spring1(-.pi / 4)
    private var headingGoal: Float = -.pi / 4
    private var unitSpring = Spring1(72)
    private var placed = false
    private var clock: Float = 0, clipTime: Float = 0, still: Float = 0
    private var frame = 0, fraction: Float = 0, sinceSearch: Float = 1
    private var inert: Inertializer
    private var pointer = V2.zero, ground = V2.zero
    private var pressed: MouseButton?, pressPoint = V2.zero
    private var struck = false, loud = true
    private var slaps: [(at: V2, heading: Float, born: Float, wide: Bool)] = []
    private var shake = ShakeDetector()
    private var rollPhase: Float = 0, rollSpeed: Float = 0, sinceScroll: Float = 9, scrolled: Float = 0
    private var dragPhase: Float = 0
    private var dot = Spring1()
    private var feet: [(lock: V2?, offset: Spring<V3>)] = Array(repeating: (nil, Spring(.zero)), count: 4)
    private var tailP: [V3] = [], tailV: [V3] = []
    private var ear = [Spring1(), Spring1()], look = Spring<V2>(.zero), glance = V2.zero
    private var nextGlance: Float = 2, nextBlink: Float = 2, blinkAt: Float = -1, nextTwitch: Float = 3
    private var lastVelocity = V2.zero
    private var sprinting = false, demand: Float = 0      // units per second the pointer asks for over the next strides
    private var pin = Spring1()                           // 1: ears flat, eyes narrowed, tail low
    private var rng = SystemRandomNumberGenerator()
    private let neckTree: [Int], headTree: [Int]

    /// Distance from the root to the point under the paws, in units.
    static let reach = Effects.reach

    public init(asset: CatAsset) {
        self.asset = asset
        db = MotionDatabase(rig: asset.rig, clips: asset.motions)
        inert = Inertializer(count: asset.rig.count)
        let r = asset.rig
        func tree(_ top: Int) -> [Int] {
            var s: Set<Int> = [top], out = [top]
            for i in r.names.indices where r.parents[i] >= 0 && s.contains(r.parents[i]) { s.insert(i); out.append(i) }
            return out
        }
        neckTree = tree(r.neck); headTree = tree(r.head)
        let tail = Set(r.tail.dropFirst()), m = asset.mesh
        var points: [(i: Int, paw: Bool)] = []
        for i in stride(from: 0, to: m.positions.count, by: max(1, m.positions.count / 700)) {
            var most = 0, loose: Float = 0
            for k in 0..<4 {
                let share = m.weights[i][k]
                if tail.contains(Int(m.joints[i][k])) { loose += share }
                if share > m.weights[i][most] { most = k }
            }
            let name = r.names[Int(m.joints[i][most])]
            if loose < 0.5 { points.append((i, name.hasPrefix("front") || name.hasPrefix("hind"))) }
        }
        feelers = points
        if let i = asset.motions.firstIndex(where: { $0.name == "mm_idle" }) { frame = db.ranges[i].start }
    }

    // MARK: events

    public func press(_ b: MouseButton) {
        pressed = b; pressPoint = pointer; struck = false; still = 0
        let name = b == .left ? "LeftPaw" : b == .right ? "RightPaw" : "BothPaws"
        enter(.action(name), halflife: 0.035)
    }

    public func release() {
        pressed = nil
        if mode == .drag { enter(.motion, halflife: 0.07) }
    }

    /// Positive `delta` rolls towards the viewer.
    public func scroll(_ delta: Float) {
        still = 0; sinceScroll = 0; scrolled += abs(delta)
        if mode == .drag || pressed != nil { return }
        if mode != .roll {
            guard scrolled > 8 else { return }
            rollPhase = 0; rollSpeed = 0
            enter(.roll, halflife: 0.06)
        }
        rollSpeed += clamp(delta, -60, 60) * 0.045
    }

    public func volumeChanged(to level: Float) {
        still = 0; loud = level > 0.55
        if mode == .action("Meow"), clipTime > 0.3, clipTime < 1.4 { clipTime = 0.32; heardTo = clipTime; make(loud ? .meow : .mew); return }
        if pressed == nil { enter(.action("Meow"), halflife: 0.06) }
    }

    /// Plays any clip by name; used by tests and the menu.
    public func perform(_ name: String) { still = 0; enter(.action(name), halflife: 0.07) }
    public func meow(loud l: Bool) { loud = l; perform("Meow") }
    /// Lets something be heard where the cat is.
    func make(_ n: Noise, _ gain: Float = 1) { onNoise?(Cue(n, gain, at: screenRoot)) }

    // MARK: update

    /// Ground-plane position of the root converted to screen points, y down.
    public var screenRoot: V2 { V2(root.x.x, root.x.y * Camera.sinP) }
    public var headingAngle: Float { heading.x }
    public var speed: Float { simd_length(root.v) / unit }
    /// Root on the ground plane, in points.
    public var groundRoot: V2 { root.x }
    /// Speed of the clip that Motion Matching is playing, in units per second.
    public var gaitSpeed: Float { db.speed[frame] }
    /// Name of that clip.
    public var gait: String { db.clips[db.range(of: frame).clip].name }
    /// Which feet are held on the ground right now.
    public var planted: [Bool] { feet.map { $0.lock != nil } }

    public func update(dt rawDt: Float, input: Input, time: Double) -> CatFrame {
        let dt = clamp(rawDt, 1e-4, 0.05)
        clock += dt; clipTime += dt * rate; sinceSearch += dt; sinceScroll += dt
        unitSpring.update(size * (input.overMenu ? 0.62 : 1), halflife: 0.06, dt: dt)
        unit = unitSpring.x

        let moved = simd_distance(input.pointer, pointer)
        pointer = input.pointer
        let was = ground
        ground = V2(pointer.x, pointer.y / Camera.sinP)
        if walker != nil { roam(dt, input) } else { follow(dt, input, moved, was, time) }
        advance(dt)
        sound()
        let flat = mode == .motion ? db.pinned[frame] : 0
        pin.update(flat, halflife: flat > pin.x ? 0.025 : 0.05, dt: dt)

        var pose = inert.apply(source(ahead: 0), dt: dt)
        let r = asset.rig
        pose.rot[r.root] = yawQuat(heading.x) * pose.rot[r.root]
        pose.pos[r.root] = yawQuat(heading.x).act(pose.pos[r.root])
        var w = r.world(pose)
        lookAround(&w, dt)
        crouch(&w, dt)
        plantFeet(&w, dt)
        dangle(&w, dt)
        let walls = crate.map { Walls(at: ($0.at - root.x) / unit, heading: $0.heading, lift: above + perch - $0.y) }
        squeeze(&w, walls, dt)
        swingTail(&w, walls, dt)
        if above + perch != 0 { for i in w.pos.indices { w.pos[i].y += above + perch } }
        lastVelocity = root.v

        return picture(w, dt)
    }

    /// The cat is the pointer and hurries after it.
    private func follow(_ dt: Float, _ input: Input, _ moved: Float, _ was: V2, _ time: Double) {
        chase.update(placed ? (ground - was) / dt : .zero, halflife: 0.04, dt: dt)
        if !placed { placed = true; root.x = ground - forward(heading.x) * CatSim.reach * unit; still = 0 }
        still = moved > 0.3 ? 0 : still + dt
        if sinceScroll > 0.3 { scrolled = 0 }

        if pressed != nil, mode != .drag, simd_distance(pointer, pressPoint) > 5 { enter(.drag, halflife: 0.05) }
        if let s = shake.update(pointer: pointer, time: time), pressed == nil {
            perform(s == .hard ? "SpinAndFall" : "PurrAndTurn")
        }
        steer(dt)
        chooseMode(input)
    }

    // MARK: life of its own

    /// Sets the cat free at `p` (ground plane, points), or where it stands now.
    public func setFree(at p: V2? = nil) {
        walker = Walker(at: p ?? root.x, course: heading.x)
        placed = true; pressed = nil; perch = 0; above = 0; flight = nil; held = false
        root = Spring(walker!.at); enter(.motion, halflife: 0.1)
    }
    /// The cat becomes the pointer again.
    public func serve() {
        guard walker != nil else { return }
        walker = nil; gaze = nil; love = 0; low = 0; perch = 0; above = 0; flight = nil; held = false; still = 0
        headingGoal = heading.x; enter(.motion, halflife: 0.1)
    }
    /// Settles into a clip that goes on until something else is asked for.
    public func rest(_ name: String) { if mode != .rest(name) { enter(.rest(name), halflife: name != "Sit" ? 0.08 : walker == nil ? 0.035 : 0.09) } }        // a cat that is nobody's pointer takes its time
    public func stand() { flight = nil; enter(.motion, halflife: 0.08) }
    /// Jumps to a place with one of the leaping clips and lands on something `perch` high.
    public func leap(_ name: String, to p: V2, perch high: Float = 0, top: Float) {
        guard let w = walker, let (off, land) = Effects.flight(name) else { return }
        perform(name)
        flight = (w.at, p, perch, high, top, off, land)
    }
    public var clipAge: Float { clipTime }
    /// Height above the floor, in units.
    public var height: Float { above + perch }
    /// Whether a point of the screen (y down) lies on the cat.
    public func covers(_ p: V2) -> Bool {
        guard !shape.isEmpty else { return false }
        let q = (p - screenRoot) / unit * V2(1, -1)
        return shape.contains { simd_distance($0.at, q) < $0.r }
    }
    /// Picked up by the scruff, or put down again.
    public func hold(_ on: Bool) {
        guard on != held else { return }
        held = on; flight = nil
        if on { above += perch; perch = 0; rise = 0; enter(.rest("Carried"), halflife: 0.07); make(.trill, 0.8) }
    }

    private func roam(_ dt: Float, _ input: Input) {
        guard var w = walker else { return }
        still = 0
        let was = w.at
        if held {
            w.freeze(); above += (0.30 - above) * (1 - exp(-dt * 12))
        } else if above > 0 {
            rise -= 15 * dt; above = max(0, above + rise * dt)
            if above == 0 { dip.v += 0.9; rise = 0; make(.land); enter(.motion, halflife: 0.06) }
        }
        if let f = flight, case .action = mode {
            let k = saturate((clipTime - f.off) / (f.land - f.off))
            w.freeze(); w.at = f.from + (f.to - f.from) * k
            perch = f.low + (f.high - f.low) * k + 4 * k * (1 - k) * f.top
        } else if mode == .motion { w.step(dt, unit: unit) } else { w.coast(dt, unit: unit) }
        walker = w
        root.x = w.at; root.v = (w.at - was) / dt
        heading = Spring1(heading.x + wrapAngle(w.course - heading.x), w.turning)

        switch mode {
        case .action(let name):
            let c = Effects.contacts(name)
            while hits < c.count, clipTime >= c[hits].time {
                let at = root.x + forward(heading.x) * CatSim.reach * unit
                if c[hits].force >= 1, name != "Push" { slaps.append((at, heading.x, clock, name != "LeftPaw" && name != "RightPaw")) }
                hits += 1; onStrike?(name, at, c[hits - 1].force)
            }
            if clipTime >= asset.actions[name]?.duration ?? 0 { if let f = flight { perch = f.high; flight = nil }; enter(.motion, halflife: 0.08) }
        case .rest("LieDown"): if clipTime >= asset.actions["LieDown"]!.duration { enter(.rest("Sleep"), halflife: 0.1) }
        case .rest("Sit"): if input.loading, clipTime > 1.5 { enter(.rest("Loading"), halflife: 0.1) }
        case .rest("Loading"): if !input.loading { enter(.rest("Sit"), halflife: 0.1) }
        default: break
        }
    }

    /// The sounds that belong to what the body does right now.
    private func sound() {
        guard onNoise != nil else { return }
        switch mode {
        case .action(let n), .rest(let n):
            for x in Effects.noises(n, loud: loud, after: heardTo, upTo: clipTime) { make(x.noise, x.gain) }
            heardTo = clipTime
        case .motion:
            // a cat that walks is not heard; only haste is, and only from a cat with a life of its own: a pointer hurries all day
            let c = db.contact[frame], haste = smooth(1.8, 6.5, speed)
            if walker != nil, above == 0, haste > 0.05, (0..<4).contains(where: { c[$0] == 1 && treading[$0] == 0 }) { make(.step, 0.35 + 0.65 * haste) }
            treading = c
        default: break
        }
    }
    /// How much it enjoys being stroked, and how fast it rolls.
    var fondness: Float { saturate(warm.x) }
    var tumbling: Float { sinceScroll < 0.25 ? abs(rollSpeed) : 0 }

    /// Where the free cat turns its head: sideways, up.
    private func attention() -> V2 {
        var calm = false
        switch mode { case .motion, .rest("Sit"), .rest("Loading"): calm = true; case .rest("Stalk"): break; default: return .zero }
        guard let g = gaze else { return calm && speed < 0.3 ? glance : .zero }
        let to = (g.at - root.x) / unit, far = max(simd_length(to), 0.3), err = wrapAngle(atan2(to.x, to.y) - heading.x)
        guard abs(err) < 2.4 else { return .zero }                          // nobody looks over the back for long
        return V2(clamp(err, -1.15, 1.15) * 0.85, clamp(atan2(g.y - 0.6 - perch, far), -0.55, 0.45) * 0.8) * (speed > 2 ? 0.4 : 1)
    }

    /// Makes itself fit into the box: the body shifts away from a wall it would go through, and paws stop at it.
    private func squeeze(_ w: inout WorldPose, _ walls: Walls?, _ dt: Float) {
        func shift() { for i in w.pos.indices { w.pos[i] += snug } }
        guard let walls else { snug *= exp(-dt * 14); if simd_length(snug) > 1e-4 { shift() } else { snug = .zero }; return }
        let r = asset.rig, m = asset.mesh, skin = r.skin(w)
        var lo = V2(repeating: 9), hi = V2(repeating: -9), low = lo, high = hi          // everything, and what cannot bend out of the way
        for (i, paw) in feelers {
            let p = walls.local(Picker.bend(m.positions[i], skin, m.joints[i], m.weights[i]))
            if p.y < Crate.high + 0.01 { let q = V2(p.x, p.z); lo = min(lo, q); hi = max(hi, q); if !paw { low = min(low, q); high = max(high, q) } }
        }
        let room = Walls.room(0.016)
        var by = V2.zero
        if hi.x > lo.x { for k in 0..<2 {
            by[k] = hi[k] - lo[k] > 2 * room[k] ? -(hi[k] + lo[k]) / 2 : max(-room[k] - lo[k], 0) + min(room[k] - hi[k], 0)
            if high[k] > low[k], high[k] - low[k] < 2 * room[k] { by[k] = clamp(by[k], -room[k] - low[k], room[k] - high[k]) }
        } }
        snug = walls.turn.act(V3(by.x, 0, by.y)); shift()
        for l in r.legs {
            // the paw reaches further than its joint
            let paw = w.pos[l.foot] + w.rot[l.foot].act(V3(0, 0, l.isFront ? 0.030 : 0.040)), by = walls.inside(paw, 0.085) - paw
            if simd_length(by) > 0.002 { r.solveLeg(l, &w, target: w.pos[l.foot] + by) }
        }
    }

    /// Lowers the body over feet that stay where they are: creeping, and giving in after a landing.
    private func crouch(_ w: inout WorldPose, _ dt: Float) {
        dip.update(mode == .motion ? low * 0.095 : 0, halflife: 0.07, dt: dt)
        guard abs(dip.x) > 0.001 else { return }
        let r = asset.rig, feet = r.legs.map { w.pos[$0.foot] }, d = clamp(dip.x, -0.03, 0.14)
        for i in w.pos.indices where i != r.root { w.pos[i].y -= d }
        for (l, f) in zip(r.legs, feet) { r.solveLeg(l, &w, target: f) }
    }

    /// The body of a carried cat swings below the hand.
    private func dangle(_ w: inout WorldPose, _ dt: Float) {
        swing.wobble(held ? clamp(-root.v.x / unit * 0.09, -0.8, 0.8) : 0, frequency: 1.5, damping: 0.22, dt: dt)
        guard abs(swing.x) > 0.002 else { return }
        let o = w.pos[asset.rig.neck], q = Quat(angle: swing.x, axis: V3(0, 0, 1))
        for i in w.pos.indices { w.pos[i] = o + q.act(w.pos[i] - o); w.rot[i] = q * w.rot[i] }
    }

    private var rate: Float {
        if case .action(let n) = mode, n.hasSuffix("Paw") || n.hasSuffix("Paws") { return 1.3 }
        return 1
    }

    private func steer(_ dt: Float) {
        let to = ground - root.x, dist = simd_length(to) / unit
        var reach = CatSim.reach, follow: Float = 0.10, turn: Float = 0.065
        switch mode {
        case .drag: follow = 0.030; turn = 0.05
        case .roll: reach = 0.18; follow = 0.07; headingGoal = 0
        case .action("SpinAndFall"): follow = clipTime < 1.2 ? 0.18 : 6
        case .action("PurrAndTurn"), .action("Meow"): follow = 0.14
        case .action: follow = 0.05; turn = 0.04
        case .rest: follow = 0.3
        case .motion: break
        }
        if mode == .action("SpinAndFall") {
            // the clip ends its spin 45 degrees further: together the cat lies across the view
            headingGoal = -.pi / 4
        } else if mode != .roll, dist > 0.16 { headingGoal = atan2(to.x, to.y) }
        let goal = heading.x + wrapAngle(headingGoal - heading.x)
        if case .rest = mode {} else { heading.update(goal, halflife: turn, dt: dt) }
        let dir = dist > 0.05 && mode != .roll ? to / (dist * unit) : forward(heading.x)
        target = ground - dir * reach * unit
        followHalflife = follow
        if case .rest = mode { root.v = .zero } else { root.update(target, halflife: follow, dt: dt) }
    }
    private var ball = Spring1()
    private var chase = Spring<V2>(.zero)          // velocity of the pointer on the ground, smoothed
    private var target = V2.zero, followHalflife: Float = 0.1
    private var lag: Float { simd_distance(root.x, target) / unit }

    private func chooseMode(_ input: Input) {
        switch mode {
        case .motion:
            if lag < 0.1, pressed == nil {
                if input.loading, still > 1.5 { enter(.rest("Loading"), halflife: 0.035) }
                else if still > sitAfter { enter(.rest("Sit"), halflife: 0.035) }      // down at once, the tail follows by its springs
            }
        case .rest(let name):
            if still < 0.05 {
                if name == "Sleep" || name == "LieDown", simd_distance(ground, root.x) / unit < 1.3 { enter(.action("WakeUp"), halflife: 0.08) }
                else { enter(.motion, halflife: 0.08) }
            } else if name == "Loading", !input.loading { enter(.rest("Sit"), halflife: 0.1) }
            else if name == "Sit", input.loading { enter(.rest("Loading"), halflife: 0.1) }
            else if name == "Sit", still > sleepAfter { enter(.rest("LieDown"), halflife: 0.1, at: 0.6) }
            else if name == "LieDown", clipTime >= asset.actions["LieDown"]!.duration { enter(.rest("Sleep"), halflife: 0.1) }
        case .action(let name):
            guard let c = asset.actions[name] else { enter(.motion, halflife: 0.08); return }
            if let hit = Effects.hit(name), !struck, clipTime >= hit {
                struck = true; slaps.append((ground, heading.x, clock, name == "BothPaws"))
            }
            let early: Float
            switch name {
            case "LeftPaw", "RightPaw", "BothPaws": early = 0.38
            case "SpinAndFall": early = 1.6
            case "PurrAndTurn", "Meow": early = 0.5
            default: early = 0.15
            }
            let away: Float = name == "SpinAndFall" ? 3.5 : name == "PurrAndTurn" ? 2.5 : 0.45
            if clipTime >= c.duration || (clipTime > early && lag > away && !shake.isShaking) { enter(.motion, halflife: 0.08) }
        case .roll:
            break
        case .drag:
            if pressed == nil { enter(.motion, halflife: 0.07) }
        }
    }

    private func enter(_ m: Mode, halflife: Float, at time: Float = 0) {
        if mode == m, m == .motion || m == .drag || m == .roll { return }
        if m == .drag { make(.rub) } else if mode == .drag { make(.drop) }
        mode = m; clipTime = time; heardTo = time; hits = 0
        if m == .motion {
            sinceSearch = 1; sprinting = false
            frame = db.search(db.query(current: idleFrame, trajectory: trajectory()), sprint: false).frame; fraction = 0
        }
        inert.halflife = halflife
        inert.transition(to: source(ahead: 0), next: source(ahead: 1 / 60), step: 1 / 60)
    }
    private var idleFrame: Int { db.ranges[asset.motions.firstIndex { $0.name == "mm_idle" } ?? 0].start }

    private func source(ahead: Float) -> Pose {
        switch mode {
        case .motion: return db.pose(frame: frame, fraction: fraction + ahead * Clip.fps)
        case .action(let n), .rest(let n): return (asset.actions[n] ?? asset.actions["Idle"]!).sample(clipTime + ahead)
        case .roll:
            let c = asset.actions["Roll"]!
            return c.sample((rollPhase + ahead * rollSpeed) * c.duration)
        case .drag:
            let hold = asset.actions["DragHold"]!.sample(clock + ahead), c = asset.actions["DragWalk"]!
            let walk = c.sample((dragPhase + ahead) * c.duration), k = smooth(0.15, 1.0, speed)
            var out = hold
            for i in out.rot.indices { out.rot[i] = nlerp(hold.rot[i], walk.rot[i], k); out.pos[i] += (walk.pos[i] - hold.pos[i]) * k }
            return out
        }
    }

    // MARK: Motion Matching

    /// Where the springs will take the root, seen from the cat.
    private func trajectory() -> [TrajectoryPoint] {
        if let w = walker { return w.ahead(MotionDatabase.horizon, unit: unit) }
        let inv = -heading.x
        func local(_ v: V2) -> V2 { V2(v.x * cos(inv) + v.y * sin(inv), -v.x * sin(inv) + v.y * cos(inv)) }
        let goal = heading.x + wrapAngle(headingGoal - heading.x)
        var pts = MotionDatabase.horizon.map { t in
            TrajectoryPoint(position: local(root.predict(target, movingAt: chase.x, halflife: followHalflife, dt: t).x - root.x) / unit,
                            facing: forward(heading.predict(goal, halflife: 0.065, dt: t).x - heading.x))
        }
        // Up and down the screen a point covers more ground, but it should not take a third of the haste to sprint there.
        let far = (root.predict(target, movingAt: chase.x, halflife: followHalflife, dt: MotionDatabase.horizon.last!).x - root.x) / unit
        demand = simd_length(V2(far.x, far.y * 0.6)) / MotionDatabase.horizon.last!
        // The pointer can outrun any cat: ask for the fastest gait instead of an impossible one.
        let fastest = zip(pts, MotionDatabase.horizon).map { simd_length($0.position) / $1 }.max() ?? 0
        let k = min(1, db.topSpeed * 0.95 / max(fastest, 0.01))
        for i in pts.indices { pts[i].position *= k }
        return pts
    }

    private func match(_ dt: Float) {
        let r = db.range(of: frame)
        let clipSpeed = db.speed[frame]
        // An even pace fits any speed, starts and stops keep their own time.
        // A sprint covers more ground with longer leaps rather than with quicker legs.
        let even = abs(db.speed[min(frame + 6, r.start + r.count - 1)] - clipSpeed) < 0.05 * clipSpeed
        let playback = even && speed > 0.1 ? clamp(speed / clipSpeed, 0.6, r.sprint ? 1.25 : 1.6) : 1
        fraction += dt * Clip.fps * playback
        frame += Int(fraction); fraction -= Float(Int(fraction))
        // the last frames of a clip are never search results, but they are played while looking for the next one
        let ended = frame >= r.start + r.count - 1
        if ended { frame = r.start + r.count - 1; fraction = 0 }
        let t = trajectory()
        // a sudden change of plan should not wait for the next scheduled search
        let surprise = abs((t.last.map { simd_length($0.position) } ?? 0) - plan) > 0.5
        // brisk moves run, long flicks sprint; the wide gap between the limits keeps the cat from wavering
        if let w = walker { sprinting = w.speed > (sprinting ? 5.8 : 6.6) } else { sprinting = sprinting ? demand > 7 : demand > 16 && lag > 2 }
        let changed = sprinting != r.sprint
        guard ended || changed || sinceSearch > 0.1 || (surprise && sinceSearch > 0.03) else { return }
        sinceSearch = 0; searches += 1
        plan = t.last.map { simd_length($0.position) } ?? 0
        let q = db.query(current: frame, trajectory: t)
        // Standing matches many poses best, so a creeping cat would be dragged along on still feet,
        // and a cat that has arrived would go on treading. In between, while it brakes, any frame may fit.
        let going = MotionDatabase.goes(t) ? true : speed < 0.12 && abs(heading.v) < 0.4 ? false : nil
        let misfit = going != nil && db.goes[frame] != going
        let best = db.search(q, startingFrom: ended || changed || misfit ? nil : frame, bias: 0.12, sprint: sprinting, going: going)
        let near = db.range(of: best.frame).clip == r.clip && abs(best.frame - frame) < Int(0.16 * Clip.fps)
        if best.frame != frame, !near || ended || changed {
            frame = best.frame; fraction = 0
            inert.halflife = changed && sprinting ? 0.04 : 0.06
            inert.transition(to: source(ahead: 0), next: source(ahead: 1 / 60), step: 1 / 60)
        }
    }
    private var plan: Float = 0

    // MARK: procedural layer

    private func rotate(_ w: inout WorldPose, _ tree: [Int], by q: Quat) {
        let o = w.pos[tree[0]]
        for i in tree { w.pos[i] = o + q.act(w.pos[i] - o); w.rot[i] = q * w.rot[i] }
    }

    private func lookAround(_ w: inout WorldPose, _ dt: Float) {
        let r = asset.rig
        if clock > nextGlance {
            nextGlance = clock + Float.random(in: 1.2...3.8, using: &rng)
            glance = Bool.random(using: &rng) ? .zero : V2(Float.random(in: -0.6...0.6, using: &rng), Float.random(in: -0.08...0.2, using: &rng))
        }
        var goal = V2.zero
        if walker != nil { goal = attention() } else { switch mode {
        case .motion:
            let to = ground - root.x
            let err = simd_length(to) > 0.2 * unit ? wrapAngle(atan2(to.x, to.y) - heading.x) : 0
            goal = V2(clamp(err, -0.9, 0.9) * 0.7, 0) + (speed < 0.3 && still > 0.8 ? glance : .zero)
        case .rest("Sit"): goal = glance
        default: break
        } }
        look.update(goal * (1 - 0.7 * pin.x), halflife: 0.08, dt: dt)
        if simd_length(look.x) > 1e-3 {
            let side = yawQuat(heading.x).act(V3(1, 0, 0))
            let q = Quat(angle: look.x.x * 0.5, axis: V3(0, 1, 0)) * Quat(angle: -look.x.y * 0.5, axis: side)
            rotate(&w, neckTree, by: q); rotate(&w, headTree, by: q)
        }
        // ears: springy, with an occasional twitch; in a sprint they stay flat
        let accel = (root.v - lastVelocity) / (dt * unit)
        let push = clamp(simd_dot(accel, forward(heading.x)) * 0.006 + speed * 0.012, -0.35, 0.35)
        if clock > nextTwitch {
            nextTwitch = clock + Float.random(in: 2.5...7, using: &rng)
            if pin.x < 0.2 { ear[Int.random(in: 0...1, using: &rng)].v += 9 }
        }
        for k in 0..<2 {
            ear[k].wobble(push, frequency: 4.5, damping: 0.28, dt: dt)
            let a = clamp(ear[k].x, -0.6, 0.6) * (1 - 0.85 * pin.x), axis = w.rot[r.head].act(V3(1, 0, 0))
            rotate(&w, [r.earsLower[k], r.earsUpper[k]], by: Quat(angle: -a * 0.6, axis: axis))
            rotate(&w, [r.earsUpper[k]], by: Quat(angle: -a * 0.6, axis: axis))
        }
    }

    /// Holds planted feet still on the ground while the body moves over them.
    private func plantFeet(_ w: inout WorldPose, _ dt: Float) {
        let r = asset.rig, on = mode == .motion && speed < 4
        let contact = db.contact[frame]
        for k in 0..<4 {
            let leg = r.legs[k], anim = w.pos[leg.foot]
            var f = feet[k]
            if on, contact[k] == 1 {
                if f.lock == nil {
                    let p = anim + f.offset.x
                    f.lock = root.x + V2(p.x, p.z) * unit
                }
                let g = (f.lock! - root.x) / unit
                let off = V3(g.x - anim.x, 0, g.y - anim.z)
                if simd_length(off) > 0.20 { f.lock = nil } else { f.offset = Spring(off) }
            } else { f.lock = nil }
            if f.lock == nil { f.offset.update(.zero, halflife: 0.045, dt: dt) }
            if simd_length(f.offset.x) > 0.002 { r.solveLeg(leg, &w, target: anim + f.offset.x) }
            feet[k] = f
        }
    }

    /// Tail as a chain of springs pulled towards the animated tail.
    private static let tailThick: Float = 0.045
    private var cornered: Float = 0
    private func swingTail(_ w: inout WorldPose, _ walls: Walls?, _ dt: Float) {
        let r = asset.rig, t = r.tail, n = t.count
        let seg = r.rest[t[1]] - r.rest[t[0]], len = simd_length(seg)
        var goal = t.map { w.pos[$0] }
        goal.append(goal[n - 1] + w.rot[t[n - 1]].act(seg))
        cornered = walls != nil ? 0.4 : max(0, cornered - dt)
        if let walls { goal = walls.wrap(goal, CatSim.tailThick, ahead: yawQuat(heading.x).act(V3(0, 0, 1))) }
        if tailP.count != n + 1 { tailP = goal; tailV = Array(repeating: .zero, count: n + 1) }
        var drag = -V3(root.v.x, 0, root.v.y) / unit * dt * 0.22 * (1 - 0.8 * pin.x)      // the low tail of a sprint is not blown straight
        let m = simd_length(drag); if m > 0.03 { drag *= 0.03 / m }
        let steps = max(1, Int((dt / 0.005).rounded(.up))), h = dt / Float(steps)
        for i in 1...n {
            let a = Float(i) / Float(n), f = lerp(8, 2.8, a) * (1 + 3 * pin.x) * 2 * .pi, z = 0.34 + 0.3 * pin.x
            let was = tailP[i]
            tailP[i] += drag * a
            for _ in 0..<steps { tailV[i] += ((goal[i] - tailP[i]) * f * f - tailV[i] * 2 * z * f) * h; tailP[i] += tailV[i] * h }
            let off = tailP[i] - goal[i], lim = 0.01 + 0.15 * a, d = simd_length(off)
            if d > lim { tailP[i] = goal[i] + off / d * lim }
            // rolling up or whirling round, the tip follows as fast as it can instead of cracking like a whip
            let way = tailP[i] - was, far = simd_length(way), most = (cornered > 0 ? 8 : 22) * dt         // between walls it slides from side to side
            if far > most { tailP[i] = was + way / far * most }
        }
        tailP[0] = goal[0]
        var pos = goal[0]
        for i in 0..<n {
            var next = tailP[i + 1]; next.y = max(next.y, 0.02)
            if let walls { for _ in 0..<3 { next = walls.inside(next, CatSim.tailThick + (i < 3 ? 0.025 : 0)); let d = next - pos, m = simd_length(d); if m > 1e-4 { next = pos + d / m * len } } }
            let d = simd_length(next - pos), dir = d > 1e-4 ? (next - pos) / d : V3(0, 1, 0)
            let was = w.rot[t[i]].act(seg / len)
            w.rot[t[i]] = arc(was, dir) * w.rot[t[i]]
            w.pos[t[i]] = pos
            pos += dir * len
            tailP[i + 1] = pos
        }
    }

    // MARK: output

    private func picture(_ w: WorldPose, _ dt: Float) -> CatFrame {
        let r = asset.rig
        var f = CatFrame()
        f.world = w; f.skin = r.skin(w); f.time = clock
        shape = [(r.head, Float(0.23)), (r.chest, 0.17), (r.spine, 0.16), (r.hips, 0.17)].map { (Camera.project(w.pos[$0.0]), $0.1) }
            + r.legs.map { (Camera.project(w.pos[$0.foot]), 0.08) }
        switch mode {
        case .action(let n), .rest(let n):
            (f.eyes, f.eyeOpen, f.mouth) = Effects.face(n, clipTime)
            if !n.contains("Paw") { f.marks = Effects.marks(n, clipTime, rig: r, world: w, loud: loud) }
        case .motion:
            // the eyes narrow while the ears go down and are round again at once when the haste is over
            if pin.x > (pin.v < 0 ? 0.8 : 0.4) { f.eyes = .focused }
        default: break
        }
        if clock > nextBlink { blinkAt = clock; nextBlink = clock + Float.random(in: 1.8...5.5, using: &rng) }
        let b = (clock - blinkAt) / 0.16
        if b < 1, f.eyes == .open { f.eyeOpen *= abs(2 * b - 1) }
        slaps.removeAll { clock - $0.born > 0.6 }
        warm.update(love, halflife: 0.12, dt: dt)
        if warm.x > 0.03 {
            f.marks += Effects.affection(clock, saturate(warm.x), Camera.project(w.pos[r.head]))
            if warm.x > 0.5, f.eyes == .open { f.eyes = .happy }
        }
        for s in slaps { f.marks += Effects.slap(age: clock - s.born, at: (s.at - root.x) / unit, heading: s.heading, wide: s.wide) }

        let tip = root.x + forward(heading.x) * CatSim.reach * unit
        let gap = ground - tip
        let far = simd_length(V2(gap.x, gap.y * Camera.sinP)) / unit
        let hidden = mode == .drag || mode == .roll
        dot.update(walker == nil && (alwaysShowDot || (far > 0.16 && !hidden)) ? 1 : 0, halflife: 0.03, dt: dt)
        f.dot = saturate(dot.x)
        ball.update(mode == .roll ? CatFrame.fullBall : 0, halflife: 0.035, dt: dt)
        f.ball = ball.x > 0.004 ? ball.x : 0
        f.brow = mode == .rest("Loading") ? 0 : 1
        return f
    }

    private func advance(_ dt: Float) {
        switch mode {
        case .motion: match(dt)
        case .drag: dragPhase += dt * clamp(speed * 1.6, 0.6, 5)
        case .roll:
            if sinceScroll < 0.12 {
                rollSpeed *= exp(-dt * 5); rollPhase += clamp(rollSpeed, -5, 5) * dt
            } else {
                let up = rollPhase.rounded()
                let s = Spring1(rollPhase, clamp(rollSpeed, -5, 5)).predict(up, halflife: 0.06, dt: dt)
                rollPhase = s.x; rollSpeed = s.v
                if abs(up - rollPhase) < 0.03, sinceScroll > 0.25 { enter(.motion, halflife: 0.09) }
            }
        default: break
        }
    }
}
