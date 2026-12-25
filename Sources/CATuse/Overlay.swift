import AppKit
import CatCore
import CatRender
import CatSound
import Metal
import QuartzCore
import simd

/// One picture of the scene on one screen.
private final class SpriteLayer: CAMetalLayer {
    /// What the picture shows now; nil after it was hidden or never drawn.
    var shown: [Float]?
    override init() { super.init() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    init(_ device: MTLDevice, _ scale: CGFloat) {
        super.init()
        self.device = device; pixelFormat = .bgra8Unorm; isOpaque = false; framebufferOnly = true
        presentsWithTransaction = true; contentsScale = scale; anchorPoint = .zero
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }
}

/// Takes the mouse while it is over the cat or one of its things.
private final class HandView: NSView {
    var down: (() -> Void)?, up: (() -> Void)?, menu_: ((NSEvent, NSView) -> Void)?
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with _: NSEvent) { down?() }
    override func mouseUp(with _: NSEvent) { up?() }
    override func rightMouseDown(with e: NSEvent) { menu_?(e, self) }
}

/// A window covering one screen that lets every click through, except over the cat and its things. Each of them lives in a
/// small layer that moves in the same transaction as its picture, so position and pose never drift apart.
final class OverlayWindow: NSPanel {
    let dot = CALayer(), thread = CAShapeLayer(), threadEdge = CAShapeLayer()
    fileprivate var layers: [Sprite.Name: SpriteLayer] = [:]
    fileprivate let hand: HandView

