import simd

/// What the cat is busy with.
public enum Deed: CaseIterable, Sendable {
    case wander, sit, groom, nap, eat, beg, ball, mouse, hunt, scratch, mischief, sniff, box, cuddle, called, held, stretch
    public var title: String {
        switch self {
        case .wander: tr("гуляє", "taking a walk"); case .sit: tr("сидить і роздивляється", "sitting and looking around"); case .groom: tr("вмивається", "washing")
        case .nap: tr("спить", "asleep"); case .eat: tr("їсть", "eating"); case .beg: tr("просить їсти", "begging for food")
        case .ball: tr("ганяє клубок", "chasing the yarn"); case .mouse: tr("полює на мишку", "hunting the toy mouse"); case .hunt: tr("полює на курсор", "hunting the pointer")
        case .scratch: tr("точить кігті", "scratching"); case .mischief: tr("щось задумав", "up to something"); case .sniff: tr("щось нюхає", "sniffing at something")
        case .box: tr("сидить у коробці", "sitting in the box"); case .cuddle: tr("прийшов по ласку", "here for a cuddle"); case .called: tr("іде до вас", "coming to you")
        case .held: tr("у вас на руках", "in your hands"); case .stretch: tr("потягується", "stretching")
        }
    }
}

/// Wishes of the cat, 0...1. They grow by themselves, and doing something about them brings them down.
public struct Needs: Equatable, Sendable {
    public var hunger: Float = 0.35, tired: Float = 0.10, bored: Float = 0.65, lonely: Float = 0.35, claws: Float = 0.40
    public init() {}
}

/// Decides what the cat does. A deed is a list of steps; when it is empty, the cat thinks of something new.
public final class Mind {
    public let sim: CatSim, room: Room
    public var needs = Needs()
    public private(set) var deed = Deed.sit
    /// In the box right now.
    public private(set) var boxed = false
    /// The thing that has to be drawn together with the cat, because they overlap in depth.
    public private(set) var together: ThingKind?
    /// A place on the screen where the cat has to wait, y down.
    public var waitAt: V2? { didSet { if waitAt != oldValue { attend() } } }

    struct Step {
        var start: (Mind) -> Void = { _ in }
        var done: (Mind, Float) -> Bool
    }
    struct Place { var at: V2, facing: Float? }

    var dice: Dice
    private var plan: [Step] = [], started = false, stepTime: Float = 0
    private var cooling: [Deed: Float] = [:]
    private(set) var clock: Float = 0
    // the pointer, seen from the cat
    private(set) var pointer = V2.zero, prey = V2.zero          // ground plane: points, units per second
    private var pointerSeen = false, sincePointer: Float = 99, stroke: Float = 0, petted: Float = 0, nextWhim: Float = 0
    private var shake = ShakeDetector(), lastTwirl: Float = -99
    var hunt: Hunt?

    public init(sim: CatSim, room: Room, seed: UInt64 = .random(in: 1 ... .max)) {
        self.sim = sim; self.room = room; dice = Dice(seed)
        sim.onStrike = { [weak self] in self?.struck($0, at: $1, force: $2) }
        room.onEvent = { [weak self] in self?.hear($0); self?.noticed($0) }
    }

    // MARK: every picture

    public func update(dt rawDt: Float, pointer p: V2, loading: Bool = false, time: Double) -> CatFrame {
        let dt = clamp(rawDt, 1e-4, 0.05)
        clock += dt; self.dt = dt; room.unit = sim.unit
        see(p, dt, time)
        grow(dt)
        if sim.held { carry(p) } else { follow(dt) }
        pushAside()
        room.update(dt)
        if boxed, !sim.held, let b = room[.box], sim.walker != nil, !leaving {
            sim.walker!.at = b.at; sim.perch = Mind.cushion + b.y; sim.crate = (b.at, b.heading, b.y)
        } else { sim.crate = nil }
        return sim.update(dt: dt, input: .init(pointer: p, loading: loading), time: time)
    }
    static let cushion: Float = 0.10
    private var dt: Float = 1 / 60
    private var leaving = false

