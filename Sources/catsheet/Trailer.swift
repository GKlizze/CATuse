import AppKit
import CatCore
import CatRender
import CatSound
import Metal
import simd

// The trailer of the project page, act by act. scripts/trailer.sh films all of them and puts them together.

/// What the camera looks at: the point in the middle of the picture and pixels per point.
struct Shot {
    var at: V2, zoom: Float
    static func between(_ a: Shot, _ b: Shot, _ k: Float) -> Shot { Shot(at: a.at + (b.at - a.at) * k, zoom: exp(log(a.zoom) + (log(b.zoom) - log(a.zoom)) * k)) }
}
func ease(_ a: Float, _ b: Float, _ t: Float) -> Float { let k = clamp((t - a) / max(b - a, 1e-5), 0, 1); return k * k * k * (10 + k * (6 * k - 15)) }

/// Values that change at given moments, with a soft way from each to the next.
struct Track<T> {
    let keys: [(at: Float, value: T)], mix: (T, T, Float) -> T
    func callAsFunction(_ t: Float) -> T {
        guard let i = keys.lastIndex(where: { $0.at <= t }) else { return keys[0].value }
        guard i + 1 < keys.count else { return keys[i].value }
        return mix(keys[i].value, keys[i + 1].value, ease(keys[i].at, keys[i + 1].at, t))
    }
}
func path(_ k: [(at: Float, value: V2)]) -> Track<V2> { Track(keys: k) { $0 + ($1 - $0) * $2 } }
func shots(_ k: [(at: Float, value: Shot)]) -> Track<Shot> { Track(keys: k, mix: Shot.between) }

/// Flat drawing in points, y down.
struct Pen {
    let g: CGContext
    func color(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: w, green: w, blue: w, alpha: a) }
    static let gold = CGColor(srgbRed: 0.898, green: 0.659, blue: 0.180, alpha: 1), blue = CGColor(srgbRed: 0.10, green: 0.42, blue: 0.90, alpha: 1)
    func box(_ r: CGRect, _ radius: CGFloat, _ c: CGColor) { g.setFillColor(c); g.addPath(CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2), transform: nil)); g.fillPath() }
    func oval(_ m: V2, _ r: V2, _ c: CGColor) { g.setFillColor(c); g.fillEllipse(in: CGRect(x: CGFloat(m.x - r.x), y: CGFloat(m.y - r.y), width: CGFloat(2 * r.x), height: CGFloat(2 * r.y))) }
    @discardableResult func text(_ s: String, _ at: CGPoint, _ size: CGFloat, _ w: NSFont.Weight = .semibold, _ c: CGColor? = nil, middle: Bool = false) -> CGSize {
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: NSColor(cgColor: c ?? color(0.05))!]), z = a.size()
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        a.draw(at: CGPoint(x: at.x - (middle ? z.width / 2 : 0), y: at.y - z.height / 2)); NSGraphicsContext.restoreGraphicsState()
        return z
    }
    func shadowed(_ blur: CGFloat, _ dy: CGFloat, _ alpha: CGFloat, _ f: () -> Void) { g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -dy), blur: blur, color: color(0, alpha)); f(); g.restoreGState() }
    func symbol(_ n: String, _ m: CGPoint, _ size: CGFloat, _ c: CGColor) {
        guard let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .bold).applying(.init(paletteColors: [NSColor(cgColor: c)!]))) else { return }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        i.draw(in: CGRect(x: m.x - i.size.width / 2, y: m.y - i.size.height / 2, width: i.size.width, height: i.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
    func arrow(_ p: V2, _ k: CGFloat = 1) {
        g.saveGState(); g.translateBy(x: CGFloat(p.x), y: CGFloat(p.y)); g.scaleBy(x: k, y: k)
        let a = CGMutablePath(); a.addLines(between: [(0, 0), (0, 17), (4, 13.4), (6.6, 19.4), (9.2, 18.3), (6.7, 12.4), (12, 12)].map { CGPoint(x: $0.0, y: $0.1) }); a.closeSubpath()
        g.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3, color: color(0, 0.35))
        g.addPath(a); g.setLineWidth(3); g.setLineJoin(.round); g.setStrokeColor(color(1)); g.strokePath(); g.setShadow(offset: .zero, blur: 0, color: nil)
        g.addPath(a); g.setFillColor(color(0.02)); g.fillPath(); g.restoreGState()
    }
    func file(_ p: V2, _ name: String, chosen: Bool) {
        let x = CGFloat(p.x), y = CGFloat(p.y)
        if chosen { box(CGRect(x: x - 34, y: y - 38, width: 68, height: 76), 8, color(0, 0.12)) }
        shadowed(5, 2, 0.2) {
            let s = CGMutablePath(); s.addLines(between: [(-24, -32), (10, -32), (24, -18), (24, 32), (-24, 32)].map { CGPoint(x: x + $0.0, y: y + $0.1) }); s.closeSubpath(); g.addPath(s); g.setFillColor(color(0.995)); g.fillPath()
        }
        let c = CGMutablePath(); c.addLines(between: [(10, -32), (10, -18), (24, -18)].map { CGPoint(x: x + $0.0, y: y + $0.1) }); c.closeSubpath(); g.addPath(c); g.setFillColor(color(0.86)); g.fillPath()
        for i in 0..<4 { box(CGRect(x: x - 16, y: y - 12 + CGFloat(i) * 7, width: i == 3 ? 18 : 32, height: 2.4), 1, color(0.84)) }
        text("TXT", CGPoint(x: x, y: y + 23), 8.5, .bold, color(0.62), middle: true)
        let w = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size().width
        if chosen { box(CGRect(x: x - w / 2 - 5, y: y + 43, width: w + 10, height: 18), 4, Pen.blue) }
        text(name, CGPoint(x: x, y: y + 52), 13, .medium, chosen ? color(1) : color(0.1), middle: true)
    }
}

