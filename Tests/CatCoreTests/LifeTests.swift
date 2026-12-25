@testable import CatCore
import Foundation
import simd
import Testing

private let asset = try! CatAsset.bundled()

/// A cat with its things on one screen of 1400 x 850 points, and a pointer that follows a script.
private final class Home {
    let sim = CatSim(asset: asset), room = Room(seed: 7), mind: Mind
    var t: Float = 0, pointer = V2(700, 300)
    let screen = (min: V2(0, 30), max: V2(1400, 850))
    init(seed: UInt64 = 1, things: [ThingKind] = ThingKind.allCases) {
        mind = Mind(sim: sim, room: room, seed: seed)
        room.floors = [Floor(screen: screen.min, screen.max)]
        for k in things { room.put(k, at: room.home(k)) }
        sim.setFree(at: room.forCat(V2(700, 700 / Camera.sinP)))
        go(0.05)
    }
    @discardableResult func go(_ seconds: Float, dt: Float = 1 / 60, path: ((Float) -> V2)? = nil, until: (() -> Bool)? = nil, each: ((CatFrame) -> Void)? = nil) -> CatFrame {
        var f = CatFrame(); let from = t
        while t < from + seconds {
            if let path { pointer = path(t - from) }
            f = mind.update(dt: dt, pointer: pointer, time: Double(t)); each?(f); t += dt
            if until?() == true { break }
        }
        return f
    }
    func far(_ p: V2) -> Float { simd_distance(p, sim.groundRoot) / room.unit }
    /// Calm wishes: nothing drives the cat anywhere.
    func content() { mind.needs = Needs(); mind.needs.hunger = 0; mind.needs.bored = 0; mind.needs.lonely = 0; mind.needs.claws = 0; mind.needs.tired = 0 }
}

@Suite struct Walking {
    @Test func arrivesFromEverywhereAndLooksWhereItShould() {
        for k in 0..<24 {
            for pace in [Walker.walk, Walker.trot, Walker.gallop, Walker.sprint] {
                var w = Walker(at: .zero, course: 0.7), t: Float = 0, long: Float = 0, last = w
                let a = Float(k) * 0.55, d = 0.3 + Float(k % 6) * 1.7
                w.goal = forward(a) * d * 72; w.facing = -a; w.pace = pace
                while !w.arrived(72), t < 30 {
                    last = w; w.step(1 / 60, unit: 72); t += 1 / 60; long += simd_distance(w.at, last.at) / 72
                    #expect(w.speed < pace + 0.01 && abs(w.speed - last.speed) < 1.0)
                }
                #expect(t < 2.5 + 1.6 * d / pace + 1.5, "took \(t) s for \(d) units at \(pace)")
                #expect(long < d * 1.5 + 0.8, "walked \(long) for \(d)")
            }
        }
    }
    @Test func theForecastComesTrue() {
        var w = Walker(at: V2(100, 100), course: 1); w.goal = V2(600, 300); w.pace = 3
        for _ in 0..<40 { w.step(1 / 60, unit: 72) }
        let said = w.ahead([0.35], unit: 72)[0], from = w
        for _ in 0..<21 { w.step(1 / 60, unit: 72) }
        let d = (w.at - from.at) / 72, c = cos(from.course), s = sin(from.course)
        #expect(simd_distance(said.position, V2(d.x * c - d.y * s, d.x * s + d.y * c)) < 0.01)
    }
    /// Paws that stand do not slide, and the gait fits the speed.
    @Test(arguments: [Walker.walk, Walker.brisk, Walker.trot]) func walksOnItsOwnPaws(pace: Float) {
        let h = Home(things: []); h.content()
        h.mind.begin(.wander, [h.mind.go(pace) { _ in .init(at: V2(1300, 1700), facing: nil) }])
        var last: [V2?] = Array(repeating: nil, count: 4), worst: Float = 0, gait: Float = 0, body: Float = 0
        h.go(1.2)
        h.go(2) { f in
            for k in 0..<4 {
                let p = f.world.pos[asset.rig.legs[k].foot], g = h.sim.groundRoot + V2(p.x, p.z) * h.room.unit
                if h.sim.planted[k] { if let l = last[k] { worst = max(worst, simd_distance(l, g)) }; last[k] = g } else { last[k] = nil }
            }
            gait += h.sim.gaitSpeed; body += h.sim.speed
        }
        print("free walk at \(pace): body \(body / 120), clip \(gait / 120), slide \(worst) pt")
        #expect(worst < 0.4); #expect(abs(gait / body - 1) < 0.3)
    }
}

