import CatCore
import simd

/// One picture of the scene: the cat or a thing, with its place and its turn in the drawing order.
public struct Sprite {
    public enum Name: Hashable { case cat, thing(ThingKind) }
    public let name: Name
    public var frame: CatFrame
    public var pieces: [Piece]
    /// Place on the screen of the point everything is measured from, points, y down.
    public var root: V2
    public var middle: V2, half: Float
    /// Nearer to the viewer comes later.
    public var order: Float
    /// Everything the picture depends on; while it stays the same, moving the picture is enough. nil: draw it every time.
    public var state: [Float]?
    /// Extra room around the body for marks: a square a little higher than `middle`.
    public var box: (middle: V2, half: Float) { name == .cat ? (middle + V2(0, 0.10), half + 0.15) : (middle, half) }

    public init(name: Name, frame: CatFrame, pieces: [Piece], root: V2, middle: V2, half: Float, order: Float, state: [Float]? = nil) {
        self.name = name; self.frame = frame; self.pieces = pieces; self.root = root; self.middle = middle; self.half = half; self.order = order; self.state = state
    }
}

/// Lays the room out as pictures that lie on top of each other.
public enum Stage {
    static let cat = (middle: V2(0, 0.35), half: Float(1.05)), jump = (middle: V2(0, 0.45), half: Float(1.75))

    /// The cat alone, while it is the pointer.
    public static func alone(_ f: CatFrame, _ sim: CatSim) -> Sprite { Sprite(name: .cat, frame: f, pieces: [], root: sim.screenRoot, middle: cat.middle, half: cat.half, order: 0) }

    /// `together`: the thing the cat is in or on; both make one picture, so that each can hide parts of the other.
    public static func sprites(cat f: CatFrame, sim: CatSim, room: Room, together: ThingKind?) -> [Sprite] {
        let u = room.unit
        var out: [Sprite] = []
        var me = alone(f, sim); me.order = sim.groundRoot.y
        me.middle.y += sim.height * Camera.cosP / 2; me.half += sim.height / 2
        for t in room.things.values {
            let p = ThingPicture(t)
            if t.kind == together, simd_distance(t.at, sim.groundRoot) < 1.3 * u {
                let by = (t.at - sim.groundRoot) / u
                me.pieces = p.moved(by)
                if simd_length(by) > 0.45 || sim.height > 0.2 { me.middle = jump.middle; me.half = jump.half }
                me.order = max(me.order, t.at.y)
                continue
            }
            var blank = CatFrame(); blank.marks = p.marks
            let at = V2(t.at.x, t.at.y * Camera.sinP)
            // a thing in the hand is above all others
            out.append(Sprite(name: .thing(t.kind), frame: blank, pieces: p.pieces, root: at, middle: p.middle, half: p.half,
                              order: t.at.y + (t.held ? 1e5 : 0) - (t.kind == .box ? 0.1 * u : 0),
                              state: [t.y, t.heading, t.wobble.x, t.lean.x, t.leanTo, t.spilled, t.wound, (t.fill * 100).rounded(), t.turn.real] + [t.turn.imag.x, t.turn.imag.y, t.turn.imag.z]))
        }
        if sim.held { me.order += 1e5 }
        out.append(me)
        return out.sorted { $0.order < $1.order }
    }
}