/// One act: a little world with its own time.
class Act {
    typealias Cat = (frame: CatFrame, view: CatView, pieces: [Piece])
    let seconds: Float
    var t: Float = 0
    /// Where the whip of the camera comes from and goes to, points.
    var comes: V2?, goes: V2?
    var captions: [(from: Float, to: Float, text: String)] = []
    init(_ seconds: Float) { self.seconds = seconds }
    func step(_ dt: Float) {}
    func shot(_ t: Float) -> Shot { Shot(at: V2(800, 450), zoom: 1.2) }
    func back(_ p: Pen) {}
    /// Cats in world points; the view's scale and root are turned into pixels by the camera.
    func cats() -> [Cat] { [] }
    func front(_ p: Pen) {}
    func over(_ p: Pen, _ t: Float) {}
    var hums: [Hum: Tone] { [:] }

    final func camera(_ t: Float) -> Shot {
        var s = shot(t); let edge: Float = 0.24
        if let c = comes { let k = 1 - clamp(t / edge, 0, 1); s.at += c * k * k * k }
        if let g = goes { let k = clamp((t - seconds + edge) / edge, 0, 1); s.at += g * k * k * k }
        return s
    }
}

/// The stage, the camera and the film.
final class Studio {
    static let w = 1920, h = 1080
    let asset: CatAsset, queue: MTLCommandQueue, renderer: CatRenderer, pictures: URL
    let half: Int
    private let page: CGContext, tex: MTLTexture
    init(asset: CatAsset, queue: MTLCommandQueue, renderer: CatRenderer, pictures: URL, half: Int) {
        self.asset = asset; self.queue = queue; self.renderer = renderer; self.pictures = pictures; self.half = half
        let (w, h) = (Studio.w / half, Studio.h / half)
        page = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        tex = queue.device.makeTexture(descriptor: d)!
        page.interpolationQuality = .high
    }
    func image(_ name: String) -> CGImage {
        guard let i = NSImage(contentsOf: pictures.appendingPathComponent("\(Tongue.shared.language.rawValue)-\(name).png")), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("no picture \(name): see WindowPictures") }
        return c
    }

    private func layer(_ f: (CGContext) -> Void) { page.saveGState(); page.translateBy(x: 0, y: CGFloat(page.height)); page.scaleBy(x: 1 / CGFloat(half), y: -1 / CGFloat(half)); f(page); page.restoreGState() }
    private func world(_ s: Shot, _ f: (Pen) -> Void) {
        layer { g in g.translateBy(x: CGFloat(Studio.w) / 2, y: CGFloat(Studio.h) / 2); g.scaleBy(x: CGFloat(s.zoom), y: CGFloat(s.zoom)); g.translateBy(x: -CGFloat(s.at.x), y: -CGFloat(s.at.y)); f(Pen(g: g)) }
    }
    private func draw(_ a: Act, _ s: Shot) {
        layer { $0.setFillColor(CGColor(srgbRed: 0.80, green: 0.80, blue: 0.79, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: Studio.w, height: Studio.h)) }
        world(s) { a.back($0) }
        let cats = a.cats()
        if !cats.isEmpty {
            let c = queue.makeCommandBuffer()!, k = s.zoom / Float(half), mid = V2(Float(page.width), Float(page.height)) / 2
            for (i, cat) in cats.enumerated() {
                var v = cat.view; v.scale *= k; v.root = mid + (v.root - s.at) * k
                renderer.encode(c, frame: cat.frame, view: v, things: cat.pieces, target: tex, clear: i == 0 ? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) : nil)
            }
            c.commit(); c.waitUntilCompleted()
            var px = Data(count: page.width * page.height * 4)
            px.withUnsafeMutableBytes { tex.getBytes($0.baseAddress!, bytesPerRow: page.width * 4, from: MTLRegionMake2D(0, 0, page.width, page.height), mipmapLevel: 0) }
            let i = CGImage(width: page.width, height: page.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: page.width * 4, space: page.colorSpace!, bitmapInfo: page.bitmapInfo, provider: CGDataProvider(data: px as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            page.draw(i, in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
        }
        world(s) { a.front($0) }
    }

    /// One picture. While the camera moves fast, several moments of the open shutter lie on top of each other.
    func picture(_ a: Act, fps: Float) -> Data {
        let t = a.t, n = page.width * page.height * 4, s = a.camera(t), e = a.camera(t + 0.6 / fps)
        let far = simd_distance(s.at, e.at) * s.zoom + abs(e.zoom / s.zoom - 1) * 900, parts = min(max(Int(far / 7), 1), 14)
        if parts == 1 { draw(a, s) }
        else {
            var sum = [Float](repeating: 0, count: n)
            for i in 0..<parts {
                draw(a, Shot.between(s, e, Float(i) / Float(parts)))
                let px = page.data!.assumingMemoryBound(to: UInt8.self); sum.withUnsafeMutableBufferPointer { b in for j in 0..<n { b[j] += Float(px[j]) } }
            }
            let px = page.data!.assumingMemoryBound(to: UInt8.self), k = 1 / Float(parts); for j in 0..<n { px[j] = UInt8(sum[j] * k + 0.5) }
        }
        layer { g in
            let p = Pen(g: g); a.over(p, t)
            for c in a.captions where t > c.from && t < c.to {
                let k = CGFloat(ease(c.from, c.from + 0.28, t) * (1 - ease(c.to - 0.2, c.to, t))), size: CGFloat = 40
                let w = NSAttributedString(string: c.text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold)]).size().width + 76
                g.saveGState(); g.setAlpha(k); g.translateBy(x: CGFloat(Studio.w) / 2, y: 978 + 24 * (1 - k)); g.scaleBy(x: 0.94 + 0.06 * k, y: 0.94 + 0.06 * k)
                p.shadowed(26, 8, 0.18) { p.box(CGRect(x: -w / 2, y: -41, width: w, height: 82), 41, p.color(1)) }
                p.text(c.text, CGPoint(x: 0, y: 0), size, .bold, nil, middle: true); g.restoreGState()
            }
        }
        return Data(bytes: page.data!, count: n)
    }
}