@Suite struct Things {
    private func room() -> Room {
        let r = Room(seed: 3); r.floors = [Floor(screen: V2(0, 30), V2(1400, 850))]
        for k in ThingKind.allCases { r.put(k, at: r.home(k)) }
        return r
    }
    private func run(_ r: Room, _ s: Float, _ f: ((Float) -> Void)? = nil) { var t: Float = 0; while t < s { f?(t); r.update(1 / 60); t += 1 / 60 } }

    @Test func everythingFitsOnTheFloorAndStaysApart() {
        let r = room(); run(r, 3)
        for t in r.things.values {
            #expect(simd_distance(r.inside(t.at, radius: t.kind.radius, height: t.kind.height), t.at) < 1)
            for o in r.things.values where o.kind != t.kind { #expect(simd_distance(o.at, t.at) / r.unit > (o.kind.radius + t.kind.radius) * 0.98, "\(o.kind) in \(t.kind)") }
        }
    }
    @Test func aThrownBallFliesBouncesAndComesToRest() {
        let r = room(), from = r.screen(r[.ball]!)
        r.grab(.ball, at: from)
        run(r, 0.25) { t in r.drag(to: from + V2(-1200 * t, -300 * t)) }
        #expect(r[.ball]!.held && r[.ball]!.y > 0.1)
        r.letGo()
        #expect(r[.ball]!.speed > 5)
        let before = r[.ball]!.turn
        run(r, 20) { _ in
            let b = r[.ball]!
            #expect(simd_distance(r.inside(b.at, radius: 0.14, height: 0.28), b.at) < 1 && b.y < 0.6)
        }
        #expect(!r[.ball]!.isMoving); #expect(before != r[.ball]!.turn)
        let far = zip(r.thread, r.thread.dropFirst()).map { simd_distance($0.at, $1.at) / r.unit }.max()!
        #expect(far < Room.threadStep * 1.01 && r.thread[0].at == r[.ball]!.at)
    }
    @Test func aClickDoesWhatTheThingIsFor() {
        let r = room(); var seen: [String] = []
        r.onEvent = { seen.append("\($0)") }
        func click(_ k: ThingKind) { r.grab(k, at: r.screen(r[k]!)); r.letGo() }
        r.edit(.bowl) { $0.fill = 0 }; click(.bowl); #expect(r[.bowl]!.fill == 1)
        let m = r[.mouse]!.at; click(.mouse); run(r, 1); #expect(simd_distance(m, r[.mouse]!.at) > 60); run(r, 6); #expect(!r[.mouse]!.isMoving)
        click(.ball); #expect(r[.ball]!.speed > 3)
        r.push(2.6, from: r[.plant]!.at - V2(50, 0)); run(r, 2)
        #expect(r[.plant]!.isTipped && r[.plant]!.spilled == 1 && seen.contains("fell"))
        click(.plant); run(r, 2); #expect(!r[.plant]!.isTipped && r[.plant]!.spilled == 0 && !r[.plant]!.isMoving)
    }
    @Test func aLightPushOnlyRocksThePlant() {
        let r = room(); r.push(0.4, from: r[.plant]!.at - V2(50, 0)); var most: Float = 0
        run(r, 3) { _ in most = max(most, r[.plant]!.lean.x) }
        #expect(most > 0.02 && most < 0.3 && r[.plant]!.lean.x == 0)
    }
    @Test func theWayLeadsAroundHeavyThings() {
        let r = room(), b = r[.box]!.at, a = b - V2(300, 0), z = b + V2(70, 0) - V2(0, 400)
        for (from, to) in [(a, z), (z, a), (b - V2(0, 500), b - V2(500, 0))] {
            var w = Walker(at: from, course: 0), near: Float = 9, t: Float = 0; w.pace = 3
            while simd_distance(w.at, to) > 8, t < 12 { w.goal = r.way(from: w.at, to: to); w.step(1 / 60, unit: r.unit); near = min(near, simd_distance(w.at, b) / r.unit); t += 1 / 60 }
            #expect(t < 12); #expect(near > 0.55, "\(near)")
        }
    }
    @Test func placesSurviveARestart() throws {
        let r = room(); r.push(2.6, from: r[.plant]!.at - V2(50, 0)); r.eat(0.4); r.remove(.post); run(r, 2)
        let saved = try JSONDecoder().decode([Room.Saved].self, from: JSONEncoder().encode(r.saved))
        let q = Room(seed: 1); q.floors = r.floors; q.restore(saved)
        #expect(q.saved == r.saved && q[.post] == nil && q[.plant]!.isTipped && abs(q[.bowl]!.fill - 0.6) < 0.01)
        // on a smaller screen everything moves inside
        q.floors = [Floor(screen: V2(0, 30), V2(800, 500))]
        #expect(q.things.values.allSatisfy { $0.at.x < 800 && $0.at.y * Camera.sinP < 500 })
    }
}

@Suite struct Living {
    /// Twelve minutes with nobody at the mouse: the cat finds everything to do by itself, goes nowhere it should not, and never jerks.
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func keepsBusyByItself(seed: UInt64) {
        let h = Home(seed: seed), rig = asset.rig
        var time: [Deed: Float] = [:], last: [V3] = [], lastRoot = h.sim.groundRoot, worst: Float = 0, trunk: Float = 0, struck: Float = 0, place = "", where_: [String: Float] = [:], out: Float = 0, jump: Float = 0, moving: Float = 0, bad = 0
        h.go(720, dt: 1 / 60, each: { f in
            time[h.mind.deed, default: 0] += 1 / 60
            if h.sim.speed > 0.2 { moving += 1 / 60 }
            if f.world.pos.contains(where: { !($0.x + $0.y + $0.z).isFinite }) { bad += 1 }
            let r = h.sim.groundRoot
            jump = max(jump, simd_distance(r, lastRoot) / h.room.unit); lastRoot = r
            out = max(out, simd_distance(h.room.forCat(r), r) / h.room.unit)
            if !last.isEmpty {
                let d = zip(last, f.world.pos).map { simd_distance($0, $1) }.max()!
                if d > worst { worst = d; place = "\(h.mind.deed) \(h.sim.mode) at \(h.t)" }
                for j in [rig.hips, rig.head] {
                    let s = simd_distance(last[j], f.world.pos[j])
                    // the head goes with a swat, as it always did after a click; nothing else may be that quick
                    if case .action(let n) = h.sim.mode, n.hasSuffix("Paw") || n.hasSuffix("Paws") { struck = max(struck, s) } else { trunk = max(trunk, s) }
                    if s > 0.11 { let k = "\(h.sim.mode) \((h.sim.clipAge * 20).rounded() / 20) \(j == rig.head ? "head" : "hips")"; where_[k] = max(where_[k] ?? 0, s) }
                }
            }
            last = f.world.pos
        })
        print("seed \(seed): moving \(Int(moving / 7.2)) %,", time.sorted { $0.value > $1.value }.map { "\($0.key) \(Int($0.value))" }.joined(separator: ", "))
        print("   fastest joint \(worst) units a picture in \(place); trunk \(trunk) \(where_.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key): \($0.value)" }); root \(jump); outside by \(out)")
        #expect(bad == 0); #expect(time.count >= 8)
        #expect(worst < 0.40); #expect(trunk < 0.13); #expect(struck < 0.20); #expect(jump < 0.20); #expect(out < 0.3)
        #expect(moving > 60 && moving < 500)
        #expect(time[.hunt] == nil, "nobody moved the pointer")
    }
    /// The pointer never stops, but the cat has other things to do as well.
    @Test func chasesThePointerOnlyWhenItWants() {
        var chasing: Float = 0, times = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let h = Home(seed: seed); var was = false
            // somebody works: the pointer moves for three seconds, then rests for three
            h.go(300, dt: 1 / 60, path: { let k = floor($0 / 6) * 3 + min($0.truncatingRemainder(dividingBy: 6), 3); return V2(700 + 500 * sin(k * 1.1), 500 + 250 * sin(k * 0.7)) }) { _ in
                let now = h.mind.deed == .hunt
                if now { chasing += 1 / 60 }; if now, !was { times += 1 }; was = now
            }
        }
        print("chased the pointer \(times) times, \(Int(chasing / 9)) % of the time")
        #expect(times >= 6); #expect(chasing / 900 < 0.35)
    }
    @Test func aContentCatIgnoresThePointer() {
        let h = Home(); h.content()
        h.go(20, path: { V2(700 + 200 * sin($0 * 5), 640) }) { _ in h.content(); #expect(h.mind.deed != .hunt) }
    }
    @Test func aBoredCatPouncesOnThePointer() {
        let h = Home(); var hit = false
        h.sim.onStrike = { _, at, _ in hit = hit || simd_distance(at, V2(h.pointer.x, h.pointer.y / Camera.sinP)) < 0.6 * h.room.unit }
        h.pointer = V2(600, 640); h.mind.start(.hunt)
        h.go(12)
        #expect(hit)
    }
    @Test func eatsWhenTheBowlIsFilled() {
        let h = Home(); h.room.edit(.bowl) { $0.fill = 0 }; h.content(); h.mind.needs.hunger = 0.8
        h.room.tap(.bowl); #expect(h.mind.deed == .eat)
        var nose = Float.infinity
        h.go(30) { f in
            guard h.sim.mode == .rest("Eat"), h.sim.clipAge > 1 else { return }
            let m = asset.rig.names.firstIndex(of: "muzzle")!, p = f.world.pos[m] + f.world.rot[m].act(V3(0, 0, 0.06)), g = h.sim.groundRoot + V2(p.x, p.z) * h.room.unit
            nose = min(nose, simd_distance(g, h.room[.bowl]!.at) / h.room.unit)
        }
        #expect(nose < 0.12, "the nose is \(nose) from the middle of the bowl")
        #expect(h.room[.bowl]!.fill < 0.9 && h.mind.needs.hunger < 0.3)
    }
    @Test func begsAtAnEmptyBowl() {
        let h = Home(); h.room.edit(.bowl) { $0.fill = 0 }; h.content(); h.mind.needs.hunger = 1
        var meow = false
        h.go(60, until: { meow }) { _ in meow = meow || (h.mind.deed == .beg && h.sim.mode == .action("Meow")) }
        #expect(meow)
    }
    @Test func jumpsIntoTheBoxAndOut() {
        let h = Home(); h.mind.start(.box)
        h.go(30, until: { h.mind.boxed && h.sim.mode == .rest("Sit") })
        #expect(h.mind.boxed && h.far(h.room[.box]!.at) < 0.05 && h.mind.together == .box)
        // it rides along when the box is moved
        let p = h.room.screen(h.room[.box]!); h.room.grab(.box, at: p)
        h.go(0.6, path: { p + V2(-500 * $0, -60 * $0) }) { _ in h.room.drag(to: h.pointer) }
        h.room.letGo(); h.go(0.5)
        #expect(h.far(h.room[.box]!.at) < 0.05 && h.mind.boxed)
        // called while the pointer lies on the box itself, it comes out and stands next to it, not in its wall
        h.mind.call(); h.go(6)
        print("called out of the box: \(h.far(h.room[.box]!.at)) from its middle, box radius \(ThingKind.box.radius)")
        #expect(!h.mind.boxed && h.sim.perch == 0 && h.far(h.room[.box]!.at) > ThingKind.box.radius + 0.2)
    }
    @Test func comesWhenCalled() {
        for x in [100, 1300] as [Float] {
            let h = Home(); h.pointer = V2(x, 400); h.mind.call(); h.go(9)
            #expect(h.far(V2(x, 400 / Camera.sinP)) < 1.1, "\(h.far(V2(x, 400 / Camera.sinP)))")
        }
    }
    @Test func throwsThePlantOver() {
        let h = Home(); h.mind.start(.mischief); h.go(40, until: { h.room[.plant]!.isTipped })
        #expect(h.room[.plant]!.isTipped)
    }
    @Test func sharpensItsClawsOnThePost() {
        let h = Home(); h.mind.start(.scratch); h.go(30, until: { h.sim.mode == .rest("Scratch") && h.sim.clipAge > 1 })
        #expect(h.sim.mode == .rest("Scratch"))
        let f = h.go(0.02), post = (h.room[.post]!.at - h.sim.groundRoot) / h.room.unit
        for l in asset.rig.legs.prefix(2) {
            let p = f.world.pos[l.foot], d = simd_distance(V2(p.x, p.z), post)
            #expect(d > 0.10 && d < 0.20, "a paw \(d) from the post")
        }
    }
    @Test func purrsWhenStroked() {
        let h = Home(); h.content(); h.mind.start(.sit); h.go(2.5)
        let f = h.go(1.2, path: { h.sim.screenRoot + V2(24 * sin($0 * 10), -34) })
        #expect(h.sim.love == 1 && f.marks.contains { $0.shape == .heart })
        h.go(3, path: { _ in V2(50, 100) }); #expect(h.sim.love == 0)
        // one quick pass over the cat is not stroking
        let g = Home(); g.content(); g.mind.start(.sit); g.go(2.5); let at = g.sim.screenRoot
        g.go(0.3, path: { at + V2(-150 + 1000 * $0, -30) }) { _ in #expect(g.sim.love == 0) }
    }
    @Test func canBeCarriedAndPutIntoTheBox() {
        let h = Home(); h.pointer = h.sim.screenRoot; h.mind.grab()
        let box = h.room.screen(h.room[.box]!), from = h.pointer
        h.go(1.2, path: { from + (box - V2(0, 60) - from) * smooth(0, 0.8, $0) }) { _ in #expect(h.mind.deed == .held) }
        #expect(h.sim.height > 0.2)
        h.mind.letGo(); h.go(2)
        #expect(h.mind.boxed && abs(h.sim.height - Mind.cushion) < 0.01)
    }
    @Test func waitsInTheCornerWhileSomebodyPaints() {
        let h = Home(); h.mind.waitAt = V2(300, 500); h.go(8)
        #expect(h.far(V2(300, 500 / Camera.sinP)) < 0.3 && h.sim.mode == .rest("Sit"))
        h.go(20, path: { V2(700 + 300 * sin($0 * 5), 500) }); #expect(h.far(V2(300, 500 / Camera.sinP)) < 0.3)
        h.mind.waitAt = nil; h.go(60); #expect(h.far(V2(300, 500 / Camera.sinP)) > 0.5)
    }
    @Test func becomesThePointerAgain() {
        let h = Home(); h.go(3); h.sim.serve()
        var t = Double(h.t)
        for _ in 0..<180 { _ = h.sim.update(dt: 1 / 60, input: .init(pointer: V2(900, 500)), time: t); t += 1 / 60 }
        let tip = h.sim.groundRoot + forward(h.sim.headingAngle) * Effects.reach * h.sim.unit
        #expect(simd_distance(V2(tip.x, tip.y * Camera.sinP), V2(900, 500)) < 0.25 * h.sim.unit)
    }
    /// Things may vanish or move at any moment.
    @Test(arguments: [5, 6, 7] as [UInt64]) func survivesARestlessOwner(seed: UInt64) {
        let h = Home(seed: seed); var d = Dice(seed)
        for _ in 0..<120 {
            let k = ThingKind.allCases.randomElement(using: &d)!
            switch Int(d.float(0, 9)) {
            case 0: h.room.remove(k)
            case 1, 2: h.room.put(k, at: V2(d.float(0, 1400), d.float(80, 2300)))
            case 3: h.room.tap(k)
            case 4: h.pointer = h.sim.screenRoot; h.mind.grab(); let a = h.pointer, b = V2(d.float(0, 1400), d.float(30, 850)); h.go(0.5, path: { a + (b - a) * $0 * 2 }); h.mind.letGo()
            case 5: h.mind.start(Deed.allCases.filter { $0 != .held }.randomElement(using: &d)!)
            case 6: if let t = h.room[k] { let a = h.room.screen(t), b = V2(d.float(0, 1400), d.float(30, 850)); h.room.grab(k, at: a); h.go(0.4, path: { a + (b - a) * $0 * 2.5 }) { _ in h.room.drag(to: h.pointer) }; h.room.letGo() }
            case 7: h.mind.poke()
            default: h.mind.call()
            }
            h.go(d.float(0.1, 3)) { f in #expect(f.world.pos.allSatisfy { ($0.x + $0.y + $0.z).isFinite } && h.sim.groundRoot.x.isFinite) }
            #expect(!h.mind.boxed || h.room[.box] != nil)
        }
        h.go(30)
        #expect(simd_distance(h.room.forCat(h.sim.groundRoot), h.sim.groundRoot) < 0.4 * h.room.unit)
        #expect(h.mind.boxed || h.sim.height == 0, "hangs \(h.sim.height) above the floor")
    }
}

/// The loose end of the yarn.
@Suite struct Yarn {
    private func room() -> Room { let r = Room(seed: 2); r.floors = [Floor(screen: V2(0, 30), V2(1400, 850))]; r.put(.ball, at: V2(700, 1500)); return r }
    /// Middle of the ball on the screen, as it is drawn.
    private func middle(_ r: Room) -> V2 { let b = r[.ball]!; return r.screen(b) - V2(0, 0.14 * Camera.cosP * r.unit) }

    @Test func startsAtTheBallWhereverItIs() {
        let r = room(); var p = r.screen(r[.ball]!); r.grab(.ball, at: p)
        for k in 0..<240 { p += V2(3 * sin(Float(k) * 0.05), -0.8); r.drag(to: p); r.update(1 / 60); #expect(simd_distance(r.threadOnScreen[0], middle(r)) < 1) }
        r.letGo(); for _ in 0..<200 { r.update(1 / 60); #expect(simd_distance(r.threadOnScreen[0], middle(r)) < 1) }
    }
    @Test func hangsDownToTheFloor() {
        let r = room(); var p = r.screen(r[.ball]!); r.grab(.ball, at: p)
        for _ in 0..<120 { p.x += 2; r.drag(to: p); r.update(1 / 60) }
        for _ in 0..<120 { r.drag(to: p); r.update(1 / 60) }
        let t = r.thread
        #expect(t[0].y > 0.35 && t.last!.y < 0.03, "from the hand to the floor"); #expect(zip(t, t.dropFirst()).allSatisfy { $0.y >= $1.y - 0.001 })
        for (a, b) in zip(t, t.dropFirst()) { let d = (b.at - a.at) / r.unit; #expect(simd_length(V3(d.x, b.y - a.y, d.y)) < 0.125, "it does not stretch") }
        #expect(simd_distance(t[2].at, t[0].at) / r.unit < 0.12, "at rest it hangs straight down")
    }
}