    private func see(_ p: V2, _ dt: Float, _ time: Double) {
        let g = V2(p.x, p.y / Camera.sinP)
        if !pointerSeen { pointer = g; pointerSeen = true }
        let v = (g - pointer) / (room.unit * dt), was = pointer
        pointer = g; prey += (v - prey) * (1 - exp(-dt * 9))
        sincePointer = simd_length(v) > 0.05 ? 0 : sincePointer + dt
        // stroking: the pointer goes back and forth over the cat, no button needed
        let still = sim.speed < 1.2 && hunt == nil
        stroke *= exp(-dt * 0.9)
        if still, sim.covers(p) { stroke += simd_length(V2(g.x - was.x, (g.y - was.y) * Camera.sinP)) / room.unit }
        if stroke > 1.7 { stroke = min(stroke, 2.4); petted = 1.1; if !waiting { enjoy() } }
        petted = max(0, petted - dt)
        sim.love = petted > 0 ? 1 : 0
        if petted > 0 { needs.lonely = max(0, needs.lonely - dt * 0.2) }
        if shake.update(pointer: p, time: time) != nil { lastTwirl = clock; tempt(0.75) }
    }
    private var enjoyed: Float = -99
    /// A standing cat turns round with pleasure, a resting one just purrs.
    private func enjoy() {
        guard clock - enjoyed > 7, sim.mode == .motion, !boxed, deed != .called else { return }
        enjoyed = clock
        begin(.cuddle, [act("PurrAndTurn"), face(), stay("Sit", dice.float(4, 8), gaze: .pointer)])
    }

    private func grow(_ dt: Float) {
        let resting = deed == .nap && (sim.mode == .rest("Sleep") || sim.mode == .rest("LieDown"))
        func up(_ k: WritableKeyPath<Needs, Float>, _ seconds: Float) { needs[keyPath: k] = saturate(needs[keyPath: k] + dt / seconds) }
        up(\.hunger, resting ? 900 : 420); up(\.claws, 300); up(\.lonely, 420)
        if resting { up(\.tired, -95) } else { up(\.tired, sim.speed > 2 ? 85 : 420); up(\.bored, 110) }
        for k in cooling.keys { cooling[k]! -= dt }
    }

    /// The body of the cat pushes small things along.
    private func pushAside() {
        guard !boxed, !sim.held, case let f = forward(sim.headingAngle), sim.perch < 0.05 else { room.cat = []; return }
        let u = room.unit, v = (sim.walker?.speed ?? 0) * f
        room.cat = [(sim.groundRoot + f * 0.14 * u, 0.17, v), (sim.groundRoot - f * 0.17 * u, 0.15, v)]
    }

    // MARK: the hand of the user

    public func grab() { hunt = nil; plan = []; started = false; leaving = false; boxed = false; together = nil; deed = .held; sim.hold(true); sim.gaze = nil; sim.low = 0 }
    private func carry(_ p: V2) {
        let u = room.unit, high = sim.height * Camera.cosP * u
        guard var w = sim.walker else { return }
        w.at = room.forCat(V2(p.x, (p.y + 0.56 * Camera.cosP * u + high) / Camera.sinP) - forward(sim.headingAngle) * 0.10 * u)
        w.course += wrapAngle(-0.55 - w.course) * (1 - exp(-dt * 3.7))
        sim.walker = w
    }
    /// Puts the cat down; over the box, into it.
    public func letGo() {
        guard sim.held else { return }
        sim.hold(false); needs.lonely = max(0, needs.lonely - 0.3)
        if let b = room[.box], simd_distance(b.at, sim.groundRoot) < 0.55 * room.unit {
            boxed = true; together = .box
            begin(.box, [pause(0.5), turn(-0.5), stay("Sit", dice.float(10, 20))])
        } else { begin(.sit, [pause(0.7), face(), dice.chance(0.5) ? stay("Groom", 4.8) : stay("Sit", 5, gaze: .pointer)]) }
    }
    public func call() { sim.make(.trill); begin(.called, wake() + leave() + [go(Walker.gallop, within: 0.15, timeout: 14) { $0.beside($0.pointer, 0.75) }, dice.chance(0.5) ? say(loud: false) : pause(0.2), face(), stay("Sit", dice.float(8, 14), gaze: .pointer)]) }

    /// A click on the cat: it answers.
    public func poke() {
        if deed == .nap { begin(.sit, wake() + [boxed ? stay("Sit", 6, gaze: .pointer) : pause(0.5, gaze: .pointer)]); needs.tired = max(needs.tired - 0.2, 0) }
        else if isIdle { let l = dice.chance(0.4); begin(deed == .cuddle ? .cuddle : .sit, [say(loud: l), stay("Sit", 5, gaze: .pointer)]) }
    }
    /// Nothing is going on that must not be interrupted.
    public var isIdle: Bool { !sim.held && !leaving && !isActing && !waiting && ![.nap, .called].contains(deed) }
    /// Sleeping or sitting quietly: few pictures a second are enough.
    public var isResting: Bool { switch sim.mode { case .rest("Sleep"), .rest("Sit"), .rest("Loading"): petted == 0; default: false } }

    private var waiting: Bool { waitAt != nil }
    private func attend() {
        guard let p = waitAt else { plan = []; return }
        if hunt != nil { hunt = nil }
        let at = V2(p.x, p.y / Camera.sinP)
        begin(.sit, wake() + leave() + [go(Walker.gallop, within: 0.12) { _ in Place(at: at, facing: -.pi / 4) }, Step(start: { $0.sim.rest("Sit") }, done: { m, _ in !m.waiting })])
    }