// MARK: worlds

/// A plain desktop, drawn from scratch.
class Desktop: Act {
    var dock = true
    var files: [(at: V2, name: String, chosen: Bool)] = [(V2(1510, 130), "meow.txt", false), (V2(1510, 250), "purr.txt", false)]
    override func back(_ p: Pen) {
        p.shadowed(60, 20, 0.12) { p.box(CGRect(x: 0, y: 0, width: 1600, height: 900), 30, p.color(0.902)) }
        p.g.saveGState(); p.g.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1600, height: 900), cornerWidth: 30, cornerHeight: 30, transform: nil)); p.g.clip()
        p.g.setFillColor(p.color(0.975)); p.g.fill(CGRect(x: 0, y: 0, width: 1600, height: 38))
        p.symbol("pawprint.fill", CGPoint(x: 36, y: 19), 14, p.color(0.1)); var x: CGFloat = 60
        for (i, s) in [tr("Кіт", "Cat"), tr("Файл", "File"), tr("Гратися", "Play"), tr("Спати", "Nap"), tr("Їсти", "Eat")].enumerated() { x += p.text(s, CGPoint(x: x, y: 19), 14.5, i == 0 ? .bold : .medium).width + 22 }
        p.text("9:41", CGPoint(x: 1540, y: 19), 14.5, .medium); p.symbol("wifi", CGPoint(x: 1510, y: 19), 12, p.color(0.1)); p.symbol("cat.fill", CGPoint(x: 1474, y: 19), 13, p.color(0.1))
        p.g.restoreGState()
        for f in files { p.file(f.at, f.name, chosen: f.chosen) }
        if dock {
            p.shadowed(14, 4, 0.12) { p.box(CGRect(x: 560, y: 806, width: 480, height: 78), 24, p.color(0.97)) }
            let c: [(CGFloat, CGFloat, CGFloat, String)] = [(0.36, 0.62, 0.88, "folder.fill"), (0.42, 0.72, 0.50, "message.fill"), (0.90, 0.50, 0.42, "calendar"), (0.62, 0.52, 0.84, "music.note"), (0.95, 0.72, 0.30, "photo.fill"), (0.50, 0.53, 0.57, "gearshape.fill")]
            for (i, k) in c.enumerated() { let x = 576 + CGFloat(i) * 76; p.box(CGRect(x: x, y: 817, width: 56, height: 56), 14, CGColor(srgbRed: k.0, green: k.1, blue: k.2, alpha: 1)); p.symbol(k.3, CGPoint(x: x + 28, y: 845), 22, p.color(1)) }
        }
    }
}

/// The cat at home, busy with one thing.
final class Home: Desktop {
    let sim: CatSim, room = Room(seed: 5), mind: Mind, look: (Coat, Outfit?)
    private var last = CatFrame(), clock: Float = 0, eye = V2.zero, hand = V2(-300, -300)
    private let deed: Deed, about: ThingKind?, zoom: Float, stroking: Bool
    init(_ s: Studio, _ d: Deed, about: ThingKind?, from: V2, skip: Float, seconds: Float, seed: UInt64 = 1, zoom: Float = 3.2, stroking: Bool = false, look: (Coat, Outfit?) = (.black, nil), clip: String? = nil, speaker: Speaker) {
        sim = CatSim(asset: s.asset); sim.size = 104; deed = d; self.about = about; self.zoom = zoom; self.stroking = stroking; self.look = look
        mind = Mind(sim: sim, room: room, seed: seed)
        super.init(seconds)
        room.unit = 104; room.floors = [Floor(screen: V2(20, 90), V2(1580, 790))]
        for (k, x, y) in [(ThingKind.ball, 420, 640), (.post, 760, 560), (.plant, 1040, 560), (.bowl, 1230, 720), (.box, 1330, 470), (.mouse, 230, 740)] as [(ThingKind, Float, Float)] { room.put(k, at: V2(x, y / Camera.sinP)) }
        sim.setFree(at: V2(from.x, from.y / Camera.sinP))
        mind.needs.lonely = 0; mind.needs.hunger = 0.6
        _ = mind.update(dt: 1 / 60, pointer: hand, time: 0); mind.start(d)
        while clock < skip { advance(1 / 60); if let clip, clock > 8, clock < 8.02 { mind.stayInBox(clip, facing: 1.15) } }
        eye = middle
        sim.onNoise = { speaker.play($0) }
    }
    private var middle: V2 {
        let c = sim.screenRoot + V2(0, -44); guard let k = about, let b = room[k] else { return c }
        return (c + room.screen(b) + V2(0, -30)) / 2
    }
    private func advance(_ dt: Float) {
        clock += dt
        if stroking { hand = sim.screenRoot + V2(26 * sin(clock * 11), -62) }
        last = mind.update(dt: dt, pointer: hand, time: Double(clock))
    }
    override func step(_ dt: Float) { advance(dt); eye += (middle - eye) * (1 - exp(-dt * 2.6)) }
    override var hums: [Hum: Tone] { mind.hums }
    override func shot(_ t: Float) -> Shot {
        let z = zoom * (1 + 0.05 * t / seconds), half = V2(Float(Studio.w), Float(Studio.h)) / 2 / z
        return Shot(at: simd_clamp(eye, half + 6, V2(1594, 894) - half), zoom: z)
    }
    override func cats() -> [Cat] {
        withThread(Stage.sprites(cat: last, sim: sim, room: room, together: mind.together), room).map { s in
            var v = CatView(scale: sim.unit, root: s.root, coat: look.0, outfit: look.1); v.region = (s.middle, s.half); return (s.frame, v, s.pieces)
        }
    }
    override func front(_ p: Pen) { if stroking { p.arrow(hand, 1.3) } }
}

