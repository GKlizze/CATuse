import CatCore
import Metal
import MetalPerformanceShaders
import simd

public struct CatView {
    public var scale: Float            // pixels per unit
    public var root: V2                // where the root sits in the target, pixels, y down
    public var coat: Coat
    public var showBones = false
    /// A painted coat instead of `coat`.
    public var outfit: Outfit?
    public var pitch = Camera.pitch
    /// Draws only what the target shows, at any scale. For looking at the cat from close up.
    public var closeUp = false
    /// What to draw, in units on the screen: the middle and half the side. nil: the room a cat needs.
    public var region: (middle: V2, half: Float)?
    /// Outline of the brush on the skin.
    public var brush: (at: SkinPoint, radius: Float, mirror: Bool)?
    public init(scale: Float, root: V2, coat: Coat, showBones: Bool = false, outfit: Outfit? = nil) {
        self.scale = scale; self.root = root; self.coat = coat; self.showBones = showBones; self.outfit = outfit
    }
}

/// Draws the cat as a sticker: flat coat, white border, soft shadow, marks around it.
public final class CatRenderer {
    public enum Failure: Error { case setup(String) }

    private struct Uni {
        var center = V2(0, 0.35), half = V2(1.05, 1.05)
        var sinP = Camera.sinP, cosP = Camera.cosP
        var shadow: Float = 0, texel: Float = 0
        var used = V2(1, 1), target = V2(1, 1), root = V2.zero
        var scale: Float = 1, eyeOpen: Float = 1, mouth: Float = 0, time: Float = 0
        var eyes: Int32 = 0, coat: Int32 = 0
        var outline: Float = 0.034, opacity: Float = 1
        var ball = SIMD4<Float>(0, CatFrame.ballRadius, 0, CatFrame.ballRadius), round: Float = 0, brow: Float = 1
        var seatA = SIMD4<Float>(repeating: 0), seatB = SIMD4<Float>(repeating: 0), bend = SIMD4<Float>(repeating: 0)
        var eyeL = SIMD4<Float>(repeating: 0), eyeR = SIMD4<Float>(repeating: 0)
        var brushAt = SIMD4<Float>(repeating: 0), brushN = SIMD4<Float>(repeating: 0)
    }
    private struct PieceIn { var at: SIMD4<Float>, turn: SIMD4<Float>, size: SIMD4<Float> }
    private struct MarkIn {
        var at, size, to, uv0, uv1: V2
        var color: SIMD4<Float>
        var angle: Float, kind: Int32, ring: Float, pad: Float = 0
    }

    public let device: MTLDevice
    private let rig: Rig
    private let vertices, indices: MTLBuffer
    private let indexCount: Int
    private let things: [ThingPart: (buffer: MTLBuffer, count: Int)]
    private let catPipe, thingPipe, thingShadowPipe, shadowPipe, regionPipe, shadowRegionPipe, markPipe: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let atlas, bare: MTLTexture
    private var blur: MPSImageGaussianBlur?
    private var color: MTLTexture?, depth: MTLTexture?, zbuf: MTLTexture?, shadow: MTLTexture?, soft: MTLTexture?