    // MARK: what happens around

    private func noticed(_ e: Room.Event) {
        let awake = deed != .nap && deed != .held && deed != .called && !waiting
        switch e {
        case .taken(.bowl), .taken(.post), .taken(.plant):
            if [.eat, .beg, .scratch, .mischief].contains(deed) { begin(.sit, [stay("Sit", 4, gaze: .pointer)]) }
        case .filled:
            if needs.hunger > (awake ? 0.3 : 0.55), deed != .held, deed != .eat, !waiting { begin(.eat, wake() + leave() + eating(Walker.gallop)) }
        case .dropped(.ball, true): if awake, deed != .eat, needs.tired < 0.85, dice.chance(0.3 + needs.bored) { play(.ball, .ball) }
        case .wound: if awake, deed != .eat, needs.tired < 0.85, dice.chance(0.45 + needs.bored) { play(.mouse, .mouse) }
        case .dropped(let k, _): curious = k
        case .fell: if sim.mode == .motion, deed != .mischief, dice.chance(0.6) { begin(.sit, [stay("Sit", 3, gaze: .thing(.plant))]) }
        default: break
        }
    }
    private var curious: ThingKind?

    private func struck(_ clip: String, at p: V2, force: Float) {
        let u = room.unit, f = forward(sim.headingAngle)
        if clip == "Push" { room.push(force, from: sim.groundRoot); return }
        for k in [ThingKind.ball, .mouse] {
            guard let t = room[k], simd_distance(t.at, p) < 0.42 * u else { continue }
            let g = sim.headingAngle + dice.float(-0.45, 0.45), v = clip == "Pounce" ? dice.float(0.4, 1.4) : dice.float(2.8, 5)
            room.kick(k, forward(g) * v)
            if k == .mouse, dice.chance(0.45) { room.wind(dice.float(1.4, 2.8)) }
        }
        if let t = room[.plant], simd_distance(t.at, sim.groundRoot + f * 0.45 * u) < 0.4 * u { room.push(force * 1.2, from: sim.groundRoot) }
    }

    /// The pointer moves in a way that begs to be chased. Whether the cat feels like it is another matter.
    private func tempt(_ k: Float) {
        guard awakeAndFree, pointerFar < 6 else { return }
        let wish = (needs.bored - 0.25 - 0.6 * needs.tired) * k * 1.6 * (cooling[.hunt] ?? 0 > 0 ? 0.35 : 1)
        if dice.chance(wish) { chasePointer() }
    }
    /// How far the pointer is from the cat as the user sees it, in units.
    private var pointerFar: Float { let d = pointer - sim.groundRoot; return simd_length(V2(d.x, d.y * Camera.sinP)) / room.unit }
    private var awakeAndFree: Bool { ![.nap, .eat, .held, .called, .hunt].contains(deed) && !waiting && petted == 0 && !leaving && !isActing }
    private var isActing: Bool { if case .action = sim.mode { return true }; return false }

    // MARK: the plan

    private func follow(_ dt: Float) {
        if clock > nextWhim {
            nextWhim = clock + 0.4
            let fast = simd_length(prey)
            // a pointer that runs past now and then turns out to be irresistible
            if fast > 2.5, cooling[.hunt] ?? 0 <= 0 { tempt(0.09) }
            if room[.box] == nil, boxed { boxed = false; together = nil; plan = []; sim.perch = 0 }
        }
        if plan.isEmpty { decide() }
        guard let s = plan.first else { return }
        if !started { started = true; stepTime = 0; s.start(self) }
        guard !plan.isEmpty else { started = false; return }
        stepTime += dt
        if s.done(self, stepTime) { if !plan.isEmpty, started { plan.removeFirst() }; started = false }
    }
    func begin(_ d: Deed, _ steps: [Step]) {
        if hunt != nil { endHunt() }
        deed = d; plan = steps; started = false; sim.gaze = nil; sim.low = 0; leaving = false
        if together != .box { together = nil }
    }
    /// The way is blocked or the thing is gone: think again.
    private func giveUp() { begin(.sit, [pause(0.4)]) }

    // MARK: steps