/// The cat runs in and says hello.
final class Hello: Act {
    let sim: CatSim, words = tr("Кіт, що живе на вашому Маку", "A cat that lives on your Mac")
    private var last = CatFrame(), way: Track<V2>
    init(_ s: Studio, speaker: Speaker) {
        sim = CatSim(asset: s.asset); sim.size = 300; way = path([(0, V2(-420, 640)), (0.15, V2(-420, 640)), (0.90, V2(430, 585)), (1.02, V2(430, 585)), (1.50, V2(452, 665))])
        super.init(3.9)
        for i in 0..<30 { last = sim.update(dt: 1 / 60, input: .init(pointer: way(0)), time: Double(i) / 60 - 0.5) }
        sim.onNoise = { speaker.play($0) }
    }
    private var said = false
    override func step(_ dt: Float) { if t > 1.75, !said { said = true; sim.meow(loud: false) }; last = sim.update(dt: dt, input: .init(pointer: way(t)), time: Double(t)) }
    override func back(_ p: Pen) {
        p.shadowed(60, 20, 0.12) { p.box(CGRect(x: 0, y: 0, width: 1600, height: 900), 30, p.color(0.902)) }
        let k = CGFloat(ease(1.0, 1.5, t)), j = CGFloat(ease(1.25, 1.75, t))
        p.g.saveGState(); p.g.setAlpha(k); p.text("CATuse", CGPoint(x: 740 + 50 * (1 - k), y: 420), 190, .heavy); p.g.restoreGState()
        p.g.saveGState(); p.g.setAlpha(j); p.text(words, CGPoint(x: 752 + 50 * (1 - j), y: 555), 46, .semibold, p.color(0.32)); p.g.restoreGState()
    }
    override func cats() -> [Cat] { [(last, CatView(scale: sim.unit, root: sim.screenRoot, coat: .black), [])] }
}

/// The cat as the pointer, with the poses it knows in a row below.
final class AsPointer: Desktop {
    let sim: CatSim, asset: CatAsset
    private var last = CatFrame(), pressed = false, volume: Float = 0.25, level = false, doing = 0, scrolled: Float = 0
    private let way: Track<V2>
    private let poses: [(String, String, Float)]
    private var events: [(Float, (AsPointer) -> Void)] = []
    init(_ s: Studio, speaker: Speaker) {
        asset = s.asset; sim = CatSim(asset: s.asset); sim.size = 104
        poses = [(tr("Рух", "Move"), "Run", 0.1), (tr("Клік", "Click"), "LeftPaw", 0.2), (tr("Перетягування", "Drag"), "DragWalk", 0.1), (tr("Струсити", "Shake"), "SpinAndFall", 0.5), (tr("Гучність", "Volume"), "Meow", 0.4), (tr("Прокрутка", "Scroll"), "Roll", 0.2), (tr("Відпочинок", "Rest"), "Sleep", 0.5)]
        let a = V2(1180, 230), b = V2(700, 330)
        way = path([(0, V2(300, 520)), (0.25, V2(300, 520)), (0.95, a), (1.75, a), (2.75, b), (3.05, b), (3.5, V2(880, 480)), (6.9, V2(880, 480)), (7.3, V2(760, 420)), (8.9, V2(1040, 450))])
        super.init(9.1); dock = false; files = [(a + V2(0, -12), "meow.txt", false)]
        events = [(0, { $0.doing = 0 }), (1.15, { $0.doing = 1; $0.sim.press(.left); $0.pressed = true; $0.files[0].chosen = true }), (1.27, { $0.sim.release(); $0.pressed = false }),
                  (1.70, { $0.doing = 2; $0.sim.press(.left); $0.pressed = true }), (2.95, { $0.sim.release(); $0.pressed = false; $0.doing = 0 }), (3.6, { $0.doing = 3; $0.files[0].chosen = false }),
                  (5.75, { $0.level = true; $0.doing = 4 }), (6.0, { $0.sim.volumeChanged(to: 0.9) }), (7.2, { $0.level = false; $0.doing = 0 }), (7.45, { $0.doing = 5 })]
        for i in 0..<40 { last = sim.update(dt: 1 / 60, input: .init(pointer: way(0)), time: Double(i) / 60 - 1) }
        sim.onNoise = { speaker.play($0) }
    }
    private func hand(_ t: Float) -> V2 { way(t) + V2(t > 3.6 && t < 4.55 ? sin((t - 3.6) * 30) * 95 : 0, 0) }
    override func step(_ dt: Float) {
        while let e = events.first, e.0 <= t { e.1(self); events.removeFirst() }
        if t > 5.8, t < 6.2 { volume = 0.25 + 0.65 * ease(5.8, 6.2, t) }
        if t > 7.45, t < 8.7 { sim.scroll(7) }
        if doing == 2 { files[0].at = hand(t) + V2(0, -12) }
        last = sim.update(dt: dt, input: .init(pointer: hand(t)), time: Double(t))
    }
    override var hums: [Hum: Tone] { sim.hums }
    override func shot(_ t: Float) -> Shot {
        shots([(0, Shot(at: V2(800, 450), zoom: 1.2)), (0.45, Shot(at: V2(800, 450), zoom: 1.2)), (1.05, Shot(at: V2(1060, 330), zoom: 2.3)), (1.8, Shot(at: V2(1060, 330), zoom: 2.3)), (2.8, Shot(at: V2(760, 380), zoom: 2.2)),
               (3.4, Shot(at: V2(800, 450), zoom: 1.2)), (5.5, Shot(at: V2(800, 450), zoom: 1.2)), (6.0, Shot(at: V2(620, 385), zoom: 1.9)), (7.0, Shot(at: V2(620, 385), zoom: 1.9)), (7.6, Shot(at: V2(800, 450), zoom: 1.2))])(t)
    }
    private func seat(_ i: Int) -> V2 { V2(800 + (Float(i) - 3) * 178, 770) }
    override func back(_ p: Pen) {
        super.back(p)
        p.oval(seat(doing) + V2(0, 2), V2(52, 17), Pen.gold)
        for (i, q) in poses.enumerated() { p.text(q.0, CGPoint(x: CGFloat(seat(i).x), y: 812), 15, i == doing ? .bold : .medium, p.color(i == doing ? 0.05 : 0.35), middle: true) }
        if level {
            let r = CGRect(x: 268, y: 260, width: 46, height: 300); p.shadowed(12, 4, 0.15) { p.box(r, 23, p.color(0.98)) }
            p.g.saveGState(); p.g.addPath(CGPath(roundedRect: r, cornerWidth: 23, cornerHeight: 23, transform: nil)); p.g.clip(); p.g.setFillColor(Pen.gold); let h = 300 * CGFloat(volume); p.g.fill(CGRect(x: 268, y: 560 - h, width: 46, height: h)); p.g.restoreGState()
            p.symbol("speaker.wave.2.fill", CGPoint(x: 291, y: 532), 15, p.color(0.05))
        }
    }
    override func cats() -> [Cat] {
        poses.enumerated().map { i, q in
            let c = asset.actions[q.1]!, at = i == doing && c.loops ? t.truncatingRemainder(dividingBy: c.duration) : min(q.2, c.duration)
            return (asset.frame(c, at: at, heading: q.1 == "Roll" ? 0 : -0.75), CatView(scale: 74, root: seat(i), coat: .black), [])
        } + [(last, CatView(scale: sim.unit, root: sim.screenRoot, coat: .black), [])]
    }
    /// A little mouse shows what the hand does.
    override func front(_ p: Pen) {
        let m = hand(t) + V2(74, 92), r = CGRect(x: CGFloat(m.x) - 19, y: CGFloat(m.y) - 28, width: 38, height: 56)
        p.box(r, 19, p.color(0.25, 0.80)); p.box(r.insetBy(dx: 3, dy: 3), 16, p.color(0.97))
        p.g.saveGState(); p.g.addPath(CGPath(roundedRect: r.insetBy(dx: 3, dy: 3), cornerWidth: 16, cornerHeight: 16, transform: nil)); p.g.clip()
        if pressed { p.g.setFillColor(Pen.gold); p.g.fill(CGRect(x: r.minX, y: r.minY, width: 19, height: 25)) }
        p.g.setFillColor(p.color(0.25, 0.8)); p.g.fill(CGRect(x: r.minX, y: r.minY + 25, width: 38, height: 2)); p.g.fill(CGRect(x: r.midX - 1, y: r.minY, width: 2, height: 25)); p.g.restoreGState()
        let turn = doing == 5 ? CGFloat(sin(t * 20)) * 3 : 0
        p.box(CGRect(x: r.midX - 4, y: r.minY + 9 + turn, width: 8, height: 14), 4, doing == 5 ? Pen.gold : p.color(0.25))
    }
}

