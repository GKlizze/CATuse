import CatCore
import Foundation
import simd
import Testing

private let asset = try! CatAsset.bundled()
private let step: Float = 1 / 120

/// Runs the simulation with a scripted pointer.
private final class Run {
    let sim = CatSim(asset: asset)
    var t: Float = 0
    var pointer: V2
    var overMenu = false, loading = false
    init(at p: V2 = V2(500, 500)) { pointer = p }

    @discardableResult func go(_ seconds: Float, dt: Float = step, path: ((Float) -> V2)? = nil, each: ((CatFrame) -> Void)? = nil) -> CatFrame {
        var last = CatFrame()
        let from = t
        while t < from + seconds {
            if let path { pointer = path(t - from) }
            last = sim.update(dt: dt, input: .init(pointer: pointer, overMenu: overMenu, loading: loading), time: Double(t))
            each?(last); t += dt
        }
        return last
    }
    /// Screen distance from the point under the paws to the pointer, in units.
    var miss: Float {
        let tip = sim.groundRoot + forward(sim.headingAngle) * Effects.reach * sim.unit
        return simd_distance(V2(tip.x, tip.y * Camera.sinP), pointer) / sim.unit
    }
}

@Suite struct Model {
    @Test func hasEveryClip() {
        for n in ["Idle", "Walk", "Run", "Sprint", "Sit", "Loading", "LieDown", "Sleep", "WakeUp", "LeftPaw", "RightPaw", "BothPaws",
                  "SpinAndFall", "PurrAndTurn", "Stretch", "Meow", "Roll", "DragHold", "DragWalk",
                  "Eat", "Sniff", "Groom", "Scratch", "Push", "Stalk", "Pounce", "Jump", "Carried"] {
            #expect(asset.actions[n] != nil, "missing \(n)")
        }
        #expect(asset.motions.count >= 60)
        #expect(asset.motions.contains { $0.name == "mm_idle" })
    }

    @Test func everyVertexIsBoundToBones() {
        let m = asset.mesh
        #expect(m.positions.count > 10_000)
        #expect(m.weights.allSatisfy { abs($0.sum() - 1) < 0.01 })
        #expect(m.joints.allSatisfy { Int($0.max()) < asset.rig.count })
    }

    @Test func loopsCloseWithoutAJump() {
        for c in asset.actions.values where c.loops {
            let a = asset.frame(c, at: 0, heading: 0).world, b = asset.frame(c, at: c.duration - 1e-4, heading: 0).world
            let gap = zip(a.pos, b.pos).map { simd_distance($0, $1) }.max()!
            #expect(gap < 0.03, "\(c.name) jumps by \(gap)")
        }
    }

    /// Gathered under the belly and stretched out: twice in every stride of a sprint no paw touches the ground.
    @Test func aSprintLeavesTheGroundTwice() {
        let c = asset.actions["Sprint"]!
        let air = (0..<c.frames - 1).map { k in
            let w = asset.frame(c, at: Float(k) / Clip.fps, heading: 0).world
            return asset.rig.legs.allSatisfy { w.pos[$0.foot].y > asset.rig.rest[$0.foot].y + 0.03 }
        }
        print("sprint in the air:", air.map { $0 ? "o" : "_" }.joined())
        #expect(air.indices.filter { air[$0] && !air[($0 + air.count - 1) % air.count] }.count == 2)
        #expect(air.filter { $0 }.count * 3 >= air.count)
    }

    @Test func facesAndMarksWorkForEveryClip() {
        for c in asset.actions.values {
            for k in 0...10 {
                let f = asset.frame(c, at: c.duration * Float(k) / 10, heading: 1)
                #expect(f.world.pos.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
                #expect(f.marks.allSatisfy { $0.at.x.isFinite && $0.at.y.isFinite })
            }
        }
    }
}

@Suite struct Maths {
    @Test func springDoesNotDependOnTheTimeStep() {
        var a = Spring1(0), b = Spring1(0)
        for _ in 0..<10 { a.update(1, halflife: 0.1, dt: 0.03) }
        for _ in 0..<300 { b.update(1, halflife: 0.1, dt: 0.001) }
        #expect(abs(a.x - b.x) < 1e-3)
    }

