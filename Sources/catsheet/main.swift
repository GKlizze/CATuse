import AppKit
import CatCore
import CatRender
import CatSound
import Metal
import simd

// Renders cat pictures to PNG for comparison with the reference.
//   catsheet clips out.png [--orange] [--bones] [--cell 260] [--heading -45] [--n 8] Name Name ...
//   (--t0 s --t1 s: only that part of the clip; --glb file: use another model)
//   (--pattern 0...7: a coat to start painting from; --coat file.png: a painted one; --eyes name; --pitch degrees)
//   catsheet sim out.png [--script file-name-of-built-in script]
//   catsheet things out.png                      every thing in a few states
//   catsheet life out.png [--deed name] [--clip name: stay in the box with it] [--seed n] [--from s] [--step s] [--n columns] [--zoom z] [--mouse still|run|stroke|twirl]
//                                                the cat's own life, followed closely
//   catsheet film out.rgba [--seconds s] [--seed n]  a show of everything that can be heard: raw pictures of 1400 x 880 at 30 a second, for a pipe
//                                                into ffmpeg, and out.rgba.wav
//   catsheet trailer out.rgba act [--pictures folder] [--lang uk|en] [--fps 60] [--half 1]   one act of the trailer, see scripts/trailer.sh
let args = Array(CommandLine.arguments.dropFirst())
func opt(_ n: String, _ d: String) -> String { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? d }
let flags = Set(args.filter { $0.hasPrefix("--") })
var plain: [String] = [], skip = false
for a in args { if skip { skip = false; continue }; if ["--cell", "--heading", "--n", "--script", "--from", "--step", "--glb", "--t0", "--t1", "--dist", "--time", "--dir", "--pattern", "--coat", "--eyes", "--pitch", "--deed", "--seed", "--mouse", "--w", "--h", "--zoom", "--seconds", "--clip", "--way", "--pictures", "--fps", "--half", "--lang"].contains(a) { skip = true; continue }; if !a.hasPrefix("--") { plain.append(a) } }
guard plain.count >= 2, let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { print("usage: catsheet clips|sim out.png ..."); exit(2) }
let glb = opt("--glb", "")
let asset = try glb.isEmpty ? CatAsset.bundled() : CatAsset(data: Data(contentsOf: URL(fileURLWithPath: glb)))
let renderer = try CatRenderer(device: device, asset: asset, format: .rgba8Unorm)
let cell = Int(opt("--cell", "260"))!, coat: Coat = flags.contains("--orange") ? .orange : .black
let bones = flags.contains("--bones")
var painter: Painter?, outfit: Outfit?
if let k = Int(opt("--pattern", "-")), let p = StartCoat(rawValue: k) {
    painter = try Painter(renderer: renderer, queue: queue); painter!.begin(with: p)
    outfit = Outfit(texture: painter!.texture, eyes: .named(opt("--eyes", p.eyes)))
}
if case let path = opt("--coat", ""), !path.isEmpty {
    guard let px = CoatStore.readPNG(URL(fileURLWithPath: path)), let t = Painter.texture(px, queue) else { print("not a coat: \(path)"); exit(1) }
    outfit = Outfit(texture: t, eyes: .named(opt("--eyes", "gold")))
}

func save(_ tiles: [(CatFrame, CatView)], columns: Int, to path: String) {
    let rows = (tiles.count + columns - 1) / columns, W = columns * cell, H = rows * cell
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: cell, height: cell, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!
    var px = [UInt8](repeating: 0, count: cell * cell * 4)
    for (i, (f, v)) in tiles.enumerated() {
        let c = queue.makeCommandBuffer()!
        renderer.encode(c, frame: f, view: v, target: t, clear: MTLClearColor(red: 0.902, green: 0.902, blue: 0.902, alpha: 1))
        c.commit(); c.waitUntilCompleted()
        t.getBytes(&px, bytesPerRow: cell * 4, from: MTLRegionMake2D(0, 0, cell, cell), mipmapLevel: 0)
        let x = i % columns * cell, y = i / columns * cell
        let base = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for r in 0..<cell { _ = px.withUnsafeBytes { memcpy(base + ((y + r) * W + x) * 4, $0.baseAddress! + r * cell * 4, cell * 4) } }
    }
    let img = ctx.makeImage()!, dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
}

func frame(_ clip: Clip, _ t: Float, _ heading: Float) -> CatFrame { asset.frame(clip, at: t, heading: heading) }

