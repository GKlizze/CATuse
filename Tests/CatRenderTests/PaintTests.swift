@testable import CatCore
@testable import CatRender
import Foundation
import Metal
import simd
import Testing

private let asset = try! CatAsset.bundled()
private let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()

/// The resting cat as the painting window shows it.
private func picker(_ heading: Float, _ pitch: Float = 0.2) -> Picker {
    let p = Picker(mesh: asset.mesh)
    p.pose(asset.frame(asset.actions["Idle"]!, at: 0, heading: heading).skin, pitch: pitch)
    return p
}

@Suite struct Layout {
    /// Coats are painted for this very layout; a model that is laid out differently would scramble every coat ever saved.
    @Test func savedCoatsStillFit() { #expect(asset.mesh.layout == "a5f0b1631a7a7b45") }
    @Test func everyVertexHasItsOwnPlace() {
        let m = asset.mesh
        #expect(m.uvs.count == m.positions.count)
        #expect(m.uvs.allSatisfy { $0.min() >= 0 && $0.max() <= 1 })
        // pieces never share a texel, or one stroke would show up in two places
        let n = 512
        var owner = [Bool](repeating: false, count: n * n), shared = 0, covered = 0
        for t in stride(from: 0, to: m.indices.count, by: 3) {
            let a = m.uvs[Int(m.indices[t])] * Float(n), b = m.uvs[Int(m.indices[t + 1])] * Float(n), c = m.uvs[Int(m.indices[t + 2])] * Float(n)
            let lo = min(min(a, b), c), hi = max(max(a, b), c)
            for y in Int(lo.y)...Int(hi.y) {
                for x in Int(lo.x)...Int(hi.x) {
                    let p = V2(Float(x) + 0.5, Float(y) + 0.5)
                    let w = [(a, b), (b, c), (c, a)].map { e in (e.1.x - e.0.x) * (p.y - e.0.y) - (e.1.y - e.0.y) * (p.x - e.0.x) }
                    guard w.allSatisfy({ $0 > 1e-5 }) || w.allSatisfy({ $0 < -1e-5 }) else { continue }
                    if owner[y * n + x] { shared += 1 } else { owner[y * n + x] = true; covered += 1 }
                }
            }
        }
        #expect(shared == 0)
        #expect(Float(covered) / Float(n * n) > 0.45)
    }
}

@Suite struct Picking {
    @Test func findsTheFaceFromTheFrontAndNothingBesideTheCat() throws {
        let p = picker(0)
        let nose = try #require(p.pick(V2(0, 0.45)))
        #expect(abs(nose.at.x) < 0.01 && nose.at.z > 0.4 && nose.normal.z > 0.7)
        #expect(p.pick(V2(0.8, 0.45)) == nil)
        #expect(p.pick(V2(0, 5)) == nil)
    }
    @Test func seesTheNearSide() throws {
        // facing left on screen, the cat shows its left side
        #expect(try #require(picker(-.pi / 2).pick(V2(0, 0.35))).at.x > 0.05)
        #expect(try #require(picker(.pi / 2).pick(V2(0, 0.35))).at.x < -0.05)
    }
    @Test func aStrokeOverTheBodyHasNoHoles() {
        let p = picker(.pi / 2), points = p.line(from: V2(-0.2, 0.35), to: V2(0.1, 0.35), reach: 0.01)
        #expect(points.allSatisfy { $0 != nil })
        let body = points.compactMap { $0 }
        #expect(zip(body, body.dropFirst()).allSatisfy { simd_distance($0.at, $1.at) <= 0.0101 })
    }
}

@Suite(.enabled(if: queue != nil), .serialized) struct Painting {
    let painter: Painter, renderer: CatRenderer
    init() throws {
        renderer = try CatRenderer(device: queue!.device, asset: asset, format: .rgba8Unorm)
        painter = try Painter(renderer: renderer, queue: queue!)
    }
    private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { simd_distance(a, b) < 0.012 }
    private let red = FurColor.named("red").rgb

    @Test func aDabStaysOnItsSide() throws {
        let left = try #require(picker(-.pi / 2).pick(V2(0, 0.35))), right = try #require(picker(.pi / 2).pick(V2(0, 0.35)))
        painter.begin(with: .white)
        let white = painter.color(at: left.uv)
        painter.begin(Brush(color: red, radius: 0.05)); painter.move(through: [left]); painter.end()
        #expect(near(painter.color(at: left.uv), red))
        #expect(near(painter.color(at: right.uv), white))
        painter.begin(Brush(color: red, radius: 0.05, mirror: true)); painter.move(through: [left]); painter.end()
        #expect(near(painter.color(at: right.uv), red))
    }
    @Test func doesNotGoThroughAnEar() throws {
        // the same spot of the ear from the front and from behind
        let front = try #require(picker(0, 0).pick(V2(0.15, 0.86))), back = try #require(picker(.pi, 0).pick(V2(-0.15, 0.86)))
        #expect(simd_distance(front.at, back.at) < 0.11)
        painter.begin(with: .white)
        painter.begin(Brush(color: red, radius: 0.12)); painter.move(through: [front]); painter.end()
        #expect(near(painter.color(at: front.uv), red))
        #expect(!near(painter.color(at: back.uv), red))
    }
    @Test func theEraserBringsTheStartBack() throws {
        let p = picker(.pi / 2), line = p.line(from: V2(-0.2, 0.35), to: V2(0.1, 0.35), reach: 0.02)
        painter.begin(with: .orangeTabby)
        let start = painter.pixels()
        painter.begin(Brush(color: red, radius: 0.03)); painter.move(through: line); painter.end()
        #expect(painter.pixels() != start)
        painter.begin(Brush(color: nil, radius: 0.05)); painter.move(through: line); painter.end()
        #expect(painter.pixels() == start)
    }
    @Test func aSoftBrushDoesNotDarkenWhereItPassesTwice() throws {
        let p = picker(.pi / 2), a = try #require(p.pick(V2(0, 0.35)))
        let edge = try #require(p.pick(V2(0, 0.35 + 0.045)))
        painter.begin(with: .white)
        let b = Brush(color: red, radius: 0.06, soft: true)
        painter.begin(b); painter.move(through: [a]); let once = painter.color(at: edge.uv)
        for _ in 0..<10 { painter.move(through: [a]) }
        #expect(painter.color(at: edge.uv) == once)
        #expect(!near(once, red))
    }
    @Test func theCatWearsWhatIsPainted() throws {
        painter.fill(FurColor.named("blue").rgb)
        let n = 200, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        let t = try #require(queue!.device.makeTexture(descriptor: d)), c = try #require(queue!.makeCommandBuffer())
        renderer.encode(c, frame: asset.frame(asset.actions["Idle"]!, at: 0, heading: .pi / 2), view: CatView(scale: 120, root: V2(100, 150), coat: .black, outfit: Outfit(texture: painter.texture, eyes: .named("gold"))),
                        target: t, clear: MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1))
        if !queue!.device.hasUnifiedMemory, let b = c.makeBlitCommandEncoder() { b.synchronize(resource: t); b.endEncoding() }
        c.commit(); c.waitUntilCompleted()
        var px = [UInt8](repeating: 0, count: 4)
        t.getBytes(&px, bytesPerRow: 4, from: MTLRegionMake2D(100, 150 - 42, 1, 1), mipmapLevel: 0)       // the middle of the flank
        #expect(near(SIMD3(Float(px[0]), Float(px[1]), Float(px[2])) / 255, FurColor.named("blue").rgb))
    }
    @Test func aCoatComesBackFromTheDiskAsItWas() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("coats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        painter.begin(with: .calico)
        let px = painter.pixels(), c = PaintedCoat(name: "Мурчик", eyes: "green", pattern: .calico, layout: asset.mesh.layout)
        try CoatStore(folder: folder, layout: asset.mesh.layout).save(c, pixels: px)
        var other = c; other.id = "elsewhere"; other.layout = "another model"
        try CoatStore(folder: folder, layout: asset.mesh.layout).save(other, pixels: px)

        let again = CoatStore(folder: folder, layout: asset.mesh.layout)
        #expect(again.coats.map(\.name) == ["Мурчик"] && again.coats[0].eyes == "green")
        #expect(again.pixels(c.id) == px)
        painter.begin(with: .white); painter.load(try #require(again.pixels(c.id)))
        #expect(painter.pixels() == px)

        var gone: [String] = []
        again.discard = { gone.append($0.pathExtension); try FileManager.default.removeItem(at: $0) }
        try again.remove(c.id)
        #expect(gone.sorted() == ["json", "png"] && again.coats.isEmpty)
        #expect(CoatStore(folder: folder, layout: asset.mesh.layout).coats.isEmpty)
    }
}

@Suite struct History {
    private func step(_ k: UInt8) -> PaintHistory.Step { .init(pixels: Data(repeating: k, count: 5000), eyes: "e\(k)", pattern: .white) }

    @Test func goesBackAndForth() {
        var h = PaintHistory(); h.reset(step(0)); h.push(step(1)); h.push(step(2))
        #expect(!h.canRedo)
        #expect(h.undo() == step(1)); #expect(h.undo() == step(0)); #expect(h.undo() == nil)
        #expect(h.redo() == step(1))
        h.push(step(3))                                      // what was undone is gone
        #expect(!h.canRedo && h.undo() == step(1))
    }
    @Test func forgetsTheOldest() {
        var h = PaintHistory(most: 3); h.reset(step(0)); for k in 1...5 { h.push(step(UInt8(k))) }
        #expect(h.undo() == step(4)); #expect(h.undo() == step(3)); #expect(h.undo() == nil)
    }
}