    enum Interest { case pointer, thing(ThingKind), nothing }
    private func look(_ i: Interest) {
        switch i {
        case .pointer: sim.gaze = (pointer, 0.3)
        case .thing(let k): sim.gaze = room[k].map { ($0.at, $0.y + k.height * 0.4) }
        case .nothing: sim.gaze = sincePointer < 1.2 && simd_length(prey) > 0.5 && simd_distance(pointer, sim.groundRoot) < 7 * room.unit ? (pointer, 0.2) : nil
        }
    }
    func go(_ pace: Float, within d: Float = 0.06, timeout: Float = 45, past: Set<ThingKind> = [], low: Float = 0, _ place: @escaping (Mind) -> Place?) -> Step {
        Step(start: { if $0.sim.mode != .motion { $0.sim.stand() }; $0.sim.low = low }) { m, t in
            guard let p = place(m), t < timeout, m.sim.walker != nil else { m.giveUp(); return true }
            if m.sim.mode != .motion { return false }
            let goal = m.room.forCat(p.at), next = m.room.way(from: m.sim.walker!.at, to: goal, ignoring: past)
            m.sim.walker!.goal = next; m.sim.walker!.facing = next == goal ? p.facing : nil; m.sim.walker!.pace = pace
            m.look(.nothing)
            guard next == goal, m.sim.walker!.arrived(m.room.unit, within: d) else { return false }
            m.sim.walker!.halt(); m.sim.low = 0
            return true
        }
    }
    /// In the box it can only look out over one of two sides.
    func turn(_ heading: Float) -> Step {
        var to = heading
        return Step(start: { m in
            if m.boxed, let b = m.room[.box] { let f = Crate.facings(b.heading); to = abs(wrapAngle(heading - f.across)) < abs(wrapAngle(heading - f.along)) ? f.across : f.along }
            if m.sim.mode != .motion { m.sim.stand() }
            m.sim.walker?.goal = nil; m.sim.walker?.facing = to
        }) { m, t in t > 1.6 || abs(wrapAngle(to - m.sim.headingAngle)) < 0.10 }
    }
    /// A box is long enough for lying down only one way.
    private func lengthwise() -> Step { let s = turn(.pi / 2 - 0.42); return Step(start: { if $0.boxed { s.start($0) } }) { m, t in !m.boxed || s.done(m, t) } }
    /// Shows itself from the front or the side: nobody wants to look at a back for long.
    func face() -> Step {
        var to: Float = 0
        return Step(start: { m in
            let h = m.sim.headingAngle; to = abs(wrapAngle(h)) < 1.15 ? wrapAngle(h) : wrapAngle(h) > 0 ? 0.9 : -0.9
            if m.sim.mode != .motion { m.sim.stand() }
            m.sim.walker?.goal = nil; m.sim.walker?.facing = to
        }) { m, t in t > 1.6 || abs(wrapAngle(to - m.sim.headingAngle)) < 0.12 }
    }
    /// Stays in a clip that goes on; `each` runs with every picture.
    func stay(_ clip: String, _ seconds: Float, gaze: Interest = .nothing, until: ((Mind) -> Bool)? = nil, each: ((Mind) -> Void)? = nil) -> Step {
        Step(start: { $0.sim.rest(clip) }) { m, t in
            m.look(gaze); each?(m)
            return (t > seconds && m.petted == 0) || (until?(m) ?? false)
        }
    }
    func act(_ clip: String, gaze: Interest = .nothing) -> Step {
        Step(start: { $0.sim.perform(clip) }) { m, t in m.look(gaze); return m.sim.mode != .action(clip) || t > 6 }
    }
    func say(loud: Bool) -> Step { Step(start: { $0.sim.meow(loud: loud) }) { m, t in m.look(.pointer); return m.sim.mode != .action("Meow") || t > 6 } }
    func pause(_ seconds: Float, gaze: Interest = .nothing) -> Step { Step { m, t in m.look(gaze); return t > seconds } }
    func run(_ f: @escaping (Mind) -> Void) -> Step { Step(start: f) { _, _ in true } }

