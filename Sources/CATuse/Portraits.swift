import AppKit
import CatCore
import CatRender
import Metal

/// Small pictures of a cat in a coat, for choosing.
final class Portraits {
    private let asset: CatAsset, renderer: CatRenderer, queue: MTLCommandQueue
    init(asset: CatAsset, renderer: CatRenderer, queue: MTLCommandQueue) { self.asset = asset; self.renderer = CatRenderer(like: renderer); self.queue = queue }

    func picture(_ t: MTLTexture, _ eyes: String) -> NSImage? { picture(.black, Outfit(texture: t, eyes: .named(eyes))) }
    func picture(_ coat: Coat, _ outfit: Outfit? = nil) -> NSImage? {
        let n = 144, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: n, height: n, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        guard let to = queue.device.makeTexture(descriptor: d), let c = queue.makeCommandBuffer() else { return nil }
        renderer.encode(c, frame: asset.frame(asset.actions["Idle"]!, at: 0, heading: -0.75), view: CatView(scale: Float(n) * 0.66, root: V2(Float(n) * 0.5, Float(n) * 0.80), coat: coat, outfit: outfit),
                        target: to, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        if !queue.device.hasUnifiedMemory, let b = c.makeBlitCommandEncoder() { b.synchronize(resource: to); b.endEncoding() }
        c.commit(); c.waitUntilCompleted()
        var px = [UInt8](repeating: 0, count: n * n * 4)
        to.getBytes(&px, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let img = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage() else { return nil }
        return NSImage(cgImage: img, size: NSSize(width: n / 2, height: n / 2))
    }
}