/// The real window of the program, with the cat and the hand added.
class Pane: Act {
    let studio: Studio
    init(_ s: Studio, _ seconds: Float) { studio = s; super.init(seconds) }
    var picture: CGImage { fatalError() }
    static let whole = Shot(at: V2(500, 350), zoom: 1.40)
    override func back(_ p: Pen) {
        let r = CGRect(x: 0, y: 0, width: 1000, height: 700)
        p.shadowed(70, 26, 0.28) { p.box(r, 16, p.color(0.902)) }
        p.g.saveGState(); p.g.addPath(CGPath(roundedRect: r, cornerWidth: 16, cornerHeight: 16, transform: nil)); p.g.clip()
        p.g.translateBy(x: 0, y: 700); p.g.scaleBy(x: 1, y: -1); p.g.draw(picture, in: r); p.g.restoreGState()
        for (i, c) in [(0.93, 0.42, 0.37), (0.96, 0.75, 0.31), (0.38, 0.77, 0.33)].enumerated() { p.oval(V2(27 + 21 * Float(i), 25), V2(7, 7), CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)) }
        paper(p)
    }
    func paper(_ p: Pen) {}
    /// The turntable, over the one in the picture.
    func table(_ p: Pen, _ c: V2, _ r: Float, _ tilt: Float, _ heading: Float, from y0: CGFloat, to y1: CGFloat) {
        p.g.setFillColor(p.color(0.902)); p.g.fill(CGRect(x: 0, y: y0, width: 628, height: y1 - y0))
        p.oval(c, V2(r, r * tilt), p.color(0, 0.045))
        for i in 0..<8 { let a = Float(i) * .pi / 4, d: Float = 4; p.oval(c + V2(sin(a), cos(a) * tilt) * r * 0.9, V2(d, d * tilt), p.color(0, 0.18)) }
        p.oval(c + V2(sin(heading), cos(heading) * tilt) * r * 0.9, V2(9, 9 * tilt), Pen.gold)
    }
}

/// The coat of the trailer: what is painted, when and where on the canvas of the editor.
enum MyCoat {
    struct Stroke { let t0, t1: Float, color: String, radius: Float, points: [V2] }
    static let strokes: [Stroke] = [
        .init(t0: 1.35, t1: 1.85, color: "orange", radius: 0.085, points: [V2(286, 196), V2(306, 236), V2(300, 268), V2(262, 262)]),
        .init(t0: 2.05, t1: 2.70, color: "orange", radius: 0.095, points: [V2(352, 352), V2(392, 352), V2(424, 392), V2(418, 440), V2(388, 424)]),
        .init(t0: 2.85, t1: 3.15, color: "orange", radius: 0.075, points: [V2(424, 316), V2(424, 262)]),
        .init(t0: 4.50, t1: 5.00, color: "black", radius: 0.080, points: [V2(204, 178), V2(196, 222), V2(214, 262), V2(240, 244)]),
        .init(t0: 5.20, t1: 5.65, color: "black", radius: 0.075, points: [V2(296, 402), V2(326, 424), V2(312, 462)]),
        .init(t0: 5.80, t1: 6.15, color: "black", radius: 0.075, points: [V2(412, 190), V2(396, 152), V2(372, 134)]),
        .init(t0: 7.10, t1: 7.35, color: "pink", radius: 0.030, points: [V2(222, 388), V2(232, 388)]),
    ]
    static let pitch: Float = 0.30, heading: Float = -.pi / 4, scale: Float = 580 / 1.42, root = V2(314, 350 + 0.47 * cos(0.30) * 580 / 1.42), eyes = (at: Float(8.2), name: "green")
    static func spot(_ p: V2) -> V2 { let d = (p - root) / scale; return V2(d.x, -d.y) }
    static func place(_ s: Stroke, _ k: Float) -> V2 { let x = clamp(k, 0, 1) * Float(s.points.count - 1), i = min(Int(x), s.points.count - 2); return s.points[i] + (s.points[i + 1] - s.points[i]) * (x - Float(i)) }