    /// From lying to standing.
    private func wake() -> [Step] {
        switch sim.mode {
        case .rest("Sleep"), .rest("LieDown"): [act("WakeUp")]
        default: []
        }
    }
    /// Out of the box, if the cat is in it.
    private func leave() -> [Step] {
        guard boxed else { return [] }
        var way: Float = 0
        return [Step(start: { m in
            guard let b = m.room[.box] else { return }
            // towards the viewer rather than away, and where there is room to land
            way = [-0.75, 0.75, -1.5, 1.5, -2.5, 2.5, 0].min { m.cramped(b.at, $0) < m.cramped(b.at, $1) }!
            if m.sim.mode != .motion { m.sim.stand() }
            m.sim.walker?.goal = nil; m.sim.walker?.facing = way
        }, done: { m, t in t > 1.6 || abs(wrapAngle(way - m.sim.headingAngle)) < 0.15 }),
        Step(start: { m in
            guard let b = m.room[.box] else { return }
            m.leaving = true; m.sim.leap("Jump", to: m.room.forCat(b.at + forward(way) * Mind.hop * m.room.unit), perch: 0, top: 0.42); m.room.bump(.box, 0.5); m.hear(.hit(.box, 1.2))
        }, done: { m, t in
            guard m.sim.mode != .action("Jump") || t > 3 else { return false }
            m.leaving = false; m.boxed = false; m.together = nil
            return true
        })]
    }
    static let hop: Float = 1.1
    /// How bad a landing place in this direction from the box is.
    private func cramped(_ b: V2, _ way: Float) -> Float {
        let p = b + forward(way) * Mind.hop * room.unit
        var bad = simd_distance(room.forCat(p), p) / room.unit * 4 + abs(way) * 0.15
        for t in room.things.values where t.kind != .box { bad += max(0, t.kind.radius + 0.35 - simd_distance(t.at, p) / room.unit) * 3 }
        return bad
    }
    /// Into the box.
    private func enter() -> [Step] {
        guard !boxed else { return [] }
        return [go(Walker.brisk, within: 0.08, past: [.box]) { m in
            guard let b = m.room[.box], !b.held else { return nil }
            return m.nearest([-2.4, 2.4, -1.6, 1.6, -0.8, 0.8], from: b.at, Mind.hop)
        }, pause(0.35, gaze: .thing(.box)),
        Step(start: { m in
            guard let b = m.room[.box], !b.held else { return }
            m.together = .box; m.leaving = true
            m.sim.leap("Jump", to: b.at, perch: Mind.cushion, top: 0.40)
        }, done: { m, t in
            guard m.room[.box] != nil, m.together == .box else { m.giveUp(); return true }
            if m.sim.clipAge > 0.6, !m.boxed { m.boxed = true; m.leaving = false; m.room.bump(.box, 1.1); m.hear(.hit(.box, 3)) }
            return m.sim.mode != .action("Jump") || t > 3
        }), turn(dice.chance(0.5) ? -0.55 : 0.45)]
    }
    /// The best place to stand at a distance from a thing and look at it.
    func nearest(_ headings: [Float], from p: V2, _ d: Float) -> Place? {
        let u = room.unit, me = sim.groundRoot
        func cost(_ h: Float) -> Float {
            let q = p - forward(h) * d * u
            var c = simd_distance(room.forCat(q), q) / u * 8 + simd_distance(q, me) / u + abs(h) * 0.25
            for t in room.things.values where t.kind.isHeavy { c += max(0, t.kind.radius + 0.2 - simd_distance(t.at, q) / u) * 6 }
            return c
        }
        return headings.min { cost($0) < cost($1) }.map { Place(at: p - forward($0) * d * u, facing: $0) }
    }
    /// Next to a point, on the side where the cat already is, looking at it.
    func beside(_ p: V2, _ d: Float) -> Place {
        let to = p - sim.groundRoot, h = simd_length(to) > 1 ? atan2(to.x, to.y) : 0
        var at = p - forward(h) * d * room.unit
        // never with the paws in a box or a pot
        for t in room.things.values where t.kind.isHeavy {
            let away = at - t.at, far = simd_length(away), need = (t.kind.radius + 0.40) * room.unit
            if far < need { at = t.at + (far > 1 ? away / far : -forward(h)) * need }
        }
        return Place(at: at, facing: nil)
    }

    // MARK: deeds

    private func decide() {
        together = boxed ? .box : nil
        if let w = curious { curious = nil; if room[w] != nil, dice.chance(0.6), !boxed { begin(.sniff, sniffing(w)); return } }
        let n = needs
        var list: [(Deed, Float)] = [(.wander, 0.34), (.sit, 0.30), (.groom, 0.20), (.nap, n.tired * n.tired * 1.7), (.cuddle, n.lonely * 0.5), (.sniff, 0.20)]
        if let b = room[.bowl] { list.append(b.fill > 0.02 ? (.eat, n.hunger * n.hunger * 2) : (.beg, n.hunger * n.hunger * 1.3)) }
        let play = max(0, n.bored - 0.5 * n.tired)
        if room[.ball] != nil { list.append((.ball, play * 0.80)) }
        if room[.mouse] != nil { list.append((.mouse, play * 0.80)) }
        // a pointer on the move is the best toy of all, one that lies still is no toy
        if sincePointer < 4 { list.append((.hunt, play * (pointerFar < 9 ? 1.1 : 0.7))) }
        if room[.post] != nil { list.append((.scratch, n.claws * n.claws * 1.2)) }
        if let p = room[.plant], !p.isTipped { list.append((.mischief, play * 0.38)) }
        if room[.box] != nil { list.append((.box, 0.26)) }
        let scored = list.map { d, s in (d, s * (cooling[d] ?? 0 > 0 ? 0.15 : 1) * dice.float(0.55, 1.45)) }
        start(scored.max { $0.1 < $1.1 }!.0)
    }