let scale = Float(cell) * 0.56
var view = CatView(scale: scale, root: V2(Float(cell) * 0.5, Float(cell) * 0.74), coat: coat, showBones: bones, outfit: outfit)
view.pitch = Float(opt("--pitch", "21.4"))! * .pi / 180
if plain[0] == "clips" {
    let n = Int(opt("--n", "8"))!
    var tiles: [(CatFrame, CatView)] = []
    for name in plain.dropFirst(2) {
        if name == "turn" {
            for k in 0..<n { tiles.append((frame(asset.actions["Idle"]!, 0, -.pi / 4 + Float(k) / Float(n) * 2 * .pi), view)) }
            continue
        }
        guard let c = asset.actions[name] ?? asset.motions.first(where: { $0.name == name }) else { print("no clip \(name); have \(asset.actions.keys.sorted())"); exit(1) }
        let a = Float(opt("--t0", "0"))!, b = min(Float(opt("--t1", "99"))!, c.duration)
        for k in 0..<n { tiles.append((frame(c, a + (b - a) * Float(k) / Float(c.loops && b - a >= c.duration - 1e-4 ? n : max(n - 1, 1)), Float(opt("--heading", "-45"))! * .pi / 180), view)) }
    }
    save(tiles, columns: n, to: plain[1])
}

// A scripted mouse, to watch the whole simulation without touching the real one.
if plain[0] == "sim" {
    guard !asset.motions.isEmpty else { print("cat.glb was built with --fast and has no motion clips: run scripts/art.sh"); exit(1) }
    typealias Step = (until: Float, at: (Float) -> V2)
    func line(_ a: V2, _ b: V2, _ t0: Float, _ t1: Float) -> (Float) -> V2 { { t in a + (b - a) * smooth(t0, t1, t) } }
    let O = V2(500, 500)
    var events: [(Float, (CatSim) -> Void)] = []
    var path: (Float) -> V2 = { _ in O }, end: Float = 3
    switch opt("--script", "run") {
    case "run":
        let r = V2(900, 500), d = V2(900, 800), l = V2(300, 640)
        path = { t in t < 0.4 ? O : t < 1.4 ? line(O, r, 0.4, 0.9)(t) : t < 2.4 ? line(r, d, 1.4, 1.8)(t) : line(d, l, 2.4, 3.0)(t) }; end = 3.6
    case "flick": let D = Float(opt("--dist", "700"))!, T = Float(opt("--time", "0.5"))!, g = Float(opt("--dir", "0"))! * .pi / 180
        path = { t in let k = min(max((t - 0.4) / T, 0), 1), e = k * k * k * (10 + k * (6 * k - 15)); return O + V2(cos(g), sin(g)) * D * e }; end = 3
    case "loop": let S = Float(opt("--dist", "900"))!, R: Float = 300; path = { t in let a = max(0, t - 0.4) * S / R; return O + V2(sin(a), 1 - cos(a)) * R }; end = 4
    case "walk": path = { t in O + V2(max(0, t - 0.3) * 60, 0) }; end = 3.3
    case "circle": path = { t in O + V2(cos(t * 2.5) - 1, sin(t * 2.5)) * 160 }; end = 3
    case "click": events = [(0.5, { $0.press(.left) }), (0.6, { $0.release() }), (1.6, { $0.press(.right) }), (1.7, { $0.release() }), (2.7, { $0.press(.middle) }), (2.8, { $0.release() })]; end = 3.9
    case "roll": for k in 0..<60 { events.append((0.4 + Float(k) / 60, { $0.scroll(7) })) }; end = 2.4
    case "drag": events = [(0.4, { $0.press(.left) }), (2.4, { $0.release() })]; path = { t in line(O, V2(760, 560), 0.6, 2.1)(t) }; end = 3
    case "rest": end = 26
    case "shake": path = { t in O + V2(t > 0.4 && t < 1.6 ? sin((t - 0.4) * 26) * 90 : 0, 0) }; end = 4.5
    case "wiggle": path = { t in O + V2(t > 0.4 && t < 1.6 ? sin((t - 0.4) * 15) * 40 : 0, 0) }; end = 4.5
    default: break
    }
    let sim = CatSim(asset: asset)
    let shots = Int(opt("--n", "8"))! * 3, dt: Float = 1 / 60
    let from = Float(opt("--from", "0"))!, gap = Float(opt("--step", "\((end - from) / Float(shots))"))!
    var tiles: [(CatFrame, CatView)] = [], t: Float = 0, due = from, modes: [String] = []
    while t < end + 1e-3, tiles.count < shots {
        for (at, f) in events where at > t - dt && at <= t { f(sim) }
        let f = sim.update(dt: dt, input: .init(pointer: path(t)), time: Double(t))
        if t >= due - 1e-3 {
            due += gap
            // keep the pointer in the middle of the tile
            let c = V2(repeating: Float(cell) / 2), k = Float(cell) / 230
            var g = f
            let p = path(t) - sim.screenRoot
            g.marks.append(Mark(.ellipse(ring: 0), at: V2(p.x, -p.y) / sim.unit, size: V2(repeating: 0.02), color: SIMD4(1, 0, 0.3, 1)))
            if flags.contains("--follow") { tiles.append((g, CatView(scale: Float(cell) * 0.52, root: V2(Float(cell) * 0.5, Float(cell) * 0.74), coat: coat))) }
            else { tiles.append((g, CatView(scale: sim.unit * k, root: c + (sim.screenRoot - path(t)) * k, coat: coat))) }
            modes.append("\(sim.mode)"); if flags.contains("--log") { print(String(format: "%.3f", t), sim.gait, "body", sim.speed, "clip", sim.gaitSpeed) }
        }
        t += dt
    }
    save(tiles, columns: shots / 3, to: plain[1])
    print(opt("--script", "run"), "searches", sim.searches, modes.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } })
}