    /// All strokes at once.
    static func worn(_ s: Studio) throws -> Outfit {
        let painter = try Painter(renderer: s.renderer, queue: s.queue), picker = Picker(mesh: s.asset.mesh)
        painter.begin(with: .white); picker.pose(s.asset.frame(s.asset.actions["Idle"]!, at: 0, heading: heading).skin, pitch: pitch)
        for k in strokes {
            let b = Brush(color: FurColor.named(k.color).rgb, radius: k.radius, mirror: true); painter.begin(b)
            for (p, q) in zip(k.points, k.points.dropFirst()) { painter.move(through: picker.line(from: spot(p), to: spot(q), reach: b.reach)) }
            painter.end()
        }
        return Outfit(texture: painter.texture, eyes: .named(eyes.name))
    }
}

final class Painting: Pane {
    private let painter: Painter, picker: Picker, still: Clip, images: [String: CGImage]
    private var now = "orange", eyes = StartCoat.white.eyes, active: (MyCoat.Stroke, V2)?, under: SkinPoint?, done = 0
    private let hand: Track<V2>, turn: (from: Float, to: Float) = (8.7, 10.3)
    init(_ s: Studio) throws {
        painter = try Painter(renderer: s.renderer, queue: s.queue); picker = Picker(mesh: s.asset.mesh); still = s.asset.actions["Idle"]!
        images = Dictionary(uniqueKeysWithValues: ["orange", "black", "pink", "eyes"].map { ($0, s.image("editor-\($0)")) })
        let first = MyCoat.strokes.map { ($0.t0, $0.points[0]) }, last = MyCoat.strokes.map { ($0.t1, $0.points.last!) }
        var k: [(at: Float, value: V2)] = [(0, V2(560, 420)), (0.2, V2(560, 420)), (0.75, V2(851, 328)), (0.95, V2(851, 328))]
        for i in first.indices {
            k += [(first[i].0, first[i].1), (last[i].0, last[i].1)]
            if i == 2 { k += [(3.75, V2(663, 290)), (3.95, V2(663, 290))] }
            if i == 5 { k += [(6.6, V2(927, 290)), (6.75, V2(927, 290))] }
        }
        k += [(8.1, V2(812, 555)), (8.35, V2(812, 555)), (turn.from, V2(150, 590)), (turn.to, V2(480, 590))]
        hand = path(k)
        super.init(s, 10.7)
        painter.begin(with: .white)
    }
    override var picture: CGImage { images[now]! }
    private var heading: Float { MyCoat.heading + 2 * .pi * ease(turn.from, turn.to, t) }
    private var frame: CatFrame { studio.asset.frame(still, at: 0, heading: heading) }
    override func step(_ dt: Float) {
        if t > 0.85, now == "orange", t > 3.85 { now = "black" }
        if t > 6.7, now == "black" { now = "pink" }
        if t > MyCoat.eyes.at, now == "pink" { now = "eyes"; eyes = MyCoat.eyes.name }
        picker.pose(frame.skin, pitch: MyCoat.pitch)
        under = nil
        guard let s = MyCoat.strokes.first(where: { t >= $0.t0 && t <= $0.t1 + dt }) else { if active != nil { painter.end(); active = nil }; hover(); return }
        let b = Brush(color: FurColor.named(s.color).rgb, radius: s.radius, mirror: true), p = MyCoat.place(s, (t - s.t0) / (s.t1 - s.t0))
        if active == nil { painter.begin(b); painter.move(through: [picker.pick(MyCoat.spot(p))]) } else { painter.move(through: picker.line(from: MyCoat.spot(active!.1), to: MyCoat.spot(p), reach: b.reach)) }
        active = (s, p); under = picker.pick(MyCoat.spot(p))
    }
    /// Between two strokes the ring of the brush stays on the skin.
    private func hover() { if t > 1.1, t < 7.6, hand(t).x < 600 { under = picker.pick(MyCoat.spot(hand(t))) } }
    override func shot(_ t: Float) -> Shot {
        let w = Pane.whole, near = Shot(at: V2(330, 330), zoom: 2.15), paints = Shot(at: V2(640, 330), zoom: 1.85)
        return shots([(0, w), (0.8, w), (1.5, near), (3.1, near), (3.7, paints), (4.0, paints), (4.6, near), (6.0, near), (6.6, w), (8.5, w), (9.3, Shot(at: V2(320, 345), zoom: 1.75))])(t)
    }
    override func paper(_ p: Pen) { table(p, MyCoat.root, MyCoat.scale * 0.62, sin(MyCoat.pitch), heading, from: 440, to: 612) }
    override func cats() -> [Cat] {
        var v = CatView(scale: MyCoat.scale, root: MyCoat.root, coat: .black, outfit: Outfit(texture: painter.texture, eyes: .named(eyes))); v.pitch = MyCoat.pitch; v.closeUp = true
        if let under, turn.from > t { v.brush = (under, active?.0.radius ?? MyCoat.strokes.first { $0.t0 > t }?.radius ?? 0.08, true) }
        // the little portrait of the coat in the panel
        return [(frame, v, []), (studio.asset.frame(still, at: 0, heading: -0.75), CatView(scale: 74 * 0.66, root: V2(733 + 37, 21 + 74 * 0.80), coat: .black, outfit: Outfit(texture: painter.texture, eyes: .named(eyes))), [])]
    }
    override func front(_ p: Pen) { if under == nil || t > turn.from { p.arrow(hand(t), 1.15) } }
}