    init(screen: NSScreen, alive: Bool) {
        hand = HandView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        ignoresMouseEvents = true; hidesOnDeactivate = false; canHide = false; isReleasedWhenClosed = false
        animationBehavior = .none
        // the pointer is above everything; a cat on its own stays below open menus
        level = NSWindow.Level(rawValue: Int(alive ? CGWindowLevelForKey(.popUpMenuWindow) : CGWindowLevelForKey(.cursorWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hand.layer = CALayer(); hand.wantsLayer = true
        contentView = hand
        let s = screen.backingScaleFactor
        dot.backgroundColor = CGColor(gray: 0.5, alpha: 1); dot.borderColor = CGColor(gray: 1, alpha: 0.9); dot.borderWidth = 1
        dot.opacity = 0; dot.contentsScale = s; dot.zPosition = -10
        for (l, c, z) in [(threadEdge, CGColor(srgbRed: 0.961, green: 0.961, blue: 0.961, alpha: 1), -9), (thread, CGColor(srgbRed: 0.84, green: 0.31, blue: 0.35, alpha: 1), -8)] as [(CAShapeLayer, CGColor, CGFloat)] {
            l.fillColor = nil; l.strokeColor = c; l.lineCap = .round; l.lineJoin = .round; l.contentsScale = s; l.zPosition = z
            hand.layer?.addSublayer(l)
        }
        hand.layer?.addSublayer(dot)
        setFrame(screen.frame, display: false)
        setAccessibilityElement(false)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Runs the simulation and draws it on whichever screens it touches.
final class CatOverlay: NSObject {
    let sim: CatSim, room = Room(), mind: Mind
    /// nil when the sound files are missing.
    let speaker: Speaker?
    private let settings: Settings, wardrobe: Wardrobe
    private let renderer, thingRenderer: CatRenderer
    private let queue: MTLCommandQueue
    private let mouse = MouseMonitor(), volume = VolumeMonitor(), load = LoadMonitor()
    private var windows: [OverlayWindow] = []
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0, lastMenuCheck: CFTimeInterval = 0, pressedAt: CFTimeInterval = 0
    private var overMenu = false, checkedAt = CGPoint.zero, pressed: Int?
    private var holding = false, holdingCat = false, reaching = false, downAt = V2.zero, alive = false
    private(set) var running = false
    /// Where the cat waits while the pointer is busy painting; screen points, y up. Clicks and scrolling mean nothing to it then.
    var waitAt: CGPoint?
    /// The same for a cat that lives its own life: it stays there for as long as the painting window is open.
    var guestAt: CGPoint?
    /// Shows the menu of the program next to the cat.
    var onMenu: ((NSEvent, NSView) -> Void)?

    init(asset: CatAsset, renderer: CatRenderer, queue: MTLCommandQueue, settings: Settings, wardrobe: Wardrobe, speaker: Speaker? = nil) {
        self.speaker = speaker
        sim = CatSim(asset: asset); mind = Mind(sim: sim, room: room)
        self.renderer = renderer; self.queue = queue; self.settings = settings; self.wardrobe = wardrobe
        thingRenderer = CatRenderer(like: renderer); thingRenderer.hoards = true
        super.init()
        if let speaker { sim.onNoise = { speaker.play($0) } }
        mouse.onPress = { [weak self] in self?.press($0) }
        mouse.onRelease = { [weak self] in self?.release() }
        mouse.onScroll = { [weak self] d in self?.whenServing { $0.scroll(d) } }
        volume.onChange = { [weak self] v in
            guard let self, running else { return }
            if alive { if mind.isIdle { sim.volumeChanged(to: v) } } else { whenServing { $0.volumeChanged(to: v) } }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: the cat as the pointer

    private func whenServing(_ f: (CatSim) -> Void) { if running, !alive, waitAt == nil { f(sim) } }
    private func press(_ b: Int) {
        guard running, !alive, waitAt == nil, pressed != b else { return }
        pressed = b; pressedAt = CACurrentMediaTime(); speaker?.wake()
        sim.press(b == 0 ? .left : b == 1 ? .right : .middle)
    }
    private func release() { guard pressed != nil else { return }; pressed = nil; sim.release() }

    // MARK: windows

    func start() {
        let changed = running && alive != settings.alive
        guard !running || changed else { return }
        if changed { stop() }
        running = true; last = 0; alive = settings.alive
        setFloors()
        if alive {
            sim.size = settings.size
            if room.things.isEmpty { if let s = settings.things { room.restore(s) } else { setOut() } }
            let f = room.floors.first
            sim.setFree(at: changed ? room.forCat(sim.groundRoot) : f.map { room.forCat(V2(($0.min.x + $0.max.x) / 2, $0.max.y)) })
        } else { sim.serve() }
        rebuild()
    }
    func stop() {
        if running, alive { keep() }
        running = false; pressed = nil; holding = false; holdingCat = false; reaching = false
        link?.invalidate(); link = nil
        windows.forEach { $0.orderOut(nil) }; windows = []
        speaker?.hush()
    }

    /// Every screen without its menu bar and Dock is a floor.
    private func setFloors() {
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        room.unit = settings.size
        let all = NSScreen.screens.map(\.frame), l = all.map(\.minX).min() ?? 0
        speaker?.set(left: Float(l), width: Float((all.map(\.maxX).max() ?? 1) - l))
        room.floors = NSScreen.screens.map { let v = $0.visibleFrame; return Floor(screen: V2(Float(v.minX), Float(top - v.maxY)), V2(Float(v.maxX), Float(top - v.minY))) }
    }

    @objc private func rebuild() {
        guard running else { return }
        setFloors()
        link?.invalidate(); windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { OverlayWindow(screen: $0, alive: alive) }
        for w in windows {
            w.hand.down = { [weak self] in self?.reach() }; w.hand.up = { [weak self] in self?.letGo() }
            w.hand.menu_ = { [weak self] in self?.onMenu?($0, $1) }
            w.orderFrontRegardless()
        }
        link = (NSScreen.main ?? NSScreen.screens.first)?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    // MARK: the things

    /// Puts every thing in its first place.
    func setOut() { for k in ThingKind.allCases { room.put(k, at: room.home(k)) }; keep() }
    func has(_ k: ThingKind) -> Bool { room[k] != nil }
    func toggle(_ k: ThingKind) { if has(k) { room.remove(k) } else { room.put(k, at: room.home(k)) }; keep() }
    /// Remembers where everything stands.
    func keep() { if !room.things.isEmpty || settings.things != nil { settings.things = room.saved } }
    var doing: String { mind.boxed && mind.deed == .nap ? tr("спить у коробці", "asleep in the box") : mind.deed.title }

    // MARK: the hand

    private var pointer: V2 { let m = NSEvent.mouseLocation; return V2(Float(m.x), Float((NSScreen.screens.first?.frame.maxY ?? 0) - m.y)) }
    private enum Found { case cat, thing(ThingKind) }
    private func under(_ p: V2) -> Found? {
        if holding { return nil }
        let k = room.hit(p)
        // the cat goes first, unless the thing stands in front of it
        if sim.covers(p), k.flatMap({ room[$0] }).map({ $0.at.y <= sim.groundRoot.y || $0.kind == mind.together }) ?? true { return .cat }
        return k.map { .thing($0) }
    }
    private func reach() {
        let p = pointer
        guard alive, let f = under(p) else { return }
        holding = true; downAt = p; NSCursor.closedHand.set()
        switch f { case .cat: holdingCat = true; case .thing(let k): holdingCat = false; room.grab(k, at: p) }
    }
    private func letGo() {
        guard holding else { return }
        holding = false
        if !holdingCat { room.letGo() } else if sim.held { mind.letGo() } else { mind.poke() }
        holdingCat = false; keep()
    }

    /// Lets the mouse through everywhere but over the cat and its things.
    private func attend(_ p: V2) {
        if holding {
            if holdingCat { if !sim.held, simd_distance(p, downAt) > 5 { mind.grab() } } else { room.drag(to: p) }
            if NSEvent.pressedMouseButtons & 1 == 0 { letGo() }              // the release got lost
        }
        // a button that went down elsewhere belongs to that other window
        let want = holding || (guestAt == nil && (reaching || NSEvent.pressedMouseButtons == 0) && under(p) != nil)
        guard want != reaching else { return }
        reaching = want
        for w in windows { w.ignoresMouseEvents = !want }
        (want ? NSCursor.openHand : .arrow).set()
    }

    // MARK: the sound

    /// After every change of the settings, the coat or the size.
    func tune() {
        guard let speaker else { return }
        speaker.needsQuiet = settings.hushed ? { Microphone.isOpen } : nil
        speaker.set(volume: settings.level)
        speaker.set(pitch: Voice.pitch(coat: settings.coat, painted: wardrobe.worn, size: settings.size))
    }
    /// So that one hears what was chosen.
    func sample() { speaker?.play(Cue(.mew, at: running ? sim.screenRoot : .zero)) }

    // MARK: every picture

    @objc private func tick(_ l: CADisplayLink) {
        guard let primary = NSScreen.screens.first else { return }
        let now = CACurrentMediaTime(), dt = last == 0 ? 1.0 / 60 : now - last, top = primary.frame.maxY
        last = now
        sim.size = settings.size
        if alive {
            let p = pointer
            attend(p)
            mind.waitAt = guestAt.map { V2(Float($0.x), Float(top - $0.y)) }
            let f = mind.update(dt: Float(dt), pointer: p, loading: settings.showLoading && load.busy, time: now)
            speaker?.hum(mind.hums, dt: Float(dt))
            pace(l)
            draw(Stage.sprites(cat: f, sim: sim, room: room, together: mind.together), dot: 0, pointer: .zero, top: top)
            return
        }
        let m = waitAt ?? NSEvent.mouseLocation, p = CGPoint(x: m.x, y: top - m.y)
        // events can be swallowed by another app's tracking loop, the button state cannot
        if pressed != nil, NSEvent.pressedMouseButtons == 0, now - pressedAt > 0.05 { release() }
        // listing windows is the costliest thing here: often while the pointer moves, rarely while it rests
        if waitAt != nil { overMenu = false } else if now - lastMenuCheck > (p == checkedAt ? 0.6 : 0.12) { lastMenuCheck = now; checkedAt = p; overMenu = Menus.contain(p) }
        sim.alwaysShowDot = settings.alwaysShowDot
        let f = sim.update(dt: Float(dt), input: .init(pointer: V2(Float(p.x), Float(p.y)), overMenu: overMenu, loading: settings.showLoading && load.busy), time: now)
        speaker?.hum(sim.hums, dt: Float(dt))
        pace(l)
        draw([Stage.alone(f, sim)], dot: f.dot, pointer: m, top: top)
    }

    /// Full speed while something happens, slower while the cat rests.
    private func pace(_ l: CADisplayLink) {
        var want: Float = 120
        if case .rest = sim.mode { want = 30 } else if sim.mode == .motion, sim.speed < 0.02 { want = 60 }
        if alive, want < 60, holding || room.things.values.contains(where: \.isMoving) || !mind.isResting { want = 60 }
        if l.preferredFrameRateRange.preferred != want {
            l.preferredFrameRateRange = CAFrameRateRange(minimum: min(want, 30), maximum: want, preferred: want)
        }
    }

    private func draw(_ sprites: [Sprite], dot: Float, pointer m: NSPoint, top: CGFloat) {
        let u = CGFloat(sim.unit), away = alive && guestAt != nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for w in windows {
            let s = w.backingScaleFactor, d = 0.075 * u
            w.dot.bounds = CGRect(x: 0, y: 0, width: d, height: d); w.dot.cornerRadius = d / 2
            w.dot.position = CGPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
            w.dot.opacity = dot
            // snap to pixels so that the picture is never resampled
            func snap(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }
            var seen: Set<Sprite.Name> = []
            for (k, x) in sprites.enumerated() where x.name == .cat || !away {
                let box = x.box, side = ((CGFloat(box.half) * 2 * u) * s).rounded(.up) / s
                let root = CGPoint(x: CGFloat(x.root.x) - w.frame.minX, y: top - CGFloat(x.root.y) - w.frame.minY)       // in the window, y up
                let origin = CGPoint(x: snap(root.x + CGFloat(box.middle.x - box.half) * u), y: snap(root.y + CGFloat(box.middle.y - box.half) * u))
                guard CGRect(origin: origin, size: CGSize(width: side, height: side)).intersects(CGRect(origin: .zero, size: w.frame.size)) else { continue }
                seen.insert(x.name)
                let l = w.layers[x.name] ?? {
                    let l = SpriteLayer(renderer.device, s); w.layers[x.name] = l; w.hand.layer?.addSublayer(l); return l
                }()
                l.zPosition = CGFloat(k); l.isHidden = false; l.position = origin
                let px = CGSize(width: side * s, height: side * s)
                if l.drawableSize != px { l.drawableSize = px; l.bounds = CGRect(x: 0, y: 0, width: side, height: side); l.shown = nil }
                if let now = x.state, now == l.shown { continue }
                guard let drawable = l.nextDrawable(), let cmd = queue.makeCommandBuffer() else { continue }
                l.shown = x.state
                var v = CatView(scale: sim.unit * Float(s), root: V2(Float((root.x - origin.x) * s), Float((side - (root.y - origin.y)) * s)), coat: settings.coat, outfit: x.name == .cat ? wardrobe.outfit : nil)
                v.region = (x.middle, x.half)
                (x.name == .cat ? renderer : thingRenderer).encode(cmd, frame: x.frame, view: v, things: x.pieces, target: drawable.texture, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
                cmd.commit(); cmd.waitUntilScheduled(); drawable.present()
            }
            for (n, l) in w.layers where !seen.contains(n) { l.isHidden = true; l.shown = nil }
            unroll(w, away || !alive ? [] : room.threadOnScreen, top, u)
        }
    }

    /// The loose end of the yarn.
    private func unroll(_ w: OverlayWindow, _ t: [V2], _ top: CGFloat, _ u: CGFloat) {
        let path = CGMutablePath()
        if t.count > 2, simd_distance(t[0], t[t.count - 1]) > Float(u) * 0.1 {
            let p = t.map { CGPoint(x: CGFloat($0.x) - w.frame.minX, y: top - CGFloat($0.y) - w.frame.minY) }
            path.move(to: p[0])
            for i in 1..<p.count - 1 { path.addQuadCurve(to: CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2), control: p[i]) }
        }
        guard w.thread.path != path else { return }
        w.thread.path = path; w.threadEdge.path = path
        w.thread.lineWidth = 0.022 * u; w.threadEdge.lineWidth = 0.062 * u
    }
}