    /// For pictures: turns round in the box and stays there in one clip.
    public func stayInBox(_ clip: String, facing h: Float) { begin(.box, [turn(h), stay(clip, 60)]) }
    /// Does a certain thing right now; for tests and pictures.
    public func start(_ d: Deed) {
        func cool(_ s: Float) { cooling[d] = s }
        let out = wake() + leave()
        switch d {
        case .wander:
            cool(8)
            let a = quietSpot(), pace = simd_distance(a, sim.groundRoot) > 9 * room.unit ? dice.float(1.6, 2.8) : dice.float(0.85, 1.3)
            var s = out + [go(pace) { _ in Place(at: a, facing: nil) }, pause(dice.float(0.6, 2.5))]
            if dice.chance(0.4) { let b = quietSpot(); s += [go(dice.chance(0.3) ? Walker.trot : pace) { _ in Place(at: b, facing: nil) }, pause(1)] }
            begin(d, s)
        case .sit: cool(15); begin(d, (boxed ? [] : wake()) + [turn(dice.float(-0.9, 0.9)), stay("Sit", dice.float(6, 15))])
        case .groom: cool(45); begin(d, (boxed ? [] : wake()) + [turn(-0.75), stay("Sit", 0.8), stay("Groom", 4.8 * Float(Int(dice.float(1, 3.4)))), stay("Sit", dice.float(1, 4))])
        case .nap:
            cool(60)
            let rest: [Step] = [stay("LieDown", dice.float(150, 260), until: { $0.needs.tired < 0.03 }), act("WakeUp")]
            if boxed || room[.box] != nil && dice.chance(0.65) { begin(d, (boxed ? [] : wake() + enter()) + [lengthwise(), stay("Sit", 2)] + rest) }
            else { let a = quietSpot(); begin(d, wake() + [go(1.0) { _ in Place(at: a, facing: -0.8) }, stay("Sit", 1.5)] + rest + (dice.chance(0.4) ? [act("Stretch")] : [])) }
        case .eat: cool(40); begin(d, out + eating(needs.hunger > 0.75 ? Walker.trot : 1.2))
        case .beg:
            cool(75)
            begin(d, out + [go(1.2, past: [.bowl], byTheBowl), act("Sniff", gaze: .thing(.bowl)), turn(-0.3), stay("Sit", 2.5, gaze: .pointer), say(loud: true),
                            stay("Sit", dice.float(5, 9), gaze: .pointer, until: { ($0.room[.bowl]?.fill ?? 0) > 0 })])
        case .ball, .mouse: play(d == .ball ? .ball : .mouse, d)
        case .hunt: chasePointer()
        case .scratch:
            cool(50)
            begin(d, out + [go(1.2, within: 0.045, past: [.post]) { m in m.room[.post].flatMap { p in p.held ? nil : m.nearest([-1.35, 1.35, -1.75, 1.75], from: p.at, Effects.postAt) } },
                            run { $0.together = .post }, stay("Scratch", 0.9 * Float(Int(dice.float(4, 9))), each: { m in
                                if Int(m.sim.clipAge / 0.45) != Int((m.sim.clipAge - m.dt) / 0.45) { m.room.bump(.post, 0.35) }
                            }), run { $0.needs.claws = 0; $0.sim.stand() }, pause(0.4), run { $0.together = nil }])
        case .mischief:
            cool(120)
            begin(d, out + [go(0.9, within: 0.05, past: [.plant]) { m in m.room[.plant].flatMap { p in p.held || p.isTipped ? nil : m.nearest([-1.0, 1.0, -1.5, 1.5], from: p.at, Effects.potAt) } },
                            stay("Sit", dice.float(1.2, 2.5), gaze: .pointer), pause(0.3, gaze: .thing(.plant)), act("Push", gaze: .thing(.plant)), pause(0.8, gaze: .thing(.plant)),
                            run { $0.needs.bored = max(0, $0.needs.bored - 0.35) }]
                  + (dice.chance(0.5) ? [go(Walker.gallop) { m in Place(at: m.far, facing: nil) }, face(), stay("Groom", 4.8)] : [face(), stay("Sit", 4, gaze: .pointer)]))
        case .sniff:
            cool(25)
            let k = ThingKind.allCases.filter { room[$0] != nil }.randomElement(using: &dice)
            begin(d, out + (k.map(sniffing) ?? [stay("Sit", 4)]))
        case .box: cool(70); begin(d, wake() + enter() + [stay("Sit", dice.float(8, 22))])
        case .cuddle:
            cool(80)
            begin(d, out + [go(1.3, within: 0.12, timeout: 20) { $0.beside($0.pointer, 0.8) }, run { if $0.dice.chance(0.5) { $0.sim.make(.trill) } }, face(), stay("Sit", dice.float(7, 14), gaze: .pointer), run { $0.needs.lonely = max(0, $0.needs.lonely - 0.35) }])
        case .called: call()
        case .held: grab()
        case .stretch: begin(d, out + [act("Stretch")])
        }
    }
    private func byTheBowl(_ m: Mind) -> Place? { m.room[.bowl].flatMap { b in b.held ? nil : m.nearest([-0.95, 0.95, -1.45, 1.45], from: b.at, Effects.bowlAt) } }
    private func eating(_ pace: Float) -> [Step] {
        [go(pace, within: 0.045, past: [.bowl], byTheBowl), run { $0.together = .bowl },
         stay("Eat", 20, gaze: .nothing, until: { $0.needs.hunger < 0.04 || ($0.room[.bowl]?.fill ?? 0) <= 0 || $0.room[.bowl]?.held == true }, each: { m in
             m.needs.hunger = max(0, m.needs.hunger - 0.11 * m.dt); m.room.eat(0.030 * m.dt)
         }), run { $0.sim.stand() }, pause(0.45), run { $0.together = nil }] + (dice.chance(0.6) ? [pause(0.6), face(), stay("Sit", 1), stay("Groom", 4.8)] : [pause(0.8)])
    }
    private func sniffing(_ k: ThingKind) -> [Step] {
        [go(1.0, past: [k]) { m in m.room[k].flatMap { t in t.held ? nil : m.nearest([-0.8, 0.8, -1.5, 1.5, -2.2, 2.2], from: t.at, k.radius + 0.36) } }, act("Sniff", gaze: .thing(k))]
            + (!k.isHeavy && dice.chance(0.5) ? [act(dice.chance(0.5) ? "LeftPaw" : "RightPaw", gaze: .thing(k))] : [pause(0.5, gaze: .thing(k))])
    }