final class Mechanics: Pane {
    private let images: [String: CGImage], outfit: Outfit
    private var clip = "Walk", bones = false, at: Float = 0
    private let hand = path([(0, V2(560, 520)), (0.7, V2(560, 520)), (1.35, V2(813, 668)), (1.6, V2(813, 668)), (2.1, V2(170, 610)), (3.6, V2(500, 610)), (4.2, V2(700, 162)), (4.5, V2(700, 162)), (5.7, V2(700, 162)), (6.1, V2(927, 306)), (7.9, V2(927, 306))])
    init(_ s: Studio) throws {
        images = Dictionary(uniqueKeysWithValues: ["Walk", "Walk-bones", "Sprint-bones", "Pounce-bones"].map { ($0, s.image("mechanics-\($0)")) }); outfit = try MyCoat.worn(s)
        super.init(s, 7.9)
    }
    override var picture: CGImage { images[clip + (bones ? "-bones" : "")]! }
    private var heading: Float { -.pi / 4 + 2 * .pi * ease(2.15, 3.6, t) }
    private var current: Clip { studio.asset.actions[clip]! }
    private var last: Int { current.frames - (current.loops ? 2 : 1) }
    override func step(_ dt: Float) {
        at += dt
        if t > 1.45 { bones = true }
        if t > 4.3, clip == "Walk" { clip = "Sprint"; at = 0 }
        if t > 6.2, clip == "Sprint" { clip = "Pounce"; at = 0 }
        if at >= Float(last + 1) / Clip.fps { at = 0 }
    }
    override func shot(_ t: Float) -> Shot {
        let w = Pane.whole, near = Shot(at: V2(320, 390), zoom: 2.3), side = Shot(at: V2(430, 360), zoom: 1.62)
        return shots([(0, w), (1.5, w), (2.2, near), (3.6, near), (4.2, side), (7.9, side)])(t)
    }
    override func paper(_ p: Pen) {
        table(p, V2(314, 465.5), 251.2 * 1.03, Camera.sinP, heading, from: 180, to: 640)
        // the slider runs with the clip
        let n = min(Int(at * Clip.fps), last), k = p.color(0.935); p.g.setFillColor(k); p.g.fill(CGRect(x: 776, y: 562, width: 210, height: 24)); p.g.fill(CGRect(x: 899, y: 526, width: 84, height: 24))
        p.box(CGRect(x: 780, y: 572, width: 202, height: 4), 2, p.color(0, 0.16)); let x = 787 + 188 * Float(n) / Float(max(last, 1)); p.oval(V2(x, 574), V2(8, 8), p.color(1)); p.oval(V2(x, 574), V2(6, 6), p.color(0))
        p.text("\(n + 1) / \(last + 1)", CGPoint(x: 903, y: 538), 13, .regular, p.color(0.45))
    }
    override func cats() -> [Cat] { [(studio.asset.frame(current, at: at, heading: heading), CatView(scale: 251.2, root: V2(314, 465.5), coat: .black, showBones: bones, outfit: outfit), [])] }
    override func front(_ p: Pen) { p.arrow(hand(t), 1.15) }
}

/// Everything it can do, in every coat.
final class Everything: Act {
    private let asset: CatAsset, coats: [Outfit?], rows = [6, 7, 7, 6]
    private let names = ["Idle", "Walk", "Run", "Jump", "Stretch", "Eat", "LeftPaw", "Sprint", "Sit", "Groom", "Meow", "Scratch", "Pounce", "Sleep", "Roll", "BothPaws", "PurrAndTurn", "Push", "Stalk", "Sniff", "Loading", "WakeUp", "SpinAndFall", "RightPaw", "LieDown", "Carried"]
    init(_ s: Studio) throws {
        asset = s.asset
        coats = try StartCoat.allCases.map { p in let q = try Painter(renderer: s.renderer, queue: s.queue); q.begin(with: p); return Outfit(texture: q.texture, eyes: .named(p.eyes)) } + [MyCoat.worn(s)]
        super.init(4.6)
    }
    private func seat(_ i: Int) -> V2 {
        var i = i, r = 0; while i >= rows[r] { i -= rows[r]; r += 1 }
        return V2(800 + (Float(i) - Float(rows[r] - 1) / 2) * 212, 232 + Float(r) * 200)
    }
    private static let mine = 16
    override func shot(_ t: Float) -> Shot { shots([(0, Shot(at: seat(Everything.mine) + V2(0, -46), zoom: 4.2)), (0.9, Shot(at: seat(Everything.mine) + V2(0, -46), zoom: 3.9)), (2.6, Shot(at: V2(800, 450), zoom: 1.2)), (4.6, Shot(at: V2(800, 450), zoom: 1.17))])(t) }
    override func back(_ p: Pen) {
        p.shadowed(60, 20, 0.12) { p.box(CGRect(x: 0, y: 0, width: 1600, height: 900), 30, p.color(0.902)) }
        p.oval(seat(Everything.mine), V2(66, 24), Pen.gold)
    }
    override func cats() -> [Cat] {
        names.indices.map { i in
            let c = asset.actions[names[i]]!, long = c.duration + (c.loops ? 0 : 0.5), k = min((t + Float(i) * 0.37).truncatingRemainder(dividingBy: long), c.duration)
            return (asset.frame(c, at: i == Everything.mine ? min(t, c.duration) : k, heading: i % 3 == 1 ? 0.8 : -0.75), CatView(scale: 112, root: seat(i), coat: .black, outfit: i == Everything.mine ? coats[8] : coats[(i * 5 + 1) % 8]), [])
        }
    }
}