/// The loose end of the yarn as marks behind the ball; the program itself draws it as a line of its own.
func withThread(_ sprites: [Sprite], _ room: Room) -> [Sprite] {
    var out = sprites
    guard let b = out.firstIndex(where: { $0.name == .thing(.ball) }), room.thread.count > 2 else { return out }
    let p = room.threadOnScreen.map { let q = ($0 - out[b].root) / room.unit; return V2(q.x, -q.y) }
    guard simd_distance(p[0], p.last!) > 0.1 else { return out }
    var line = [p[0]]
    for i in 1..<p.count - 1 { let a = line.last!, e = (p[i] + p[i + 1]) / 2; for k in 1...4 { let t = Float(k) / 4; line.append(a * (1 - t) * (1 - t) + p[i] * 2 * t * (1 - t) + e * t * t) } }
    var marks: [Mark] = []
    for (r, c) in [(Float(0.031), SIMD4<Float>(0.961, 0.961, 0.961, 1)), (0.011, SIMD4(0.84, 0.31, 0.35, 1))] { for (a, e) in zip(line, line.dropFirst()) { marks.append(Mark(.capsule(to: e), at: a, size: V2(r, 0), color: c, behind: true)) } }
    out[b].frame.marks = marks + out[b].frame.marks
    return out
}

