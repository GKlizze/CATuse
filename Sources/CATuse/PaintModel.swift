import AppKit
import CatCore
import CatRender
import Metal
import simd

/// Everything behind the painting window.
@Observable final class PaintModel {
    enum Tool { case brush, eraser, dropper }
    enum Side: CaseIterable {
        case front, left, right, back, top, bottom
        var view: (heading: Float, pitch: Float) {
            switch self {
            case .front: (0, 0.20); case .left: (-.pi / 2, 0.20); case .right: (.pi / 2, 0.20); case .back: (.pi, 0.20)
            case .top: (-.pi / 2, 1.30); case .bottom: (-.pi / 2, -1.25)
            }
        }
        var title: String {
            switch self {
            case .front: tr("Спереду", "Front"); case .left: tr("Лівий бік", "Left"); case .right: tr("Правий бік", "Right"); case .back: tr("Ззаду", "Back"); case .top: tr("Згори", "Top"); case .bottom: tr("Знизу", "Bottom")
            }
        }
    }
    /// How the cat stands on the canvas. `pan` in points, y down.
    struct Look: Equatable { var heading: Float = -.pi / 4, pitch: Float = 0.30, zoom: Float = 1, pan = V2.zero }

    // what the panel shows
    private(set) var coats: [PaintedCoat]
    private(set) var coat: PaintedCoat
    private(set) var thumbs: [String: NSImage] = [:]
    private(set) var canUndo = false
    private(set) var canRedo = false
    var color: FurColor = .named("white") { didSet { if tool != .brush { tool = .brush } } }
    var tool = Tool.brush
    var radius: Float = 0.035
    var soft = false
    var mirror = true
    var look = Look() { didSet { if look != oldValue { redraw?() } } }
    static let radii: ClosedRange<Float> = 0.006...0.16

    // the canvas
    @ObservationIgnored let asset: CatAsset
    @ObservationIgnored let renderer: CatRenderer
    @ObservationIgnored let queue: MTLCommandQueue
    @ObservationIgnored let painter: Painter
    @ObservationIgnored let picker: Picker
    @ObservationIgnored var redraw: (() -> Void)?
    @ObservationIgnored var problem: ((Error) -> Void)?
    @ObservationIgnored private var posed: Look?

    // keeping
    @ObservationIgnored private var history = PaintHistory()
    @ObservationIgnored private var saved: Bool
    @ObservationIgnored private let wardrobe: Wardrobe
    @ObservationIgnored private let files = DispatchQueue(label: "coats", qos: .userInitiated)
    @ObservationIgnored private let portraits: Portraits
    @ObservationIgnored private var waiting: [String: Data] = [:]           // newest picture not yet on disk
    @ObservationIgnored private let lock = NSLock()

    init(asset: CatAsset, renderer: CatRenderer, queue: MTLCommandQueue, wardrobe: Wardrobe, start: StartCoat) throws {
        self.asset = asset; self.renderer = CatRenderer(like: renderer); self.queue = queue; self.wardrobe = wardrobe
        portraits = Portraits(asset: asset, renderer: renderer, queue: queue)
        painter = try Painter(renderer: renderer, queue: queue); picker = Picker(mesh: asset.mesh)
        coats = wardrobe.store.coats
        coat = PaintedCoat(name: "", eyes: start.eyes, pattern: start, layout: wardrobe.store.layout); saved = false
        for p in StartCoat.allCases { painter.begin(with: p); thumbs[PaintModel.key(p)] = portraits.picture(painter.texture, p.eyes) }
        if let id = wardrobe.worn, let c = wardrobe.store.coat(id) { take(c) } else { startNew(start) }
        for c in coats where thumbs[c.id] == nil {
            files.async { [weak self] in
                guard let self, let px = wardrobe.store.pixels(c.id), let t = Painter.texture(px, queue) else { return }
                let i = Portraits(asset: asset, renderer: renderer, queue: queue).picture(t, c.eyes)
                DispatchQueue.main.async { if self.thumbs[c.id] == nil { self.thumbs[c.id] = i } }
            }
        }
    }

    static func key(_ p: StartCoat) -> String { "pattern\(p.rawValue)" }

    // MARK: coats

    /// An untouched coat is not kept and not worn; the first change makes it real.
    func startNew(_ p: StartCoat = .white) {
        coat = PaintedCoat(name: freeName(), eyes: p.eyes, pattern: p, layout: wardrobe.store.layout); saved = false
        painter.begin(with: p); thumbs[coat.id] = thumbs[PaintModel.key(p)]
        if p == .black, color.id == "black" { color = .named("white") }
        if p == .white, color.id == "white" { color = .named("orange") }
        forget()
    }
    var isNew: Bool { !coats.contains { $0.id == coat.id } }

    private func freeName() -> String {
        let taken = Set(coats.map(\.name)); var n = 1
        func name(_ n: Int) -> String { tr("Мій кіт \(n)", "My cat \(n)") }
        while taken.contains(name(n)) { n += 1 }
        return name(n)
    }

    func open(_ id: String) {
        guard id != coat.id, let c = coats.first(where: { $0.id == id }) else { return }
        take(c)
    }
    private func take(_ c: PaintedCoat) {
        // the newest picture may still be on its way to the disk
        guard let px = lock.withLock({ waiting[c.id] }) ?? wardrobe.store.pixels(c.id) else { problem?(CocoaError(.fileReadCorruptFile)); if history.isEmpty { startNew() }; return }
        coat = c; saved = true
        painter.setBase(c.pattern); painter.load(px)
        thumbs[c.id] = portraits.picture(painter.texture, c.eyes)
        wardrobe.wear(c, painter.texture)
        forget()
    }