/// The cat asleep in its box, and where to get it.
final class Goodbye: Act {
    private let home: Home
    init(_ s: Studio, speaker: Speaker) throws {
        home = Home(s, .box, about: .box, from: V2(1150, 560), skip: 12, seconds: 5.2, look: (.black, try MyCoat.worn(s)), clip: "LieDown", speaker: speaker)
        super.init(5.2)
    }
    override func step(_ dt: Float) { home.t = t; home.step(dt) }
    override var hums: [Hum: Tone] { home.hums }
    override func back(_ p: Pen) {
        p.shadowed(60, 20, 0.12) { p.box(CGRect(x: 0, y: 0, width: 1600, height: 900), 30, p.color(0.902)) }
        func say(_ from: Float, _ f: (CGFloat) -> Void) { let k = CGFloat(ease(from, from + 0.5, t)); p.g.saveGState(); p.g.setAlpha(k); f(40 * (1 - k)); p.g.restoreGState() }
        say(0.3) { p.text("CATuse", CGPoint(x: 800 + $0, y: 330), 170, .heavy) }
        say(0.55) { p.text(tr("Безкоштовно для macOS 14 і новіших", "Free for macOS 14 and later"), CGPoint(x: 810 + $0, y: 455), 38, .semibold, p.color(0.32)) }
        say(0.8) { p.box(CGRect(x: 810 + $0, y: 520, width: 560, height: 76), 38, Pen.gold); p.text("github.com/GKlizze/CATuse", CGPoint(x: 1090 + $0, y: 558), 34, .bold, nil, middle: true) }
    }
    override func cats() -> [Cat] {
        let b = home.room.screen(home.room[.box]!)
        return home.cats().filter { !$0.pieces.isEmpty && simd_distance($0.view.root, b) < 60 }.map { c in var v = c.view; v.root = V2(410, 590) + (v.root - b) * 3.1; v.scale *= 3.1; return (c.frame, v, c.pieces) }
    }
}

let acts = ["hello", "yarn", "post", "plant", "bowl", "love", "pointer", "paint", "all", "bones", "goodbye"]

/// Films one act: raw pictures into `out`, its sound into `out`.wav.
func trailer(_ name: String, to out: String, asset: CatAsset, queue: MTLCommandQueue, renderer: CatRenderer, pictures: String, fps: Int, half: Int) throws {
    let s = Studio(asset: asset, queue: queue, renderer: renderer, pictures: URL(fileURLWithPath: pictures), half: half), speaker = Speaker(bank: try SoundBank.bundled(), offline: true)
    speaker.set(volume: 1); speaker.set(left: 0, width: 1600); speaker.set(pitch: Voice.pitch(coat: .black))
    let a: Act, right = V2(900, 0), left = V2(-900, 0)
    switch name {
    case "hello": a = Hello(s, speaker: speaker); a.goes = V2(0, 700)
    case "yarn": a = Home(s, .ball, about: .ball, from: V2(720, 470), skip: 3.1, seconds: 4.8, speaker: speaker); a.captions = [(0.3, 4.7, tr("Він живе своїм життям", "It lives its own life"))]; a.comes = V2(0, -700); a.goes = right
    case "post": a = Home(s, .scratch, about: .post, from: V2(560, 600), skip: 1.6, seconds: 2.5, speaker: speaker); a.captions = [(0.15, 2.4, tr("Точить кігті", "Scratches"))]; a.comes = left; a.goes = right
    case "plant": a = Home(s, .mischief, about: .plant, from: V2(900, 620), skip: 5.0, seconds: 3.4, speaker: speaker); a.captions = [(0.15, 3.3, tr("Скидає вазони", "Knocks things over"))]; a.comes = left; a.goes = right
    case "bowl": a = Home(s, .eat, about: .bowl, from: V2(1420, 700), skip: 1.8, seconds: 2.4, speaker: speaker); a.captions = [(0.15, 2.3, tr("Їсть, коли зголодніє", "Eats when it gets hungry"))]; a.comes = left; a.goes = left
    case "love": a = Home(s, .sit, about: nil, from: V2(600, 480), skip: 3.7, seconds: 3.4, zoom: 4.2, stroking: true, speaker: speaker); a.captions = [(0.15, 3.3, tr("Муркоче, коли його гладять", "Purrs when you stroke it"))]; a.comes = right; a.goes = V2(0, 600)
    case "pointer": a = AsPointer(s, speaker: speaker); a.captions = [(0.2, 3.2, tr("Або стає вашим курсором", "Or becomes your pointer"))]; a.comes = V2(0, -700); a.goes = right
    case "paint": a = try Painting(s); a.captions = [(0.2, 3.2, tr("Розфарбуйте власного кота", "Paint a cat of your own")), (8.6, 10.6, tr("Кіт одразу це одягне", "The cat wears it at once"))]; a.comes = left
    case "all": a = try Everything(s); a.captions = [(1.6, 4.5, tr("26 анімацій у будь-якому хутрі", "26 animations in any coat"))]; a.goes = right
    case "bones": a = try Mechanics(s); a.captions = [(0.2, 3.4, tr("Справжній скелет під хутром", "A real skeleton under the fur"))]; a.comes = left; a.goes = V2(0, 700)
    case "goodbye": a = try Goodbye(s, speaker: speaker); a.comes = V2(0, -700)
    default: print("acts: \(acts.joined(separator: " "))"); exit(2)
    }
    if !FileManager.default.fileExists(atPath: out) { FileManager.default.createFile(atPath: out, contents: nil) }
    let file = FileHandle(forWritingAtPath: out)!, frames = Int((a.seconds * Float(fps)).rounded()), steps = 60 / fps; var l: [Float] = [], r: [Float] = []
    for i in 0..<frames {
        for k in 0..<steps {
            a.t = Float(i * steps + k) / 60; a.step(1 / 60); speaker.hum(a.hums, dt: 1 / 60)
            let x = speaker.render(1 / 60); l += x.left; r += x.right
        }
        try autoreleasepool { try file.write(contentsOf: s.picture(a, fps: Float(fps))) }
    }
    try file.close(); try SoundFile.write(l, r, to: URL(fileURLWithPath: out + ".wav"))
}
