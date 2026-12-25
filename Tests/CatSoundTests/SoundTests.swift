import CatCore
@testable import CatSound
import Foundation
import Testing

private let bank = try! SoundBank.bundled()
private func loud(_ x: [Float]) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(max(x.count, 1))).squareRoot() }

/// All of this happens without a loudspeaker.
@Suite struct Sound {
    private func speaker(_ v: Float = 1) -> Speaker { let s = Speaker(bank: bank, offline: true); s.set(volume: v); s.set(left: 0, width: 1000); return s }

    @Test func everySoundHasItsFiles() {
        for n in Noise.allCases {
            for x in bank.takes[n]! {
                let s = Double(x.count) / SoundBank.rate, peak = x.map(abs).max()!
                #expect(s > 0.05 && s < 1.6 && peak > 0.005 && peak < 0.95, "\(n): \(s) s, \(peak)")
                #expect(abs(x.first!) < 0.01 && abs(x.last!) < 0.01, "\(n) starts and ends in silence")
            }
        }
        // the strikes that come one after the other must not all sound alike
        for n in [Noise.pat, .step, .crunch, .scratch, .lick, .meow] { #expect(bank.takes[n]!.count >= 4) }
    }
    @Test func loopsHaveNoSeam() {
        for h in Hum.allCases {
            for rate in [Float(1), 0.87, 1.13] {
                let x = SoundBank.bend(bank.loops[h]!, by: rate, loop: true), steps = zip(x, x.dropFirst()).map { abs($0 - $1) }.sorted()
                #expect(abs(x[0] - x[x.count - 1]) <= steps[steps.count * 999 / 1000], "\(h) at \(rate)")
            }
        }
    }
    @Test func bendingChangesTheLength() {
        let x = bank.takes[.meow]![0]
        #expect(abs(Float(SoundBank.bend(x, by: 1.25).count) * 1.25 - Float(x.count)) < 3); #expect(SoundBank.bend(x, by: 1) == x)
    }
    @Test func comesFromWhereTheCatIs() {
        for (x, side) in [(Float(0), -1), (500, 0), (1000, 1)] as [(Float, Int)] {
            let s = speaker(); s.play(Cue(.meow, at: V2(x, 0))); let o = s.render(1.2), l = loud(o.left), r = loud(o.right)
            #expect(l > 0.003 && r > 0.003, "never in one ear only"); #expect(side == 0 ? abs(l / r - 1) < 0.02 : side < 0 ? l > r * 1.3 : r > l * 1.3)
        }
    }
    @Test func theVolumeCounts() {
        func hear(_ v: Float) -> Float { let s = speaker(v); s.play(Cue(.crash, at: V2(500, 0))); return loud(s.render(1).left) }
        #expect(hear(0) == 0); let q = hear(0.3), l = hear(1); #expect(q > 0 && l > q * 2)
        let s = speaker(); s.set(muted: true); s.play(Cue(.meow, at: .zero)); #expect(s.played == 0); s.set(muted: false); s.play(Cue(.meow, at: .zero)); #expect(s.played == 1)
    }
    @Test func keepsQuietDuringACall() {
        let s = speaker(); var call = false; s.needsQuiet = { call }
        s.hum([.purr: Tone(1, at: .zero)], dt: 1 / 60); s.play(Cue(.meow, at: .zero)); #expect(s.played == 1 && loud(s.render(2).left) > 0)
        call = true; s.play(Cue(.meow, at: .zero)); #expect(s.played == 1)
        for _ in 0..<60 { s.hum([.purr: Tone(1, at: .zero)], dt: 1 / 60); _ = s.render(1 / 60) }
        #expect(loud(s.render(0.2).left) == 0, "the purring stops too")
        call = false; _ = s.render(2); s.play(Cue(.meow, at: .zero)); #expect(s.played == 2)
    }
    @Test func theSameSoundNeedsAPause() {
        let s = speaker(); for _ in 0..<5 { s.play(Cue(.meow, at: .zero)) }; #expect(s.played == 1)
        _ = s.render(0.8); s.play(Cue(.meow, at: .zero)); s.play(Cue(.pat, at: .zero)); #expect(s.played == 3)
    }
    @Test func purringComesAndGoesSlowly() {
        let s = speaker(), cat: [Hum: Tone] = [.purr: Tone(1, at: V2(500, 0))]
        func run(_ h: [Hum: Tone], _ seconds: Double) -> [Float] { (0..<Int(seconds * 60)).flatMap { _ in s.hum(h, dt: 1 / 60); return s.render(1 / 60).left } }
        let on = run(cat, 2), off = run([:], 1.5)
        #expect(loud(Array(on[0..<2000])) < loud(Array(on[60000...])) * 0.6); #expect(loud(Array(on[60000...])) > 0.01)
        #expect(loud(Array(off.suffix(4000))) == 0)
        let jump = zip(on + off, (on + off).dropFirst()).map { abs($0 - $1) }.max()!; #expect(jump < 0.12, "no click: \(jump)")
    }
    @Test func aCrowdOfSoundsDoesNotDistort() {
        let s = speaker(); var top: Float = 0
        for i in 0..<240 {
            s.play(Cue([.crash, .meow, .thud, .pour, .pats, .scratch, .card][i % 7], at: V2(500, 0))); s.hum([.purr: Tone(1, at: V2(500, 0)), .clockwork: Tone(1, at: V2(500, 0))], dt: 1 / 60)
            let o = s.render(1 / 60); top = max(top, o.left.map(abs).max() ?? 0)
        }
        print("everything at once: loudest sample \(top)"); #expect(top < 1)
    }
    @Test func everyCatHasItsOwnVoice() {
        let black = Voice.pitch(coat: .black), ginger = Voice.pitch(coat: .orange), a = Voice.pitch(coat: .black, painted: "A1"), b = Voice.pitch(coat: .black, painted: "B2")
        #expect(ginger < black && a != b && a == Voice.pitch(coat: .orange, painted: "A1")); #expect(Voice.pitch(coat: .black, size: 96) < black)
        for i in 0..<200 { #expect((0.87...1.13).contains(Voice.pitch(coat: .black, painted: "cat\(i)"))) }
    }
    @Test func leavesTheDeviceAloneUntilItIsNeeded() { let s = Speaker(bank: bank); s.set(volume: 1); s.hum([:], dt: 1 / 60); #expect(!s.isRunning) }
}
