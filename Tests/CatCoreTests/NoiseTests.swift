@testable import CatCore
import simd
import Testing

private let asset = try! CatAsset.bundled()

/// The cat as the pointer, with an ear on it.
private final class Ear {
    let sim = CatSim(asset: asset)
    var t: Float = 0, heard: [(t: Float, cue: Cue)] = [], at = V2(500, 500)
    init() { sim.onNoise = { [unowned self] in heard.append((t, $0)) }; go(0.2) }
    func go(_ s: Float, dt: Float = 1 / 60, path: ((Float) -> V2)? = nil) { let from = t; while t < from + s { if let path { at = path(t - from) }; _ = sim.update(dt: dt, input: .init(pointer: at), time: Double(t)); t += dt } }
    var names: [Noise] { heard.map(\.cue.noise) }
}
/// A cat of its own among its things.
private final class Den {
    let sim = CatSim(asset: asset), room = Room(seed: 7), mind: Mind
    var t: Float = 0, heard: [(t: Float, cue: Cue)] = [], at = V2(700, 300)
    init(seed: UInt64 = 1) {
        mind = Mind(sim: sim, room: room, seed: seed)
        room.floors = [Floor(screen: V2(0, 30), V2(1400, 850))]; for k in ThingKind.allCases { room.put(k, at: room.home(k)) }
        sim.setFree(at: room.forCat(V2(700, 700 / Camera.sinP)))
        sim.onNoise = { [unowned self] in heard.append((t, $0)) }
    }
    func go(_ s: Float, each: (() -> Void)? = nil) { let from = t; while t < from + s { _ = mind.update(dt: 1 / 60, pointer: at, time: Double(t)); each?(); t += 1 / 60 } }
    func rest() { mind.begin(.sit, [mind.stay("Sit", 900)]) }
    func count(_ n: Noise) -> Int { heard.filter { $0.cue.noise == n }.count }
}