    public init(device: MTLDevice, asset: CatAsset, format: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device; rig = asset.rig
        let m = asset.mesh
        var bytes = [UInt8](); bytes.reserveCapacity(m.positions.count * 64)
        func put<T>(_ v: T) { withUnsafeBytes(of: v) { bytes.append(contentsOf: $0) } }
        for i in m.positions.indices {
            let p = m.positions[i], n = m.normals[i]
            put(p.x); put(p.y); put(p.z); put(n.x); put(n.y); put(n.z); put(m.uvs[i].x); put(m.uvs[i].y); put(m.joints[i])
            put(Float.zero); put(Float.zero)         // the shader aligns the weights to 16 bytes
            put(m.weights[i])
        }
        let lib = try device.makeLibrary(source: shaderSource, options: nil)
        guard let vb = device.makeBuffer(bytes: bytes, length: bytes.count), let at = Atlas.make(device),
              let ib = device.makeBuffer(bytes: m.indices, length: m.indices.count * 4) else { throw Failure.setup("buffers") }
        let one = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let nothing = device.makeTexture(descriptor: one) else { throw Failure.setup("texture") }
        var parts: [ThingPart: (MTLBuffer, Int)] = [:]
        for p in ThingPart.allCases {
            let m = p.mesh
            guard let b = device.makeBuffer(bytes: m.data, length: m.data.count * 4) else { throw Failure.setup("things") }
            parts[p] = (b, m.count)
        }
        things = parts
        vertices = vb; indices = ib; indexCount = m.indices.count; atlas = at; bare = nothing
        func pipe(_ v: String, _ f: String, _ formats: [MTLPixelFormat], z: Bool = false, blend: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f)
            for (i, x) in formats.enumerated() { d.colorAttachments[i].pixelFormat = x }
            if z { d.depthAttachmentPixelFormat = .depth32Float }
            if blend, let c = d.colorAttachments[0] {
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        catPipe = try pipe("catVertex", "catFragment", [.rgba8Unorm, .rg32Float], z: true)
        thingPipe = try pipe("thingVertex", "thingFragment", [.rgba8Unorm, .rg32Float], z: true)
        thingShadowPipe = try pipe("thingVertex", "thingShadowFragment", [.r8Unorm])
        shadowPipe = try pipe("catVertex", "shadowFragment", [.r8Unorm])
        regionPipe = try pipe("regionVertex", "catComposite", [format], blend: true)
        shadowRegionPipe = try pipe("regionVertex", "shadowComposite", [format], blend: true)
        markPipe = try pipe("markVertex", "markFragment", [format], blend: true)
        let ds = MTLDepthStencilDescriptor(); ds.depthCompareFunction = .less; ds.isDepthWriteEnabled = true
        guard let s = device.makeDepthStencilState(descriptor: ds) else { throw Failure.setup("depth") }
        depthState = s
        if let q = device.makeCommandQueue(), let c = q.makeCommandBuffer(), let b = c.makeBlitCommandEncoder() {
            b.generateMipmaps(for: at); b.endEncoding(); c.commit(); c.waitUntilCompleted()
        }
    }

    /// Another renderer for another window: shares everything but the working textures, which are sized for one view.
    public init(like r: CatRenderer) {
        device = r.device; rig = r.rig; vertices = r.vertices; indices = r.indices; indexCount = r.indexCount
        things = r.things; thingPipe = r.thingPipe; thingShadowPipe = r.thingShadowPipe
        catPipe = r.catPipe; shadowPipe = r.shadowPipe; regionPipe = r.regionPipe; shadowRegionPipe = r.shadowRegionPipe; markPipe = r.markPipe
        depthState = r.depthState; atlas = r.atlas; bare = r.bare
    }

    func drawMesh(_ e: MTLRenderCommandEncoder) {
        e.setVertexBuffer(vertices, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0)
    }

    /// Keeps working textures of the largest size so far, for a renderer whose pictures differ in size.
    public var hoards = false

    private func textures(_ side: Int) {
        let n = (side + 127) / 128 * 128
        if let c = color, c.width >= side, hoards || c.width <= n * 2 { return }
        func tex(_ f: MTLPixelFormat, _ w: Int, _ use: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: w, mipmapped: false)
            d.usage = use; d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        color = tex(.rgba8Unorm, n, [.renderTarget, .shaderRead]); depth = tex(.rg32Float, n, [.renderTarget, .shaderRead])
        zbuf = tex(.depth32Float, n, .renderTarget)
        shadow = tex(.r8Unorm, n / 2, [.renderTarget, .shaderRead, .shaderWrite]); soft = tex(.r8Unorm, n / 2, [.renderTarget, .shaderRead, .shaderWrite])
    }

    /// Screen-space box around everything the cat can draw, in units relative to the root (y up).
    public static let bounds = (min: V2(-1.15, -0.75), max: V2(1.15, 1.65))

    /// `things` are drawn together with the cat, or alone when the frame has no skin.
    public func encode(_ cmd: MTLCommandBuffer, frame: CatFrame, view: CatView, things pieces: [Piece] = [], target: MTLTexture, clear: MTLClearColor?) {
        var u = Uni()
        var ss: Float = view.scale < 320 ? 3 : 2
        if view.closeUp {
            let size = V2(Float(target.width), Float(target.height)), middle = (size / 2 - view.root) / view.scale
            u.center = V2(middle.x, -middle.y); u.half = V2(repeating: size.max() / 2 / view.scale); ss = 1.5
        }
        if let r = view.region { u.center = r.middle; u.half = V2(repeating: r.half) }
        u.sinP = sin(view.pitch); u.cosP = cos(view.pitch)
        let side = Int((u.half.x * 2 * view.scale * ss).rounded(.up))
        textures(max(side, 16))
        guard let color, let depth, let zbuf, let shadow, let soft, !frame.skin.isEmpty || !pieces.isEmpty else { return }
        u.used = V2(repeating: Float(side) / Float(color.width))
        u.texel = 1 / (view.scale * ss)
        u.target = V2(Float(target.width), Float(target.height)); u.root = view.root; u.scale = view.scale
        u.eyes = Int32(frame.eyes.rawValue); u.eyeOpen = frame.eyeOpen; u.mouth = frame.mouth; u.time = frame.time
        u.coat = view.outfit == nil ? Int32(view.coat.rawValue) : 2; u.round = frame.ball; u.brow = frame.brow
        if let o = view.outfit { u.eyeL = SIMD4(o.eyes.left, 1); u.eyeR = SIMD4(o.eyes.right, 1) }
        if let b = view.brush { u.brushAt = SIMD4(b.at.at, b.radius); u.brushN = SIMD4(b.at.normal, b.mirror ? 1 : 0) }
        let coat = view.outfit?.texture ?? bare
        if frame.skin.isEmpty { u.coat = 2 } else {
        let seat = rig.seat(frame.world)
        u.seatA = SIMD4(seat.a, seat.amount); u.seatB = SIMD4(seat.b, 0); u.bend = SIMD4(seat.bend, 0)
        }
        // the border never gets thinner than it can be seen
        u.outline = max(u.outline, 1.6 / view.scale)

        func parts(_ e: MTLRenderCommandEncoder, _ p: MTLRenderPipelineState, _ uni: inout Uni) {
            guard !pieces.isEmpty else { return }
            e.setRenderPipelineState(p)
            e.setVertexBytes(&uni, length: MemoryLayout<Uni>.stride, index: 2)
            for x in pieces {
                guard let t = things[x.part] else { continue }
                var i = PieceIn(at: SIMD4(x.at, 0), turn: x.turn.vector, size: SIMD4(x.size, 0))
                e.setVertexBytes(&i, length: MemoryLayout<PieceIn>.stride, index: 1); e.setVertexBuffer(t.buffer, offset: 0, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: t.count)
            }
        }
        func body(_ e: MTLRenderCommandEncoder, _ uni: inout Uni) {
            guard !frame.skin.isEmpty else { return }
            e.setVertexBytes(frame.skin, length: MemoryLayout<DualQuat>.stride * frame.skin.count, index: 1)
            e.setVertexBytes(&uni, length: MemoryLayout<Uni>.stride, index: 2)
            e.setFragmentBytes(&uni, length: MemoryLayout<Uni>.stride, index: 0)
            e.setFragmentTexture(coat, index: 0)
            drawMesh(e)
        }
        let p1 = MTLRenderPassDescriptor()
        p1.colorAttachments[0].texture = color; p1.colorAttachments[0].loadAction = .clear; p1.colorAttachments[0].storeAction = .store
        p1.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        p1.colorAttachments[1].texture = depth; p1.colorAttachments[1].loadAction = .clear; p1.colorAttachments[1].storeAction = .store
        p1.colorAttachments[1].clearColor = MTLClearColor(red: -10, green: 0, blue: 0, alpha: 0)
        p1.depthAttachment.texture = zbuf; p1.depthAttachment.loadAction = .clear; p1.depthAttachment.storeAction = .dontCare
        if let e = cmd.makeRenderCommandEncoder(descriptor: p1) {
            e.setRenderPipelineState(catPipe); e.setDepthStencilState(depthState); body(e, &u); parts(e, thingPipe, &u); e.endEncoding()
        }
        let p2 = MTLRenderPassDescriptor()
        p2.colorAttachments[0].texture = shadow; p2.colorAttachments[0].loadAction = .clear; p2.colorAttachments[0].storeAction = .store
        if let e = cmd.makeRenderCommandEncoder(descriptor: p2) {
            var s = u; s.shadow = 1
            e.setRenderPipelineState(shadowPipe); body(e, &s); parts(e, thingShadowPipe, &s); e.endEncoding()
        }
        let sigma = (max(0.042 * view.scale * ss / 2, 0.8) * 4).rounded() / 4
        if blur?.sigma != sigma { blur = MPSImageGaussianBlur(device: device, sigma: sigma) }
        blur?.encode(commandBuffer: cmd, sourceTexture: shadow, destinationTexture: soft)

        let p3 = MTLRenderPassDescriptor()
        p3.colorAttachments[0].texture = target; p3.colorAttachments[0].storeAction = .store
        if let clear { p3.colorAttachments[0].loadAction = .clear; p3.colorAttachments[0].clearColor = clear } else { p3.colorAttachments[0].loadAction = .load }
        guard let e = cmd.makeRenderCommandEncoder(descriptor: p3) else { return }
        func region(_ p: MTLRenderPipelineState, _ t: [MTLTexture]) {
            e.setRenderPipelineState(p)
            e.setVertexBytes(&u, length: MemoryLayout<Uni>.stride, index: 0); e.setFragmentBytes(&u, length: MemoryLayout<Uni>.stride, index: 0)
            for (i, x) in t.enumerated() { e.setFragmentTexture(x, index: i) }
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        region(shadowRegionPipe, [soft])
        draw(frame.marks.filter(\.behind), e, &u)
        region(regionPipe, [color, depth])
        draw(frame.marks.filter { !$0.behind }, e, &u)
        if view.showBones { draw(bones(frame.world), e, &u) }
        e.endEncoding()
    }

    private func draw(_ marks: [Mark], _ e: MTLRenderCommandEncoder, _ u: inout Uni) {
        guard !marks.isEmpty else { return }
        let list = marks.map { m -> MarkIn in
            var o = MarkIn(at: m.at, size: m.size, to: m.at, uv0: .zero, uv1: .zero, color: m.color, angle: m.angle, kind: 2, ring: 0)
            switch m.shape {
            case .capsule(let to): o.kind = 0; o.to = to
            case .ellipse(let ring): o.kind = 1; o.ring = ring
            default:
                if let r = Atlas.rect(m.shape) {
                    let n = Float(Atlas.size)
                    o.uv0 = V2(Float(r.minX), Float(r.minY)) / n; o.uv1 = V2(Float(r.maxX), Float(r.maxY)) / n
                }
            }
            return o
        }
        guard let b = device.makeBuffer(bytes: list, length: MemoryLayout<MarkIn>.stride * list.count) else { return }
        e.setRenderPipelineState(markPipe)
        e.setVertexBuffer(b, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<Uni>.stride, index: 1); e.setFragmentBytes(&u, length: MemoryLayout<Uni>.stride, index: 0)
        e.setFragmentTexture(atlas, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: list.count)
    }

    /// Skeleton overlay in the colours of the reference.
    private func bones(_ w: WorldPose) -> [Mark] {
        guard !w.pos.isEmpty else { return [] }
        var lines: [Mark] = [], dots: [Mark] = []
        func tint(_ n: String) -> SIMD4<Float> {
            if n.hasPrefix("ear") { return SIMD4(0.42, 0.85, 0.55, 1) }
            if n.hasPrefix("tail") { return SIMD4(0.62, 0.42, 0.95, 1) }
            if n.hasPrefix("front") || n.hasPrefix("hind") { return n.hasSuffix("L") ? SIMD4(0.30, 0.72, 0.95, 1) : SIMD4(0.95, 0.35, 0.45, 1) }
            return SIMD4(0.92, 0.70, 0.25, 1)
        }
        func bone(_ a: V3, _ b: V3, _ c: SIMD4<Float>) {
            let p = Camera.project(a), q = Camera.project(b)
            lines.append(Mark(.capsule(to: q), at: p, size: V2(0.011, 0), color: c))
            dots.append(Mark(.ellipse(ring: 0), at: q, size: V2(repeating: 0.0125), color: c))
            dots.append(Mark(.ellipse(ring: 0), at: q, size: V2(repeating: 0.008), color: SIMD4(1, 1, 1, 1)))
        }
        for i in rig.names.indices where rig.parents[i] >= 0 && rig.names[rig.parents[i]] != "root" { bone(w.pos[rig.parents[i]], w.pos[i], tint(rig.names[i])) }
        for (n, tip) in rig.tips { bone(w.pos[n], w.pos[n] + w.rot[n].act(tip - rig.rest[n]), tint(rig.names[n])) }
        return lines + dots
    }
}
