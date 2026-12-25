@testable import CatCore
@testable import CatRender
import simd
import Testing

private let asset = try! CatAsset.bundled()

/// How far the cat reaches into or through the walls of its box, in units, by part of the body; measured on its skin.
private func through(_ sim: CatSim, _ f: CatFrame, _ b: Thing) -> [String: Float] {
    let by = (sim.groundRoot - b.at) / sim.unit, back = yawQuat(b.heading).inverse, m = asset.mesh, r = asset.rig
    var out: [String: Float] = [:]
    for (i, p) in Picker.skinned(m, f.skin).enumerated() where p.y < Crate.high + b.y {
        let q = back.act(p + V3(by.x, -b.y, by.y))
        let far = max(abs(q.x) - Crate.half.x, abs(q.z) - Crate.half.y) + Crate.wall
        guard far > 0 else { continue }
        let k = (0..<4).max { m.weights[i][$0] < m.weights[i][$1] }!, n = r.names[Int(m.joints[i][k])]
        let part = n.hasPrefix("tail") ? "tail" : n == "head" || n.hasPrefix("ear") || n == "muzzle" ? "head" : n.hasPrefix("front") || n.hasPrefix("hind") ? "paws" : "trunk"
        out[part] = max(out[part] ?? 0, far)
    }
    return out
}

@Suite struct InTheBox {
    /// Whatever it does in there, no part of the cat goes through the cardboard.
    @Test(arguments: [Deed.box, .nap, .groom, .sit], [UInt64(1), 2]) func staysInside(deed: Deed, seed: UInt64) {
        do {
            let sim = CatSim(asset: asset), room = Room(seed: seed), mind = Mind(sim: sim, room: room, seed: seed)
            room.floors = [Floor(screen: V2(0, 30), V2(1400, 850))]; room.put(.box, at: V2(700, 1500))
            sim.setFree(at: V2(500, 1500)); var t: Float = 0, worst: [String: (Float, String)] = [:], measured = 0
            func go(_ s: Float) {
                let e = t + s
                while t < e {
                    let f = mind.update(dt: 1 / 60, pointer: V2(700, 300), time: Double(t)); t += 1 / 60
                    guard mind.boxed, sim.crate != nil, sim.mode != .action("Jump"), Int(t * 60) % 3 == 0 else { continue }
                    measured += 1
                    for (k, v) in through(sim, f, room[.box]!) where v > worst[k]?.0 ?? 0 { worst[k] = (v, "\(sim.mode) \(sim.clipAge) heading \(sim.headingAngle) at \(t)") }
                }
            }
            mind.start(.box); go(7); #expect(mind.boxed)
            mind.start(deed); go(8); if deed == .nap { #expect(sim.mode == .rest("Sleep")); mind.poke(); go(6) }
            #expect(measured > 150)
            print("BOX \(deed) \(seed): \(worst.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })")
            for (k, v) in worst { #expect(v.0 < 0.02, "\(k) goes through at \(v.1)") }
        }
    }
}