@Suite struct Noises {
    @Test func everySoundFallsIntoItsClip() throws {
        for (name, c) in asset.actions {
            for loud in [true, false] {
                let (every, list) = Effects.beats(name, loud: loud)
                if let e = every { #expect(abs(e - c.duration) < 0.02, "\(name) goes round in \(c.duration) s") }
                for b in list { #expect(b.time > 0 && b.time < c.duration && b.gain > 0 && b.gain <= 1, "\(name) at \(b.time)") }
            }
        }
        for loud in [true, false] { for b in Effects.beats("Meow", loud: loud).list { #expect(Effects.face("Meow", b.time + 0.12).mouth > 0.5, "speaks with its mouth open") } }
    }
    /// Neither the frame rate nor going round makes a sound come twice or get lost.
    @Test(arguments: [Float(1.0 / 144), 1.0 / 60, 1.0 / 31, 0.05]) func nothingIsLostBetweenPictures(dt: Float) {
        var n = 0, t: Float = 0
        while t < 9.6 - 1e-3 { let b = min(t + dt, 9.6); n += Effects.noises("Eat", after: t, upTo: b).count; t = b }
        #expect(n == 36)
    }
    @Test func pawsAreHeardWhenTheyStrike() {
        let e = Ear()
        e.sim.press(.left); e.go(0.1); #expect(e.heard.isEmpty); e.sim.release(); e.go(1)
        #expect(e.names == [.pat])
        e.sim.press(.middle); e.sim.release(); e.go(1.2); #expect(e.names == [.pat, .pats])
    }
    @Test func loudAndQuietMeows() {
        let e = Ear()
        e.sim.volumeChanged(to: 0.9); e.go(2); #expect(e.names == [.meow])
        e.heard = []; e.sim.volumeChanged(to: 0.2); e.go(2); #expect(e.names == [.mew, .mew])
        e.heard = []; e.sim.volumeChanged(to: 0.9); e.go(0.9); e.sim.volumeChanged(to: 0.95); e.go(2); #expect(e.names == [.meow, .meow], "turned up once more, it says so once more")
    }
    @Test func aPointerIsQuietOnItsFeet() {
        let e = Ear(); e.go(4) { t in V2(500 + 350 * sin(t * 4), 500) }
        #expect(e.heard.isEmpty)
    }
    @Test func draggingAndRolling() {
        let e = Ear(); let o = e.at
        e.sim.press(.left); e.go(0.7) { t in o + V2(t * 300, 0) }; e.sim.release(); e.go(0.3)
        #expect(e.names.contains(.rub) && e.names.last == .drop)
        #expect(e.sim.hums.isEmpty)
        for _ in 0..<30 { e.sim.scroll(9); e.go(1.0 / 60) }
        #expect((e.sim.hums[.tumble]?.gain ?? 0) > 0.3); e.go(2); #expect(e.sim.hums.isEmpty)
    }
    @Test func sleepIsHeardForAWhileOnly() {
        let d = Den(); d.mind.begin(.nap, [d.mind.stay("LieDown", 200)]); d.go(6)
        #expect((d.sim.hums[.sleep]?.gain ?? 0) > 0.9); d.go(20); #expect(d.sim.hums.isEmpty)
    }
    @Test func purrsWhileItIsStroked() {
        let d = Den(); d.rest(); d.go(1.5); #expect(d.sim.hums[.purr] == nil); d.mind.needs.bored = 0           // or it would rather chase the hand
        d.go(3) { d.at = d.sim.screenRoot + V2(16 * sin(d.t * 15), -30) }
        #expect((d.sim.hums[.purr]?.gain ?? 0) > 0.8)
        d.at = V2(60, 60); d.go(3.5); #expect((d.sim.hums[.purr]?.gain ?? 0) < 0.05)
    }
    @Test func thingsSoundLikeThemselves() {
        let d = Den(); d.rest(); d.go(1); d.heard = []
        for (k, n) in [(ThingKind.ball, Noise.wool), (.mouse, .toy), (.bowl, .clink), (.box, .card), (.post, .wood), (.plant, .clay)] {
            let p = d.room.screen(d.room[k]!); d.room.grab(k, at: p); d.room.drag(to: p + V2(0, -8)); d.go(0.5)
            #expect(d.count(n) == 0, "\(k) is silent in the hand"); d.room.letGo(); d.go(0.4)
            #expect(d.heard.first { $0.cue.noise == n }.map { $0.cue.gain > 0.5 } == true, "\(k) is put down"); d.heard = []
        }
        d.room.tap(.bowl); #expect(d.count(.pour) == 1)
        d.room.tap(.mouse); #expect(d.count(.windup) == 1); d.rest(); d.go(1); #expect((d.mind.hums[.clockwork]?.gain ?? 0) > 0.9); d.rest(); d.go(5); #expect(d.mind.hums[.clockwork] == nil)
        d.heard = []; d.room.push(3, from: d.room[.plant]!.at + V2(50, 0)); d.go(2); #expect(d.count(.crash) == 1)
        d.heard = []; d.room.tap(.plant); d.go(1); #expect(d.count(.clay) == 1, "back on its foot")
    }
}

/// Five minutes of a cat that lives its own life, listened to.
@Suite struct LivingAloud {
    @Test(arguments: [UInt64(1), 2, 3]) func isGoodCompany(seed: UInt64) {
        let d = Den(seed: seed); var hums: [Hum: Float] = [:], silent: Float = 0, last: Float = 0
        d.sim.onNoise = { [unowned d] c in d.heard.append((d.t, c)); silent = max(silent, d.t - last); last = d.t }
        d.go(300) { for h in d.mind.hums.keys { hums[h, default: 0] += 1 / 60 } }
        let voice = d.heard.filter { $0.cue.noise.isVoice }.count
        var busiest = 0; for (i, x) in d.heard.enumerated() { busiest = max(busiest, d.heard[i...].prefix { $0.t < x.t + 1 }.count) }
        let kinds = Set(d.heard.map(\.cue.noise))
        print("seed \(seed): \(d.heard.count) sounds of \(kinds.count) kinds, voice \(voice), busiest second \(busiest), longest silence \(Int(silent)) s, hums \(hums.map { "\($0.key.rawValue) \(Int($0.value))" }.sorted())")
        #expect(voice <= 25, "a cat that talks all the time is a nuisance"); #expect(kinds.count >= 6); #expect(busiest <= 32)
        #expect(d.heard.allSatisfy { $0.cue.gain > 0 && $0.cue.gain <= 1 && $0.cue.at.x > -50 && $0.cue.at.x < 1450 })
    }
}