    func rename(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != coat.name else { return }
        coat.name = String(t.prefix(40))
        if saved { keep(nil) }
    }

    func remove() {
        guard saved else { startNew(); return }
        let gone = coat.id, i = coats.firstIndex { $0.id == gone } ?? 0
        files.sync {}
        do { try wardrobe.store.remove(gone) } catch { problem?(error); return }
        coats.removeAll { $0.id == gone }; thumbs[gone] = nil
        if coats.isEmpty { wardrobe.wear(coat.pattern == .orangeTabby ? .orange : .black); startNew() } else { take(coats[min(i, coats.count - 1)]) }
    }

    // MARK: changes

    func use(_ p: StartCoat) { painter.begin(with: p); coat.pattern = p; coat.eyes = p.eyes; changed() }
    func fill() { painter.fill(color.rgb); changed() }
    func eyes(_ e: EyeColor) { guard e.id != coat.eyes else { return }; coat.eyes = e.id; changed() }
    var brush: Brush { Brush(color: tool == .eraser ? nil : color.rgb, radius: radius, soft: soft, mirror: mirror) }
    func pick(_ p: SkinPoint) {
        let c = painter.color(at: p.uv)
        color = FurColor.all.min { simd_distance($0.rgb, c) < simd_distance($1.rgb, c) }!
    }
    func grow(_ k: Float) { radius = clamp(radius * k, PaintModel.radii.lowerBound, PaintModel.radii.upperBound) }

    /// Called after every finished change: remembers it for undo, puts the coat on the cat and writes it down.
    func changed() {
        let px = painter.pixels()
        history.push(.init(pixels: px, eyes: coat.eyes, pattern: coat.pattern))
        settle(px)
    }
    func undo() { restore(history.undo()) }
    func redo() { restore(history.redo()) }

    private func restore(_ s: PaintHistory.Step?) {
        guard let s else { return }
        painter.setBase(s.pattern); painter.load(s.pixels); coat.eyes = s.eyes; coat.pattern = s.pattern
        settle(s.pixels)
    }
    private func forget() {
        history.reset(.init(pixels: painter.pixels(), eyes: coat.eyes, pattern: coat.pattern))
        canUndo = false; canRedo = false; redraw?()
    }

    private func settle(_ px: Data) {
        canUndo = history.canUndo; canRedo = history.canRedo
        thumbs[coat.id] = portraits.picture(painter.texture, coat.eyes)
        keep(px); wardrobe.wear(coat, painter.texture); redraw?()
    }

    private func keep(_ px: Data?) {
        saved = true
        let c = coat, store = wardrobe.store
        store.note(c); coats = store.coats
        if let px { lock.withLock { waiting[c.id] = px } }
        files.async { [weak self] in
            guard let self else { return }
            let newest = lock.withLock { self.waiting[c.id] }
            // when an earlier turn already wrote this picture, only the card is left to write
            do { try store.save(c, pixels: newest) } catch { DispatchQueue.main.async { self.problem?(error) } }
            lock.withLock { if self.waiting[c.id] == newest { self.waiting[c.id] = nil } }
        }
    }
    /// Waits until everything is on the disk.
    func flush() { files.sync {} }

    // MARK: view

    var still: CatFrame { asset.frame(asset.actions["Idle"]!, at: 0, heading: look.heading) }

    /// Points per cat unit, and where the cat's root lies on a canvas of this size (points, y down).
    func placement(_ size: CGSize) -> (scale: Float, root: V2) {
        let w = Float(size.width), h = Float(size.height), k = min(w, h - 120) / 1.42 * look.zoom
        return (k, V2(w / 2, h / 2) + look.pan + V2(0, 0.47 * cos(look.pitch) * k))
    }
    func spot(_ p: CGPoint, _ size: CGSize) -> V2 {
        let (k, root) = placement(size), d = (V2(Float(p.x), Float(p.y)) - root) / k
        return V2(d.x, -d.y)
    }
    func skin(at p: CGPoint, _ size: CGSize) -> SkinPoint? { ready(); return picker.pick(spot(p, size)) }
    func ready() {
        guard posed?.heading != look.heading || posed?.pitch != look.pitch else { return }
        posed = look; picker.pose(still.skin, pitch: look.pitch)
    }
    func turn(_ dx: Float, _ dy: Float) { look.heading = wrapAngle(look.heading + dx); look.pitch = clamp(look.pitch + dy, -1.45, 1.45) }
    /// Zooms so that the place under `p` stays there.
    func zoom(_ k: Float, at p: CGPoint, _ size: CGSize) {
        var l = look; l.zoom = clamp(l.zoom * k, 1, 5)
        let c = V2(Float(size.width), Float(size.height)) / 2, d = V2(Float(p.x), Float(p.y)) - c
        l.pan = d - (d - l.pan) * (l.zoom / look.zoom)
        look = PaintModel.tidy(l, size)
    }
    func pan(_ d: V2, _ size: CGSize) { var l = look; l.pan += d; look = PaintModel.tidy(l, size) }
    private static func tidy(_ l: Look, _ size: CGSize) -> Look {
        var l = l; let room = V2(Float(size.width), Float(size.height)) * 0.5 * (l.zoom - 1)
        l.pan = max(min(l.pan, room), -room)
        return l
    }
}
