import CatCore
import Foundation
import Metal
import simd

public struct Brush {
    /// nil brings back the coat the painting started from.
    public var color: SIMD3<Float>?
    public var radius: Float
    public var soft: Bool, mirror: Bool
    /// Points of a stroke further apart than this on the skin are not joined.
    public var reach: Float { max(radius * 0.5, 0.006) }
    public init(color: SIMD3<Float>?, radius: Float, soft: Bool = false, mirror: Bool = false) {
        self.color = color; self.radius = radius; self.soft = soft; self.mirror = mirror
    }
}

/// Paints the coat texture. The brush is a ball on the skin of the resting cat: every texel knows its place there,
/// so a stroke crosses the seams of the flat layout without a trace.
public final class Painter {
    public static let size = 2048
    /// What the cat wears; shows every stroke at once.
    public let texture: MTLTexture
    private let queue: MTLCommandQueue, device: MTLDevice
    private let before, base, at, facing: MTLTexture
    private let mask, copy: MTLBuffer
    private let stroke, start, flood: MTLComputePipelineState
    private struct Dab { var a, b, na, nb: SIMD4<Float> }
    private struct Stroke {
        var color, middle, extent: SIMD4<Float>, radius, soft: Float, count, mirror, erase: Int32
        var pad0: Int32 = 0, pad1: Int32 = 0, pad2: Int32 = 0
    }
    private var brush: Brush?, last: SkinPoint?

    public init(renderer: CatRenderer, queue: MTLCommandQueue) throws {
        let n = Painter.size, d = renderer.device
        self.queue = queue; device = d
        let lib = try d.makeLibrary(source: shaderSource + paintShaderSource, options: nil)
        func tex(_ f: MTLPixelFormat, _ use: MTLTextureUsage, mips: Bool = false) throws -> MTLTexture {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: mips)
            t.usage = use; t.storageMode = .private
            guard let x = d.makeTexture(descriptor: t) else { throw CatRenderer.Failure.setup("paint texture") }
            return x
        }
        func compute(_ f: String) throws -> MTLComputePipelineState {
            guard let k = lib.makeFunction(name: f) else { throw CatRenderer.Failure.setup(f) }
            return try d.makeComputePipelineState(function: k)
        }
        let rw: MTLTextureUsage = [.shaderRead, .shaderWrite]
        texture = try tex(.rgba8Unorm, rw, mips: true); before = try tex(.rgba8Unorm, rw); base = try tex(.rgba8Unorm, rw)
        at = try tex(.rgba16Snorm, rw); facing = try tex(.rgba8Snorm, rw)
        guard let m = d.makeBuffer(length: n * n, options: .storageModePrivate), let c = d.makeBuffer(length: n * n * 4, options: .storageModeShared)
        else { throw CatRenderer.Failure.setup("paint buffers") }
        mask = m; copy = c
        stroke = try compute("paintStroke"); start = try compute("paintStart"); flood = try compute("paintFill")

