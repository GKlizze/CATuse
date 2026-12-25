import AppKit
import CatCore
import CatRender
import MetalKit
import SwiftUI

/// The cat one paints on. On the cat the pointer is a brush, beside it a hand that turns the cat.
final class PaintCanvas: MTKView, MTKViewDelegate {
    private let model: PaintModel
    /// Where the live cat should wait while the pointer is here, nil when the pointer is gone.
    var onCanvas: ((CGPoint?) -> Void)?
    private enum Hold { case paint, turn }
    private var hold: Hold?, inside = false, at = CGPoint.zero, points: [SkinPoint?] = [], under: SkinPoint?
    private var goal: PaintModel.Look?, tick: CFTimeInterval = 0
    var painting: Bool { hold == .paint }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { false }

    init(model: PaintModel) {
        self.model = model
        super.init(frame: .zero, device: model.queue.device)
        colorPixelFormat = .bgra8Unorm; layer?.isOpaque = false; delegate = self
        isPaused = true; enableSetNeedsDisplay = true
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        model.redraw = { [weak self] in self?.needsDisplay = true }
        setAccessibilityLabel(tr("Кіт, на якому малюють", "The cat you paint on")); setAccessibilityRole(.image); setAccessibilityElement(true)
    }
    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }

    // MARK: picture

    func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) { needsDisplay = true }
    func draw(in _: MTKView) {
        travel(); flush()
        guard let d = currentDrawable, let c = model.queue.makeCommandBuffer(), bounds.width > 0 else { return }
        let s = Float(drawableSize.width / bounds.width), (k, root) = model.placement(bounds.size)
        var v = CatView(scale: k * s, root: root * s, coat: .black, outfit: Outfit(texture: model.painter.texture, eyes: .named(model.coat.eyes)))
        v.pitch = model.look.pitch; v.closeUp = true
        if inside, hold != .turn, tool != .dropper, let under { v.brush = (under, model.radius, model.mirror) }
        model.renderer.encode(c, frame: model.still, view: v, target: d.texture, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        c.present(d); c.commit()
    }

    /// Turns smoothly to a chosen side.
    func show(_ s: PaintModel.Side) {
        goal = PaintModel.Look(heading: s.view.heading, pitch: s.view.pitch, zoom: 1, pan: .zero); tick = CACurrentMediaTime()
        enableSetNeedsDisplay = false; isPaused = false
    }
    private func travel() {
        guard let g = goal else { return }
        let now = CACurrentMediaTime(), k = 1 - exp(-Float(now - tick) * 11); tick = now
        var l = model.look; let turn = wrapAngle(g.heading - l.heading)
        l.heading = wrapAngle(l.heading + turn * k); l.pitch += (g.pitch - l.pitch) * k; l.zoom += (g.zoom - l.zoom) * k; l.pan += (g.pan - l.pan) * k
        if abs(turn) < 0.004, abs(g.pitch - l.pitch) < 0.004, abs(g.zoom - l.zoom) < 0.004, simd_length(l.pan - g.pan) < 0.5 { l = g; rest() }
        model.look = l; hover()
    }
    private func rest() { goal = nil; isPaused = true; enableSetNeedsDisplay = true; needsDisplay = true }

    // MARK: pointer

    private var tool: PaintModel.Tool { NSEvent.modifierFlags.contains(.option) ? .dropper : model.tool }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { enter(e) }
    override func mouseExited(with _: NSEvent) { if hold == nil { leave() } }
    override func mouseMoved(with e: NSEvent) { enter(e) }
    override func cursorUpdate(with _: NSEvent) { pointer() }
    override func flagsChanged(with e: NSEvent) { super.flagsChanged(with: e); if inside { hover() } }

    private func enter(_ e: NSEvent) {
        at = convert(e.locationInWindow, from: nil)
        guard bounds.contains(at), window?.isKeyWindow == true else { leave(); return }
        if !inside {
            inside = true
            if let w = window { onCanvas?(w.convertPoint(toScreen: convert(CGPoint(x: 78, y: bounds.height - 92), to: nil))) }
        }
        hover()
    }
    func leave() {
        guard inside else { return }
        inside = false; under = nil; needsDisplay = true
        onCanvas?(nil); NSCursor.arrow.set()
    }
    /// Looks up the skin under the pointer again.
    private func hover() { under = model.skin(at: at, bounds.size); pointer(); needsDisplay = true }

    private static let dot = symbol("circle.fill", 5, NSPoint(x: 0.5, y: 0.5)), drop = symbol("eyedropper", 17, NSPoint(x: 0.12, y: 0.90))
    private static func symbol(_ n: String, _ size: CGFloat, _ hot: NSPoint) -> NSCursor {
        func image(_ c: NSColor) -> NSImage? {
            NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .bold).applying(.init(paletteColors: [c])))
        }
        guard let black = image(.black), let white = image(.white) else { return .crosshair }
        let s = NSSize(width: black.size.width + 4, height: black.size.height + 4)
        let i = NSImage(size: s, flipped: false) { _ in
            for (x, y) in [(1, 2), (3, 2), (2, 1), (2, 3)] { white.draw(at: NSPoint(x: x, y: y), from: .zero, operation: .sourceOver, fraction: 1) }
            black.draw(at: NSPoint(x: 2, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return NSCursor(image: i, hotSpot: NSPoint(x: s.width * hot.x, y: s.height * hot.y))
    }
    private func pointer() {
        guard inside else { return }
        if hold == .turn { NSCursor.closedHand.set() } else if hold == .paint { PaintCanvas.dot.set() }
        else if under == nil { NSCursor.openHand.set() } else { (tool == .dropper ? PaintCanvas.drop : PaintCanvas.dot).set() }
    }

    // MARK: painting and turning

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self); enter(e)
        guard inside else { return }
        if goal != nil { rest() }
        guard let p = under else { hold = .turn; pointer(); return }
        if tool == .dropper { model.pick(p); return }
        hold = .paint; NSEvent.isMouseCoalescingEnabled = false
        model.painter.begin(model.brush); points = [p]; needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        let was = at; at = convert(e.locationInWindow, from: nil)
        switch hold {
        case .paint:
            let s = bounds.size
            model.ready()
            points += model.picker.line(from: model.spot(was, s), to: model.spot(at, s), reach: model.brush.reach)
            under = points.last ?? nil; needsDisplay = true
        case .turn: turn(e.deltaX, e.deltaY)
        case nil: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        let was = hold; hold = nil; NSEvent.isMouseCoalescingEnabled = true
        if was == .paint { flush(); model.painter.end(); model.changed() }
        enter(e)
    }
    /// Gives the brush all points that came in since the last picture.
    private func flush() { if !points.isEmpty { model.painter.move(through: points); points = [] } }

    override func rightMouseDown(with e: NSEvent) { enter(e); guard inside, hold == nil else { return }; if goal != nil { rest() }; hold = .turn; pointer() }
    override func rightMouseDragged(with e: NSEvent) { if hold == .turn { turn(e.deltaX, e.deltaY) } }
    override func rightMouseUp(with e: NSEvent) { if hold == .turn { hold = nil }; enter(e) }

    private func turn(_ dx: CGFloat, _ dy: CGFloat) { model.turn(Float(dx) * 0.010, Float(dy) * 0.008) }

    override func scrollWheel(with e: NSEvent) {
        guard hold == nil else { return }
        if goal != nil { rest() }
        at = convert(e.locationInWindow, from: nil)
        if !e.hasPreciseScrollingDeltas || e.modifierFlags.contains(.command) {
            model.zoom(exp(Float(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.006 : 0.06)), at: at, bounds.size)
        } else if e.modifierFlags.contains(.shift) {
            model.pan(V2(Float(e.scrollingDeltaX), Float(e.scrollingDeltaY)), bounds.size)
        } else { turn(e.scrollingDeltaX * 0.7, e.scrollingDeltaY * 0.7) }
        hover()
    }
    override func magnify(with e: NSEvent) {
        if goal != nil { rest() }
        at = convert(e.locationInWindow, from: nil); model.zoom(1 + Float(e.magnification), at: at, bounds.size); hover()
    }

    /// By place on the keyboard, so that they work in any language.
    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.isDisjoint(with: [.command, .control]) else { super.keyDown(with: e); return }
        switch e.keyCode {
        case 33: model.grow(1 / 1.15)                       // [
        case 30: model.grow(1.15)                           // ]
        case 11: model.tool = .brush                        // B
        case 14: model.tool = .eraser                       // E
        case 34: model.tool = .dropper                      // I
        case 46: model.mirror.toggle()                      // M
        case 123: model.turn(-0.12, 0)
        case 124: model.turn(0.12, 0)
        case 125: model.turn(0, 0.10)
        case 126: model.turn(0, -0.10)
        default: super.keyDown(with: e); return
        }
        hover()
    }
}

struct Canvas3D: NSViewRepresentable {
    let canvas: PaintCanvas
    func makeNSView(context _: Context) -> PaintCanvas { canvas }
    func updateNSView(_: PaintCanvas, context _: Context) {}
}