    /// A place along the edges of the screen, away from the pointer.
    private func quietSpot() -> V2 {
        guard let f = room.floor(at: sim.groundRoot) else { return sim.groundRoot }
        let u = room.unit
        func cost(_ p: V2) -> Float {
            let edge = min(min(p.x - f.min.x, f.max.x - p.x) / f.size.x * 2.2, (f.max.y - p.y) / f.size.y * 1.6)
            var c = edge * 2 + dice.float(0, 0.9) + max(0, 1 - simd_distance(p, pointer) / (6 * u)) + max(0, 1 - simd_distance(p, sim.groundRoot) / (3 * u)) + max(0, simd_distance(p, sim.groundRoot) / (11 * u) - 1) * 1.5
            for t in room.things.values { c += max(0, t.kind.radius + 0.45 - simd_distance(t.at, p) / u) * 3 }
            return c
        }
        return (0..<10).map { _ in room.forCat(V2(dice.float(f.min.x, f.max.x), dice.float(f.min.y, f.max.y))) }.map { ($0, cost($0)) }.min { $0.1 < $1.1 }!.0
    }
    /// The far end of the floor.
    private var far: V2 {
        guard let f = room.floor(at: sim.groundRoot) else { return sim.groundRoot }
        if let r = refuge, simd_distance(r, sim.groundRoot) < 40 * room.unit { return r }
        let p = room.forCat(V2(sim.groundRoot.x < (f.min.x + f.max.x) / 2 ? f.min.x + f.size.x * 0.8 : f.min.x + f.size.x * 0.2, f.max.y - f.size.y * 0.25))
        refuge = p
        return p
    }
    private var refuge: V2?

    // MARK: hunting

    private func play(_ prey: Hunt.Prey, _ d: Deed) {
        let steps = wake() + leave()
        let h = Hunt(prey, seconds: dice.float(12, 24), strikes: Int(dice.float(3, 7)))
        begin(d, steps + [Step(start: { $0.hunt = h; h.begin($0) }) { m, _ in guard h.tick(m) else { return false }; m.endHunt(); return true }, face(), stay("Sit", dice.float(2, 5), gaze: .thing(d == .ball ? .ball : .mouse))])
        cooling[d] = 45
    }
    private func chasePointer() {
        let steps = wake() + leave()
        let h = Hunt(.pointer, seconds: dice.float(5, 11), strikes: Int(dice.float(2, 5)))
        // afterwards it was never interested
        begin(.hunt, steps + [Step(start: { $0.hunt = h; h.begin($0) }) { m, _ in guard h.tick(m) else { return false }; m.endHunt(); return true },
                              face(), dice.chance(0.5) ? stay("Groom", 4.8) : stay("Sit", dice.float(3, 6))])
        cooling[.hunt] = dice.float(35, 90)
    }
    private func endHunt() { hunt = nil; sim.low = 0; sim.gaze = nil; needs.bored = max(0, needs.bored - 0.45); if case .rest("Stalk") = sim.mode { sim.stand() } }
}

/// Stalks, runs, strikes and pounces until the fun is over.
final class Hunt {
    enum Prey { case ball, mouse, pointer }
    private enum Phase { case creep, stare(until: Float), run, strike(until: Float) }
    private let prey: Prey
    private var left: Float, strikes: Int, phase = Phase.creep, since: Float = 0, last: Float = 0

    init(_ p: Prey, seconds: Float, strikes: Int) { prey = p; left = seconds; self.strikes = strikes }