/// The whole scene around a point of the screen.
func scene(_ sprites: [Sprite], _ unit: Float, centre: V2, zoom k: Float, _ extra: [Mark] = [], into t: MTLTexture, size: V2) {
    let c = queue.makeCommandBuffer()!
    for (i, s) in (sprites.isEmpty ? [] : sprites).enumerated() {
        var v = CatView(scale: unit * k, root: size / 2 + (s.root - centre) * k, coat: coat, outfit: outfit); v.region = (s.middle, s.half)
        var f = s.frame; if s.name == .cat { f.marks += extra }
        renderer.encode(c, frame: f, view: v, things: s.pieces, target: t, clear: i == 0 ? MTLClearColor(red: 0.902, green: 0.902, blue: 0.902, alpha: 1) : nil)
    }
    c.commit(); c.waitUntilCompleted()
}
func sheet(_ n: Int, columns: Int, w: Int, h: Int, to path: String, _ draw: (Int, MTLTexture) -> Void) {
    let rows = (n + columns - 1) / columns, W = columns * w, H = rows * h
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!, base = ctx.data!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<n { draw(i, t); t.getBytes(base + (i / columns * h * W + i % columns * w) * 4, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
}
renderer.hoards = true

if plain[0] == "things" {
    var states: [Thing] = ThingKind.allCases.map { Thing($0, at: .zero) }
    states[0].turn = Quat(angle: 0.7, axis: simd_normalize(V3(1, 0.4, 0.2))); states[1].heading = -0.9; states[3].heading = -0.42
    var a = states[1]; a.heading = 0.7; a.wound = 2; states.append(a)
    a = states[2]; a.fill = 0.3; states.append(a); a.fill = 0; states.append(a)
    a = states[3]; a.y = 0.24; states.append(a)
    a = states[5]; a.lean.x = 0.3; a.leanTo = 1.2; states.append(a); a.lean.x = 1.42; a.spilled = 1; states.append(a)
    sheet(states.count, columns: 6, w: cell, h: cell, to: plain[1]) { i, t in
        let p = ThingPicture(states[i]); var f = CatFrame(); f.marks = p.marks
        scene([Sprite(name: .thing(states[i].kind), frame: f, pieces: p.pieces, root: .zero, middle: p.middle, half: p.half, order: 0)], Float(cell) * 0.6, centre: V2(0, -Float(cell) * 0.22), zoom: 1, into: t, size: V2(repeating: Float(cell)))
    }
}

if plain[0] == "life" {
    guard !asset.motions.isEmpty else { print("cat.glb was built with --fast and has no motion clips: run scripts/art.sh"); exit(1) }
    let columns = Int(opt("--n", "8"))!, rows = 3, gap = Float(opt("--step", "0.25"))!, from = Float(opt("--from", "0"))!, dt: Float = 1 / 60, zoom = Float(opt("--zoom", "1.6"))!
    let w = Int(opt("--w", "\(cell)"))!, h = Int(opt("--h", "\(cell)"))!
    let sim = CatSim(asset: asset), room = Room(seed: 5), mind = Mind(sim: sim, room: room, seed: UInt64(opt("--seed", "1"))!)
    room.floors = [Floor(screen: V2(0, 30), V2(1400, 850))]
    for k in ThingKind.allCases { room.put(k, at: room.home(k)) }
    var t: Float = 0, O = V2(700, 600)
    sim.setFree(at: room.forCat(V2(700, 760 / Camera.sinP)))
    let first = mind.update(dt: dt, pointer: O, time: 0); _ = first
    if let d = Deed.allCases.first(where: { "\($0)" == opt("--deed", "") }) { mind.start(d) }
    var said = "", clip = opt("--clip", "")
    func next() -> CatFrame {
        t += dt
        switch opt("--mouse", "still") {
        case "run": O = V2(700 + 420 * sin(t * 0.9), 620 + 120 * sin(t * 1.7))
        case "stroke": O = sim.screenRoot + V2(26 * sin(t * 9), -30)
        case "yarn":                                     // takes the ball by hand and carries it about
            let b = room[.ball]!
            if t < 0.1 { O = room.screen(b) - V2(0, 10); room.grab(.ball, at: O) }
            else if t < 4 { O += V2(3.4 * cos(t * 1.6), -1.6 * sin(t * 1.6)) * (t < 3 ? 1 : 0); room.drag(to: O) } else { room.letGo() }
        case "twirl": O = V2(600 + 40 * sin(t * 15), 640)
        default: break
        }
        let f = mind.update(dt: dt, pointer: O, time: Double(t))
        if !clip.isEmpty, t > 8 { mind.stayInBox(clip, facing: Float(opt("--way", "-0.55"))!); clip = "" }
        if "\(mind.deed)" != said { said = "\(mind.deed)"; print(String(format: "%6.1f s", t), said) }
        return f
    }
    while t < from { _ = next() }
    sheet(columns * rows, columns: columns, w: w, h: h, to: plain[1]) { i, tex in
        var f = CatFrame()
        for _ in 0..<max(1, Int((gap / dt).rounded())) { f = next() }
        let me = opt("--mouse", "") == "yarn" ? room.screen(room[.ball]!) : sim.screenRoot, at = (O - me) / sim.unit
        let mouse = Mark(.ellipse(ring: 0), at: V2(at.x, -at.y), size: V2(repeating: 0.03), color: SIMD4(1, 0, 0.3, 1))
        scene(withThread(Stage.sprites(cat: f, sim: sim, room: room, together: mind.together), room), sim.unit, centre: flags.contains("--wide") ? V2(700, 440) : me + V2(0, -30), zoom: zoom, [mouse], into: tex, size: V2(Float(w), Float(h)))
        if flags.contains("--log") { print(String(format: "%.2f", t), sim.mode, sim.gait, String(format: "%.2f u/s", sim.walker?.speed ?? 0)) }
    }
}

// Pictures and sound together. The pointer and the hand follow a little script, everything else is up to the cat.
if plain[0] == "film" {
    let w = 1400, h = 880, dt: Float = 1 / 60, end = Float(opt("--seconds", "60"))!
    let sim = CatSim(asset: asset), room = Room(seed: 5), mind = Mind(sim: sim, room: room, seed: UInt64(opt("--seed", "1"))!)
    let speaker = Speaker(bank: try SoundBank.bundled(), offline: true)
    speaker.set(volume: 1); speaker.set(left: 0, width: Float(w)); speaker.set(pitch: Voice.pitch(coat: coat))
    var heard: [String] = [], t: Float = 0, hand = V2(640, 520), stroking = false
    sim.onNoise = { speaker.play($0); heard.append(String(format: "%.2f %@ %.2f", t, $0.noise.rawValue, $0.gain)) }
    room.floors = [Floor(screen: V2(0, 30), V2(Float(w), 850))]
    for (k, x, up) in [(ThingKind.bowl, 330, 1.0), (.post, 480, 2.6), (.plant, 700, 2.2), (.mouse, 860, 0.8), (.ball, 960, 1.6), (.box, 1080, 1.2)] as [(ThingKind, Float, Float)] { room.put(k, at: V2(x, room.floors[0].max.y - up * 72)) }
    sim.setFree(at: room.forCat(V2(620, 760 / Camera.sinP)))
    mind.needs.hunger = 0.75; mind.needs.lonely = 0
    // what happens next, at the earliest when; the last ones wait until the cat has nothing else in mind
    var script: [(Float, () -> Void)] = [
        (0.5, { mind.call() }), (3.4, { stroking = true }), (8.0, { stroking = false; hand = V2(700, 300) }), (9.0, { room.tap(.bowl) }), (19.0, { mind.start(.scratch) }), (27.0, { room.tap(.mouse); mind.start(.mouse) }),
        (36.0, { mind.start(.mischief) }), (48, { mind.start(.sit) }), (50, { mind.poke() }), (53, { mind.start(.box) }), (60, { mind.needs.tired = 1; mind.start(.nap) })]
    let out = FileHandle(forWritingAtPath: plain[1]) ?? { FileManager.default.createFile(atPath: plain[1], contents: nil); return FileHandle(forWritingAtPath: plain[1])! }()
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let tex = device.makeTexture(descriptor: d)!; var px = Data(count: w * h * 4), left: [Float] = [], right: [Float] = [], n = 0
    while t < end {
        while let s = script.first, s.0 <= t { s.1(); script.removeFirst() }
        if stroking { hand = sim.screenRoot + V2(16 * sin(t * 15), -30); mind.needs.bored = 0.2 }
        let f = mind.update(dt: dt, pointer: hand, time: Double(t))
        speaker.hum(mind.hums, dt: dt)
        let s = speaker.render(Double(dt)); left += s.left; right += s.right
        if n % 2 == 0 {
            let at = (hand - sim.screenRoot) / sim.unit
            scene(withThread(Stage.sprites(cat: f, sim: sim, room: room, together: mind.together), room), sim.unit, centre: V2(Float(w), Float(h)) / 2, zoom: 1, [Mark(.ellipse(ring: 0), at: V2(at.x, -at.y), size: V2(repeating: 0.05), color: SIMD4(1, 0, 0.3, 1))], into: tex, size: V2(Float(w), Float(h)))
            px.withUnsafeMutableBytes { tex.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
            try out.write(contentsOf: px)
        }
        t += dt; n += 1
    }
    try out.close()
    try SoundFile.write(left, right, to: URL(fileURLWithPath: plain[1] + ".wav"))
    print(heard.joined(separator: "\n")); print("loudest sample", max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0))
}

if plain[0] == "trailer" {
    Tongue.shared.language = .init(rawValue: opt("--lang", "en"))!
    try trailer(plain.count > 2 ? plain[2] : "", to: plain[1], asset: asset, queue: queue, renderer: renderer, pictures: opt("--pictures", "build/pictures"), fps: Int(opt("--fps", "60"))!, half: Int(opt("--half", "1"))!)
}

// A few strokes of the brush, to look at the painting without a window.
if plain[0] == "paint" {
    let painter = try painter ?? Painter(renderer: renderer, queue: queue), picker = Picker(mesh: asset.mesh), still = asset.actions["Idle"]!
    func stroke(_ heading: Float, _ pitch: Float, _ b: Brush, _ line: [V2]) {
        let d = Float.pi / 180, f = frame(still, 0, heading * d); picker.pose(f.skin, pitch: pitch * d)
        painter.begin(b)
        painter.move(through: [picker.pick(line[0])])
        for (p, q) in zip(line, line.dropFirst()) { painter.move(through: picker.line(from: p, to: q, reach: b.reach)) }
        painter.end()
    }
    func rgb(_ n: String) -> SIMD3<Float> { FurColor.named(n).rgb }
    painter.begin(with: StartCoat(rawValue: Int(opt("--pattern", "0"))!)!)
    stroke(0, 21, Brush(color: rgb("pink"), radius: 0.016), [V2(-0.01, 0.36), V2(0.01, 0.36)])
    for k in 0..<4 { stroke(80, 21, Brush(color: rgb("red"), radius: 0.018, mirror: true), [V2(-0.18 + 0.08 * Float(k), 0.5), V2(-0.20 + 0.08 * Float(k), 0.2)]) }
    stroke(-20, 21, Brush(color: rgb("smoke"), radius: 0.06, soft: true), [V2(0.10, 0.80), V2(0.16, 0.90)])
    stroke(-45, 21, Brush(color: rgb("blue"), radius: 0.05), [V2(-0.5, 0.1), V2(0.5, 0.12)])
    stroke(-90, 21, Brush(color: nil, radius: 0.02), [V2(-0.5, 0.12), V2(0.5, 0.12)])
    // cost of one picture of a stroke with a big brush
    picker.pose(frame(still, 0, .pi / 2).skin, pitch: 0.37); _ = painter.pixels()
    let b0 = CACurrentMediaTime(); painter.begin(Brush(color: nil, radius: 0.10, mirror: true))
    for k in 0..<60 { painter.move(through: picker.line(from: V2(-0.2 + 0.005 * Float(k), 0.35), to: V2(-0.195 + 0.005 * Float(k), 0.35), reach: 0.05)) }
    painter.end(); _ = painter.pixels()
    print(String(format: "stroke %.2f ms a picture", (CACurrentMediaTime() - b0) * 1e3 / 60))
    let t0 = CACurrentMediaTime(), px = painter.pixels(), t1 = CACurrentMediaTime(), small = try (px as NSData).compressed(using: .lz4), t2 = CACurrentMediaTime()
    print(String(format: "read %.1f ms, pack %.1f ms to %d kB", (t1 - t0) * 1e3, (t2 - t1) * 1e3, small.length / 1024))
    let o = Outfit(texture: painter.texture, eyes: .named(opt("--eyes", "blue")))
    var tiles: [(CatFrame, CatView)] = []
    for (h, p) in [(-45, 21), (0, 21), (80, 21), (-90, 10), (180, 21), (60, 70), (-60, -40), (30, -75)] as [(Float, Float)] {
        var v = CatView(scale: Float(cell) * 0.85, root: V2(Float(cell) * 0.5, Float(cell) * (0.5 + 0.40 * cos(p * .pi / 180))), coat: .black, outfit: o)
        v.pitch = p * .pi / 180; v.closeUp = true
        let f = frame(still, 0, h * .pi / 180); picker.pose(f.skin, pitch: v.pitch)
        if let at = picker.pick(V2(0.05, 0.5 * cos(v.pitch))) { v.brush = (at, 0.05, true) }
        tiles.append((f, v))
    }
    save(tiles, columns: 4, to: plain[1])
}

// App icon: a sitting cat on a light tile.
if plain[0] == "icon" {
    let n = 1024, pad: CGFloat = 100
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!, c = queue.makeCommandBuffer()!
    renderer.encode(c, frame: asset.frame(asset.actions["Sit"]!, at: 0, heading: -0.6), view: CatView(scale: 560, root: V2(452, 790), coat: coat),
                    target: t, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
    c.commit(); c.waitUntilCompleted()
    var px = [UInt8](repeating: 0, count: n * n * 4)
    t.getBytes(&px, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.premultipliedLast.rawValue
    let cat = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs, bitmapInfo: info)!.makeImage()!
    let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs, bitmapInfo: info)!
    let tile = CGRect(x: 0, y: 0, width: n, height: n).insetBy(dx: pad, dy: pad)
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)); ctx.clip()
    ctx.addRect(tile)
    ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.70, blue: 0.24, alpha: 1)); ctx.fillPath()
    ctx.draw(cat, in: CGRect(x: 0, y: 0, width: n, height: n))
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: plain[1]) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
}