    @Test func springPredictsAMovingGoal() {
        var s = Spring<V2>(V2(3, -1), V2(0, 5)), g = V2(1, 1)
        let v = V2(4, -2), said = s.predict(g, movingAt: v, halflife: 0.1, dt: 0.3)
        for _ in 0..<3000 { g += v * 1e-4; s.update(g, halflife: 0.1, dt: 1e-4) }
        #expect(simd_distance(said.x, s.x) < 0.01)
    }

    @Test func inertializerHidesTheCut() {
        let a = asset.actions["Run"]!, b = asset.actions["Sit"]!
        var i = Inertializer(count: asset.rig.count)
        var before = Pose(rot: [], pos: [])
        for k in 0..<20 { before = i.apply(a.sample(Float(k) * step), dt: step) }
        i.transition(to: b.sample(0), next: b.sample(step), step: step)
        let after = i.apply(b.sample(0), dt: step)
        let raw = zip(before.rot, b.sample(0).rot).map { simd_length(toScaledAxis($0 * $1.inverse)) }.max()!
        let jump = zip(before.rot, after.rot).map { simd_length(toScaledAxis($0 * $1.inverse)) }.max()!
        #expect(raw > 0.5); #expect(jump < 0.25)
        for _ in 0..<200 { before = i.apply(b.sample(0), dt: step) }
        #expect(zip(before.rot, b.sample(0).rot).allSatisfy { simd_length(toScaledAxis($0 * $1.inverse)) < 0.01 })
    }

