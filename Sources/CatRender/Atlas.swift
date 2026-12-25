import AppKit
import CatCore
import Metal

/// Hand-drawn marks, rasterised once.
enum Atlas {
    static let size = 1024
    /// Pixel rects, y down.
    static func rect(_ s: Mark.Shape) -> CGRect? {
        switch s {
        case .heart: return CGRect(x: 0, y: 0, width: 256, height: 256)
        case .star: return CGRect(x: 256, y: 0, width: 256, height: 256)
        case .letterZ: return CGRect(x: 512, y: 0, width: 256, height: 256)
        case .meow(true): return CGRect(x: 0, y: 256, width: 1000, height: 420)
        case .meow(false): return CGRect(x: 0, y: 680, width: 800, height: 336)
        default: return nil
        }
    }

    static func make(_ device: MTLDevice) -> MTLTexture? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)      // y down
        let gold = CGColor(srgbRed: 0.898, green: 0.659, blue: 0.180, alpha: 1)
        let white = CGColor(srgbRed: 0.98, green: 0.98, blue: 0.98, alpha: 1), ink = CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)
        func sticker(_ path: CGPath, border: CGFloat) {
            ctx.setLineJoin(.round); ctx.addPath(path); ctx.setStrokeColor(white); ctx.setLineWidth(border); ctx.strokePath()
            ctx.addPath(path); ctx.setFillColor(gold); ctx.fillPath()
        }
        // heart
        let h = CGMutablePath()
        h.move(to: CGPoint(x: 128, y: 212))
        h.addCurve(to: CGPoint(x: 36, y: 96), control1: CGPoint(x: 90, y: 180), control2: CGPoint(x: 36, y: 146))
        h.addCurve(to: CGPoint(x: 128, y: 82), control1: CGPoint(x: 36, y: 34), control2: CGPoint(x: 108, y: 30))
        h.addCurve(to: CGPoint(x: 220, y: 96), control1: CGPoint(x: 148, y: 30), control2: CGPoint(x: 220, y: 34))
        h.addCurve(to: CGPoint(x: 128, y: 212), control1: CGPoint(x: 220, y: 146), control2: CGPoint(x: 166, y: 180))
        sticker(h, border: 34)
        // star
        let s = CGMutablePath()
        for i in 0..<10 {
            let a = CGFloat(i) * .pi / 5 - .pi / 2, r: CGFloat = i % 2 == 0 ? 96 : 44
            let p = CGPoint(x: 384 + cos(a) * r, y: 128 + sin(a) * r)
            if i == 0 { s.move(to: p) } else { s.addLine(to: p) }
        }
        s.closeSubpath(); sticker(s, border: 24)
        // z
        let z = CGMutablePath()
        z.move(to: CGPoint(x: 572, y: 62)); z.addLine(to: CGPoint(x: 706, y: 56)); z.addLine(to: CGPoint(x: 576, y: 198)); z.addLine(to: CGPoint(x: 712, y: 192))
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for (c, w) in [(white, CGFloat(58)), (CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), 58), (ink, 26)] {
            ctx.addPath(z); ctx.setStrokeColor(c); ctx.setLineWidth(w); ctx.strokePath()
        }
        for loud in [true, false] { bubble(ctx, rect(.meow(loud: loud))!, loud, white, ink) }

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d), let data = ctx.data else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: data, bytesPerRow: size * 4)
        return t
    }

    private typealias Dab = SIMD3<Double>      // x, y, thickness of the marker

    /// One stroke of the marker; the round ones run smoothly through their points.
    private static func stroke(_ ctx: CGContext, _ p: [Dab], _ color: CGColor, round: Bool = false, extra: Double = 0) {
        ctx.setStrokeColor(color); ctx.setLineCap(.round)
        var last = p[0]
        for i in 1..<p.count {
            let a = p[max(i - 2, 0)], b = p[i - 1], c = p[i], d = p[min(i + 1, p.count - 1)], n = round ? 16 : 1
            for k in 1...n {
                let t = Double(k) / Double(n), u = 1 - t
                let line = b * u + c * t, bend = ((b - a) - (c - b)) * (t * u * u) + ((c - b) - (d - c)) * (t * t * u)
                let q = round ? line + bend * 0.5 : line
                ctx.setLineWidth(CGFloat((last.z + q.z) / 2 + extra))
                ctx.move(to: CGPoint(x: last.x, y: last.y)); ctx.addLine(to: CGPoint(x: q.x, y: q.y)); ctx.strokePath()
                last = q
            }
        }
    }

    /// Drawn by hand: the outline is pressed harder along the top and ends beside its own start.
    private static func bubble(_ ctx: CGContext, _ r: CGRect, _ loud: Bool, _ white: CGColor, _ ink: CGColor) {
        let outline: [Dab] = [[484, 84, 14], [390, 98, 26], [280, 128, 32], [170, 182, 34], [103, 255, 32], [82, 335, 30], [98, 420, 34], [165, 488, 38],
                              [290, 545, 42], [450, 580, 45], [620, 596, 46], [800, 600, 48], [960, 590, 47], [1120, 566, 45], [1270, 526, 42], [1395, 462, 40],
                              [1464, 390, 38], [1472, 325, 40], [1438, 275, 44], [1362, 218, 52], [1270, 176, 58], [1140, 135, 62], [990, 107, 63],
                              [810, 96, 62], [640, 98, 55], [490, 112, 34], [400, 124, 24], [332, 138, 20]]
        let letters: [[Dab]] = [[[287, 470, 38], [274, 280, 42], [368, 396, 42], [420, 256, 42], [462, 440, 38]],
                                [[660, 248, 44], [548, 238, 42], [520, 424, 42], [646, 440, 42]], [[522, 332, 44], [626, 332, 42]],
                                [[957, 230, 44], [996, 438, 42], [1064, 297, 42], [1108, 442, 42], [1190, 254, 42]]]
        let o: [Dab] = [[812, 262, 40], [866, 302, 38], [885, 360, 38], [852, 424, 38], [785, 444, 38], [732, 406, 38], [716, 345, 38], [746, 286, 38], [812, 262, 40]]
        let mark: [[Dab]] = [[[1262, 222, 48], [1236, 354, 44]], [[1226, 412, 48], [1220, 422, 48]]]
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.translateBy(x: r.midX, y: r.midY); ctx.scaleBy(x: r.width / 1495, y: r.width / 1495); ctx.translateBy(x: -777, y: -345)
        stroke(ctx, outline, white, round: true, extra: 34)
        ctx.setFillColor(white); ctx.addLines(between: outline.dropLast(3).map { CGPoint(x: $0.x, y: $0.y) }); ctx.fillPath()
        stroke(ctx, outline, ink, round: true)
        if !loud { ctx.translateBy(x: 46, y: 0) }         // no exclamation mark, so the word moves to the middle
        stroke(ctx, o, ink, round: true)
        for l in letters + (loud ? mark : []) { stroke(ctx, l, ink) }
    }
}