    /// Place on the ground plane in points, and speed in units per second.
    private func target(_ m: Mind) -> (at: V2, v: V2)? {
        switch prey {
        case .pointer: return (m.pointer, m.prey)
        case .ball, .mouse: return m.room[prey == .ball ? .ball : .mouse].map { ($0.at, $0.velocity) }
        }
    }
    func begin(_ m: Mind) {
        since = m.clock; last = m.clock
        if m.sim.mode != .motion { m.sim.stand() }
        guard let t = target(m) else { return }
        // something that already runs is chased at once
        phase = simd_length(t.v) > 2 && m.dice.chance(0.7) ? .run : .creep
    }

    /// True when the hunt is over.
    func tick(_ m: Mind) -> Bool {
        let dt = m.clock - last; last = m.clock; left -= dt
        guard let t = target(m), m.sim.walker != nil else { return true }
        let u = m.room.unit, me = m.sim.groundRoot, to = t.at - me, far = simd_length(to) / u, dir = far > 0.02 ? to / (far * u) : forward(m.sim.headingAngle)
        let aim = atan2(dir.x, dir.y), err = abs(wrapAngle(aim - m.sim.headingAngle)), fast = simd_length(t.v)
        m.sim.gaze = (t.at, prey == .pointer ? 0.2 : 0.12)
        let idle = left <= 0 || strikes <= 0
        func walk(_ goal: V2, _ pace: Float) {
            // along the edge of the screen it takes the bends slowly, or it would swing out of the picture
            let edge = simd_distance(m.room.forCat(me), me) > 0.06 * u
            m.sim.walker!.goal = m.room.way(from: me, to: m.room.forCat(goal)); m.sim.walker!.pace = edge ? min(pace, 1.1) : pace
            let near = simd_distance(m.sim.walker!.goal!, me) < 0.3 * u; m.sim.walker!.facing = near ? aim : nil
        }
        switch phase {
        case .creep:
            m.sim.low = 1
            if idle { return true }
            if fast > 3.5 { phase = .run }
            else if far > 2.1, m.clock - since < 5 { walk(t.at - dir * 1.9 * u, far > 5 ? 2.4 : 0.75) }
            else if err > 0.2, m.clock - since < 7 { m.sim.walker!.goal = nil; m.sim.walker!.facing = aim }
            else { m.sim.walker!.halt(); m.sim.rest("Stalk"); phase = .stare(until: m.clock + m.dice.float(0.7, 1.9)) }
        case .stare(let until):
            if m.clock > until || fast > 3.5 {
                if far < 2.3, far > 0.9, err < 0.5 { pounce(m, t.at + t.v * 0.2 * u, dir) } else { m.sim.stand(); phase = .run }
            }
        case .run:
            m.sim.low = 0
            if idle { m.sim.walker!.halt(); return true }
            let soon = t.at + t.v * (0.18 + 0.05 * min(far, 4)) * u
            // up close it aims with the paw, from afar it simply runs
            walk(soon - dir * Effects.reach * u, clamp(1.6 + far * 1.5, 1.6, far > 5 && fast > 4 ? Walker.sprint : 5.6))
            if far < 0.74, err < 0.45 { strike(m, far) }
            else if far > 1.0, far < 1.9, err < 0.3, fast < 3, m.sim.speed > 0.8, m.dice.chance(dt * 1.6) { pounce(m, t.at + t.v * 0.2 * u, dir) }
            else if far < 1.1, m.sim.speed < 0.1, m.clock - since > 1.2, err < 0.5 { strike(m, far) }      // it lies where the cat cannot go
        case .strike(let until):
            guard m.clock > until || m.sim.mode == .motion else { return false }
            if m.sim.mode != .motion { m.sim.stand() }
            strikes -= 1; since = m.clock
            phase = !idle && fast < 0.5 && m.dice.chance(0.3) ? .creep : .run
        }
        return false
    }
    private func strike(_ m: Mind, _ far: Float) {
        m.sim.walker!.halt()
        let clip = m.dice.chance(0.2) ? "BothPaws" : m.dice.chance(0.5) ? "LeftPaw" : "RightPaw"
        m.sim.perform(clip); since = m.clock
        phase = .strike(until: m.clock + (clip == "BothPaws" ? 0.62 : 0.52) + m.dice.float(0, 0.35))
    }
    private func pounce(_ m: Mind, _ p: V2, _ dir: V2) {
        let u = m.room.unit, me = m.sim.groundRoot
        var to = m.room.forCat(p - dir * Effects.reach * u)
        let d = simd_distance(to, me) / u
        if d > 1.8 { to = me + (to - me) * (1.8 / d) }
        m.sim.low = 0; m.sim.walker!.halt()
        m.sim.leap("Pounce", to: to, top: 0.12 + 0.07 * min(d, 1.8)); since = m.clock
        phase = .strike(until: m.clock + 0.85 + m.dice.float(0, 0.4))
    }
}