    @Test(arguments: [(26.0, 90.0, "hard"), (15.0, 40.0, "gentle"), (3.0, 200.0, "none"), (26.0, 8.0, "none")])
    func shake(speed: Double, width: Double, expected: String) {
        var d = ShakeDetector(), seen = "none"
        for k in 0..<360 {
            let t = Double(k) / 120, x = t < 1.2 ? sin(t * speed) * width : 0
            if let s = d.update(pointer: V2(Float(x), 0), time: t) { #expect(seen == "none", "reported twice"); seen = "\(s)" }
        }
        #expect(seen == expected)
    }

    @Test func aFastStraightMoveIsNotAShake() {
        var d = ShakeDetector()
        for k in 0..<240 { #expect(d.update(pointer: V2(Float(min(k, 40)) * 40, 0), time: Double(k) / 120) == nil) }
    }
}

@Suite(.serialized) struct Matching {
    let db = MotionDatabase(rig: asset.rig, clips: asset.motions)

    private func queries() -> [[SIMD8<Float>]] {
        (0..<40).map { k in
            let v = Float(k % 8), a = Float(k) * 0.3 - 6
            return db.query(current: (k * 97) % db.frameCount, trajectory: MotionDatabase.horizon.map {
                TrajectoryPoint(position: forward(a * $0) * v * $0, facing: forward(a * $0))
            })
        }
    }

    @Test func findsTheBestFrame() {
        for q in queries().prefix(12) {
            let found = db.search(q)
            var best = Float.infinity
            for r in db.ranges { for i in r.start..<r.start + r.searchable { best = min(best, db.cost(of: i, q)) } }
            #expect(abs(found.cost - best) < 1e-3)
        }
    }

    @Test func searchTakesLessThanAMillisecond() {
        let qs = queries()
        let clock = ContinuousClock()
        let times = qs.map { q in clock.measure { _ = db.search(q) } }.sorted()
        print("search: \(db.frameCount) frames, median \(times[times.count / 2]), worst \(times.last!)")
        #expect(times[times.count / 2] < .milliseconds(1))
    }
}

@Suite struct Behaviour {
    @Test func catchesUpWithThePointer() {
        let r = Run(); r.go(0.3)
        r.pointer = V2(900, 640); r.go(0.15)
        #expect(r.miss > 0.5, "the cat should lag at first")
        r.go(1.2)
        #expect(r.miss < 0.2)
        #expect(r.sim.speed < 0.05)
        #expect(r.sim.searches > 5)
    }

    /// Motion Matching has to pick a gait that fits the speed of the body.
    @Test(arguments: [60, 150, 300, 480] as [Float]) func gaitFollowsSpeed(speed: Float) {
        let r = Run(); r.go(0.3)
        var gait: Float = 0, body: Float = 0, n: Float = 0
        r.go(2.5, path: { V2(500 + $0 * speed, 500) }) { _ in
            if r.t > 1.3 { gait += r.sim.gaitSpeed; body += r.sim.speed; n += 1 }
        }
        print("pointer \(speed) pt/s: body \(body / n), clip \(gait / n) units/s")
        #expect(abs(gait / body - 1) < 0.3)
    }

    /// A long quick flick: ears flat, narrow eyes and a low tail while it lasts, and all of it gone after the stop.
    @Test(arguments: [V2(900, 0), V2(-800, 200), V2(300, 500), V2(0, -450)]) func aFlickBecomesASprint(by: V2) {
        let r = Run(); r.go(0.5)
        let from = r.pointer, rig = asset.rig
        var time: Float = 0, longest: Float = 0
        func inHead(_ w: WorldPose, _ p: V3) -> V3 { w.rot[rig.head].inverse.act(p - w.pos[rig.head]) }
        func tip(_ w: WorldPose, _ k: Int) -> V3 { inHead(w, w.pos[rig.earsUpper[k]] + w.rot[rig.earsUpper[k]].act(V3(0, 0.135, -0.025))) }
        func root(_ w: WorldPose, _ k: Int) -> V3 { inHead(w, w.pos[rig.earsLower[k]]) }
        let standing = tip(r.go(0.01).world, 0).y
        r.go(1.2, path: { from + by * smooth(0, 0.5, $0) }) { f in
            time = r.sim.gait.hasPrefix("mm_sprint") ? time + step : 0
            longest = max(longest, time)
            guard time > 0.12 else { return }
            #expect(f.eyes == .focused)
            for k in 0..<2 {
                let t = tip(f.world, k), b = root(f.world, k)
                #expect(t.y < standing - 0.12 && t.z < b.z - 0.05, "ear tip \(t), root \(b), standing \(standing)")
            }
            #expect(f.world.pos[rig.tail[11]].y < f.world.pos[rig.tail[0]].y, "tail up \(time) s into the sprint")
        }
        print("flick by \(by): sprint of \(longest) s")
        #expect(longest > 0.25)
        let f = r.go(0.6)
        #expect(f.eyes == .open); #expect(tip(f.world, 0).y > standing - 0.03)
        #expect(r.sim.gaitSpeed < 0.05, "still treading in \(r.sim.gait)")
        #expect(r.miss < 0.2)
    }

    /// Ordinary moves stay a walk or a run, steady ones and short ones.
    @Test func slowMovesNeverSprint() {
        for v in [V2(60, 0), V2(200, 0), V2(480, 0), V2(0, 150), V2(-150, -150)] {
            let r = Run(); r.go(0.3)
            r.go(2, path: { V2(500, 500) + v * $0 }) { _ in #expect(!r.sim.gait.hasPrefix("mm_sprint"), "at \(v) pt/s") }
        }
        for d in [V2(120, 0), V2(300, 0), V2(0, 150)] {
            let r = Run(); r.go(0.3)
            r.go(1.5, path: { V2(500, 500) + d * smooth(0, 0.5, $0) }) { _ in #expect(!r.sim.gait.hasPrefix("mm_sprint"), "over \(d) pt") }
        }
    }

    @Test(arguments: stride(from: 700, through: 1900, by: 150).map { Float($0) }) func neverWaversBetweenRunAndSprint(speed: Float) {
        let r = Run(); r.go(0.3)
        var last: Bool?, changes = 0
        r.go(3, path: { V2(500 + speed * ($0 + 0.01 * sin($0 * 9)), 500) }) { _ in
            let now = r.sim.gait.hasPrefix("mm_sprint")
            if let l = last, l != now { changes += 1 }
            last = now
        }
        #expect(changes <= 1, "\(changes) changes at \(speed) pt/s")
    }

    @Test(arguments: [40, 80, 150, 400] as [Float]) func everyPawKeepsStepping(speed: Float) {
        let r = Run(); r.go(0.3)
        var up = [false, false, false, false], steps = [0, 0, 0, 0]
        r.go(4, path: { V2(500 + $0 * speed, 500) }) { f in
            for k in 0..<4 {
                let j = asset.rig.legs[k].foot, h = f.world.pos[j].y - asset.rig.rest[j].y
                if h > 0.03, !up[k] { up[k] = true; steps[k] += 1 } else if h < 0.012 { up[k] = false }
            }
        }
        print("steps in 4 s at \(speed) pt/s: \(steps)")
        #expect(steps.min()! >= 5)
        #expect(steps.max()! - steps.min()! <= 3)
    }

    @Test(arguments: [40, 80, 150] as [Float]) func plantedFeetDoNotSlide(speed: Float) {
        let r = Run(); r.go(0.3)
        var last: [V2?] = Array(repeating: nil, count: 4), worst: Float = 0, held = 0, total = 0
        r.go(4, path: { V2(500 + $0 * speed, 500) }) { f in
            for k in 0..<4 {
                let p = f.world.pos[asset.rig.legs[k].foot], g = r.sim.groundRoot + V2(p.x, p.z) * r.sim.unit
                total += 1
                if r.sim.planted[k] { if let l = last[k] { worst = max(worst, simd_distance(l, g)) }; last[k] = g; held += 1 } else { last[k] = nil }
            }
        }
        print("walk \(speed) pt/s: planted \(held * 100 / total) %, worst slide \(worst) pt per frame")
        #expect(worst < 0.25)
        #expect(held * 100 / total > 25)
    }

    @Test(arguments: [(MouseButton.left, "LeftPaw", [0]), (.right, "RightPaw", [1]), (.middle, "BothPaws", [0, 1])])
    func clickSlapsThePointer(button: MouseButton, clip: String, paws: [Int]) {
        let r = Run(); r.go(0.5)
        r.sim.press(button)
        #expect(r.sim.mode == .action(clip))
        var hit: CatFrame?
        r.go(0.4, each: { f in if hit == nil, !f.marks.isEmpty { hit = f } })
        guard let f = hit else { Issue.record("no slap"); return }
        let to = (r.pointer - r.sim.screenRoot) / r.sim.unit
        for p in paws {
            let q = Camera.project(f.world.pos[asset.rig.legs[p].foot])
            #expect(simd_distance(q, V2(to.x, -to.y)) < 0.28, "paw \(p) is \(simd_distance(q, V2(to.x, -to.y))) away")
        }
        r.sim.release(); r.go(1.2)
        #expect(r.sim.mode == .motion)
    }

    @Test func dragHoldsUntilRelease() {
        let r = Run(); r.go(0.3); r.sim.press(.left)
        r.go(0.6, path: { V2(500 + $0 * 200, 500) })
        #expect(r.sim.mode == .drag)
        r.go(2); #expect(r.sim.mode == .drag)
        r.sim.release(); r.go(0.1); #expect(r.sim.mode == .motion)
    }

    @Test func scrollRollsAndStandsUp() {
        let r = Run(); r.go(0.3)
        for _ in 0..<30 { r.sim.scroll(8); r.go(1 / 60) }
        #expect(r.sim.mode == .roll)
        #expect(r.go(0.01).ball > 0.4)
        r.go(1.5)
        #expect(r.sim.mode == .motion); #expect(r.go(0.01).ball == 0)
    }

    @Test func restsSleepsAndWakes() {
        let r = Run()
        r.go(7, dt: 1 / 30); #expect(r.sim.mode == .rest("Sit"))
        r.go(13, dt: 1 / 30); #expect(r.sim.mode == .rest("Sleep"))
        r.pointer += V2(4, 0); r.go(0.05); #expect(r.sim.mode == .action("WakeUp"))
        r.go(3); #expect(r.sim.mode == .motion)
    }

    /// The body sits down at once and does not skate on the floor for long; only the tail takes its time.
    @Test func sitsDownAtOnce() {
        let r = Run(), rig = asset.rig
        r.sim.sitAfter = 1
        while r.sim.mode == .motion, r.t < 3 { r.go(step) }
        #expect(r.sim.mode == .rest("Sit"))
        let early = r.go(0.13).world, late = r.go(1).world
        for j in [rig.hips, rig.head] + rig.legs.map(\.foot) {
            #expect(simd_distance(early.pos[j], late.pos[j]) < 0.03, "\(rig.names[j]) still moves")
        }
    }

    @Test func showsLoadingWhileBusy() {
        let r = Run(); r.loading = true; r.go(2.5); #expect(r.sim.mode == .rest("Loading"))
        r.loading = false; r.go(0.1); #expect(r.sim.mode == .rest("Sit"))
    }

    @Test func volumeMakesItMeow() {
        let r = Run(); r.go(0.3); r.sim.volumeChanged(to: 0.8)
        #expect(r.sim.mode == .action("Meow"))
        #expect(r.go(0.5).mouth > 0.3)
    }

    /// A shaken cat lies on its back across the view: the head on one side, the tail on the other.
    @Test(arguments: [V2(900, 500), V2(100, 500), V2(500, 100), V2(500, 900)]) func fallsSideways(from: V2) {
        let r = Run(at: from); r.go(0.3); r.pointer = V2(500, 500); r.go(1)
        r.sim.perform("SpinAndFall")
        let w = r.go(2).world, rig = asset.rig
        let head = w.pos[rig.head], hips = w.pos[rig.hips]
        #expect(abs(head.x - hips.x) > 3 * abs(head.z - hips.z))
        #expect(rig.legs.allSatisfy { w.pos[$0.foot].y > hips.y })
    }

    @Test func shrinksOverMenus() {
        let r = Run(); r.go(0.5); let full = r.sim.unit
        r.overMenu = true; r.go(1); #expect(abs(r.sim.unit / full - 0.62) < 0.02)
        r.overMenu = false; r.go(1); #expect(abs(r.sim.unit / full - 1) < 0.02)
    }

    /// Random mouse for half a minute: nothing may blow up, and no joint may teleport.
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func survivesARandomMouse(seed: UInt64) {
        var s = seed &* 0x9E37_79B9_7F4A_7C15
        func rnd() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(s % 10_000) / 10_000 }
        let r = Run()
        var last: [V3] = [], worst: Float = 0, where_ = "", roll: Float = 0, trunk: Float = 0, bad = 0, down = false
        for _ in 0..<60 {
            let a = r.pointer, b = V2(rnd() * 1500, rnd() * 900), kind = Int(rnd() * 8), move = kind < 5
            switch kind {
            case 0: r.sim.press(.left); down = true
            case 1: r.sim.press(.right); down = true
            case 2: r.sim.scroll(60)
            case 6: r.sim.volumeChanged(to: rnd())
            default: break
            }
            let before = "\(r.sim.mode)"
            r.go(0.5, path: move ? { a + (b - a) * smooth(0, 0.35, $0) } : nil) { f in
                if f.world.pos.contains(where: { !($0.x + $0.y + $0.z).isFinite }) || f.skin.contains(where: { !$0.real.sum().isFinite }) { bad += 1 }
                if !last.isEmpty {
                    let d = zip(last, f.world.pos).map { simd_distance($0, $1) }.max()!
                    if r.sim.mode != .roll, before != "roll" { for j in [asset.rig.hips, asset.rig.head] { trunk = max(trunk, simd_distance(last[j], f.world.pos[j])) } }
                    if r.sim.mode == .roll || before == "roll" { roll = max(roll, d) } else if d > worst { worst = d; where_ = "\(before) -> \(r.sim.mode)" }
                }
                last = f.world.pos
            }
            if down { r.sim.release(); down = false }
        }
        print("random mouse \(seed): largest joint step \(worst) units per frame, in \(where_); while rolling \(roll); hips and head \(trunk)")
        #expect(bad == 0)
        // paws of a cat at full tilt cover up to 0.23 units in 1/120 s; the trunk never does
        #expect(max(worst, roll) < 0.25); #expect(trunk < 0.1)
    }

    /// Only a sitting cat rests on one flat base; every standing, running or striking pose keeps four separate paws.
    @Test func onlyASittingCatHasOneBase() {
        for (name, clip) in asset.actions {
            let amount = (0..<clip.frames).map { asset.rig.seat(asset.rig.world(clip.sample(Float($0) / Clip.fps))).amount }
            switch name {
            case "Sit", "Loading": #expect(amount.min()! > 0.95, "\(name) \(amount.min()!)")
            case "LieDown", "WakeUp", "Sleep": break
            default: #expect(amount.max()! == 0, "\(name) \(amount.max()!)")
            }
        }
        #expect(asset.frame(asset.actions["Loading"]!, at: 0, heading: 0).brow == 0)
        #expect(asset.frame(asset.actions["Sit"]!, at: 0, heading: 0).brow == 1)
    }
}