        // the place of every texel: draw the cat flat, then spread the pieces over the gaps
        let raw = try tex(.rgba16Snorm, [.renderTarget, .shaderRead]), rawN = try tex(.rgba8Snorm, [.renderTarget, .shaderRead])
        var seeds = (try tex(.rg16Uint, rw), try tex(.rg16Uint, rw))
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "flatVertex"); p.fragmentFunction = lib.makeFunction(name: "flatFragment")
        p.colorAttachments[0].pixelFormat = .rgba16Snorm; p.colorAttachments[1].pixelFormat = .rgba8Snorm
        let flat = try d.makeRenderPipelineState(descriptor: p), pass = MTLRenderPassDescriptor()
        for (i, t) in [raw, rawN].enumerated() {
            pass.colorAttachments[i].texture = t; pass.colorAttachments[i].loadAction = .clear; pass.colorAttachments[i].storeAction = .store
            pass.colorAttachments[i].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        let sow = try compute("seedStart"), jump = try compute("seedJump"), take = try compute("seedTake")
        guard let cmd = queue.makeCommandBuffer(), let r = cmd.makeRenderCommandEncoder(descriptor: pass) else { throw CatRenderer.Failure.setup("paint pass") }
        r.setRenderPipelineState(flat); renderer.drawMesh(r); r.endEncoding()
        run(cmd, sow, [raw, seeds.0])
        for step in [1024, 512, 256, 128, 64, 32, 16, 8, 4, 2, 1, 1] {
            run(cmd, jump, [seeds.0, seeds.1]) { e in var s = Int32(step); e.setBytes(&s, length: 4, index: 0) }
            swap(&seeds.0, &seeds.1)
        }
        run(cmd, take, [seeds.0, raw, rawN, at, facing])
        cmd.commit(); cmd.waitUntilCompleted()
        if let e = cmd.error { throw e }
        begin(with: .white)
    }

    private func run(_ c: MTLCommandBuffer, _ p: MTLComputePipelineState, _ t: [MTLTexture], _ set: (MTLComputeCommandEncoder) -> Void = { _ in }) {
        guard let e = c.makeComputeCommandEncoder() else { return }
        e.setComputePipelineState(p)
        for (i, x) in t.enumerated() { e.setTexture(x, index: i) }
        set(e)
        let w = p.threadExecutionWidth
        e.dispatchThreads(MTLSize(width: Painter.size, height: Painter.size, depth: 1), threadsPerThreadgroup: MTLSize(width: w, height: p.maxTotalThreadsPerThreadgroup / w, depth: 1))
        e.endEncoding()
    }
    private func blit(_ c: MTLCommandBuffer, _ f: (MTLBlitCommandEncoder) -> Void) { if let b = c.makeBlitCommandEncoder() { f(b); b.endEncoding() } }
    private func whole(_ b: MTLBlitCommandEncoder, _ from: MTLTexture, _ to: MTLTexture) {
        b.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: Painter.size, height: Painter.size, depth: 1),
               to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
    }

    // MARK: whole coats

    /// Chooses what the eraser brings back.
    public func setBase(_ p: StartCoat) {
        guard let c = queue.makeCommandBuffer() else { return }
        run(c, start, [at, base]) { e in var k = Int32(p.rawValue); e.setBytes(&k, length: 4, index: 0) }
        c.commit()
    }
    public func begin(with p: StartCoat) {
        setBase(p)
        guard let c = queue.makeCommandBuffer() else { return }
        blit(c) { whole($0, base, texture); whole($0, base, before); $0.generateMipmaps(for: texture) }
        c.commit()
    }
    public func fill(_ rgb: SIMD3<Float>) {
        guard let c = queue.makeCommandBuffer() else { return }
        run(c, flood, [texture]) { e in var k = SIMD4(rgb, 1); e.setBytes(&k, length: 16, index: 0) }
        blit(c) { whole($0, texture, before); $0.generateMipmaps(for: texture) }
        c.commit()
    }

    // MARK: strokes

    public func begin(_ b: Brush) {
        brush = b; last = nil
        guard let c = queue.makeCommandBuffer() else { return }
        blit(c) { $0.fill(buffer: mask, range: 0..<mask.length, value: 0) }
        c.commit()
    }

    /// Leads the brush through the points; nil where the pointer left the cat.
    public func move(through points: [SkinPoint?]) {
        guard let b = brush else { return }
        var dabs: [Dab] = []
        for p in points {
            defer { last = p }
            guard let p else { continue }
            // a leap from an ear to the back is not a line across the head
            let from = last.flatMap { simd_distance($0.at, p.at) <= b.reach ? $0 : nil } ?? p
            dabs.append(Dab(a: SIMD4(from.at, 0), b: SIMD4(p.at, 0), na: SIMD4(from.normal, 0), nb: SIMD4(p.normal, 0)))
        }
        guard !dabs.isEmpty, let c = queue.makeCommandBuffer() else { return }
        for i in stride(from: 0, to: dabs.count, by: 32) {
            let part = Array(dabs[i..<min(i + 32, dabs.count)])
            var lo = part[0].a, hi = lo
            for d in part { lo = min(lo, min(d.a, d.b)); hi = max(hi, max(d.a, d.b)) }
            var s = Stroke(color: SIMD4(b.color ?? .zero, 1), middle: (lo + hi) / 2, extent: (hi - lo) / 2 + b.radius + 0.01, radius: b.radius, soft: b.soft ? 1 : 0, count: Int32(part.count), mirror: b.mirror ? 1 : 0, erase: b.color == nil ? 1 : 0)
            run(c, stroke, [at, facing, before, base, texture]) { e in
                e.setBuffer(mask, offset: 0, index: 0)
                e.setBytes(&s, length: MemoryLayout<Stroke>.stride, index: 1)
                e.setBytes(part, length: MemoryLayout<Dab>.stride * part.count, index: 2)
            }
        }
        blit(c) { $0.generateMipmaps(for: texture) }
        c.commit()
    }

    public func end() {
        brush = nil; last = nil
        guard let c = queue.makeCommandBuffer() else { return }
        blit(c) { whole($0, texture, before) }
        c.commit()
    }

    // MARK: pixels, rows from the top, 4 bytes each

    public func pixels() -> Data {
        guard let c = queue.makeCommandBuffer() else { return Data() }
        let n = Painter.size
        blit(c) {
            $0.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: n, height: n, depth: 1),
                    to: copy, destinationOffset: 0, destinationBytesPerRow: n * 4, destinationBytesPerImage: n * n * 4)
        }
        c.commit(); c.waitUntilCompleted()
        return Data(bytes: copy.contents(), count: copy.length)
    }
    public func load(_ d: Data) {
        guard d.count == copy.length else { return }
        Painter.upload(d, to: texture, queue)
        guard let c = queue.makeCommandBuffer() else { return }
        blit(c) { whole($0, texture, before) }
        c.commit()
    }
    /// The colour of the coat at a place, for the eyedropper.
    public func color(at uv: V2) -> SIMD3<Float> {
        guard let c = queue.makeCommandBuffer() else { return .zero }
        let n = Painter.size, x = min(max(Int(uv.x * Float(n)), 0), n - 1), y = min(max(Int(uv.y * Float(n)), 0), n - 1)
        blit(c) {
            $0.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x, y: y, z: 0), sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                    to: copy, destinationOffset: 0, destinationBytesPerRow: n * 4, destinationBytesPerImage: n * n * 4)
        }
        c.commit(); c.waitUntilCompleted()
        let b = copy.contents().bindMemory(to: UInt8.self, capacity: 4)
        return SIMD3(Float(b[0]), Float(b[1]), Float(b[2])) / 255
    }

    static func upload(_ d: Data, to t: MTLTexture, _ queue: MTLCommandQueue) {
        let n = Painter.size
        guard let b = d.withUnsafeBytes({ queue.device.makeBuffer(bytes: $0.baseAddress!, length: n * n * 4, options: .storageModeShared) }),
              let c = queue.makeCommandBuffer(), let e = c.makeBlitCommandEncoder() else { return }
        e.copy(from: b, sourceOffset: 0, sourceBytesPerRow: n * 4, sourceBytesPerImage: n * n * 4, sourceSize: MTLSize(width: n, height: n, depth: 1),
               to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        e.generateMipmaps(for: t); e.endEncoding(); c.commit()
    }
    /// A finished coat, for wearing without the painter.
    public static func texture(_ d: Data, _ queue: MTLCommandQueue) -> MTLTexture? {
        guard d.count == size * size * 4 else { return nil }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true)
        t.usage = .shaderRead; t.storageMode = .private
        guard let x = queue.device.makeTexture(descriptor: t) else { return nil }
        upload(d, to: x, queue)
        return x
    }
}
