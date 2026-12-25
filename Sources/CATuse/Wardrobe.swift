import CatCore
import CatRender
import Metal

/// Knows what the cat wears: one of its two own coats, or a painted one.
final class Wardrobe {
    let store: CoatStore
    /// nil while the cat wears one of its own coats, `Settings.coat`.
    private(set) var outfit: Outfit?
    private let settings: Settings
    let queue: MTLCommandQueue

    init(store: CoatStore, settings: Settings, queue: MTLCommandQueue) {
        self.store = store; self.settings = settings; self.queue = queue
        if let id = settings.painted { wear(id) }
    }

    /// The coat it has when nothing painted is worn.
    var own: Coat { settings.coat }
    /// The id of the painted coat that is being worn.
    var worn: String? { outfit == nil ? nil : settings.painted }

    @discardableResult func wear(_ id: String) -> Bool {
        guard let c = store.coat(id), let px = store.pixels(id), let t = Painter.texture(px, queue) else { return false }
        wear(c, t)
        return true
    }
    /// `texture` may still be changing under the brush.
    func wear(_ c: PaintedCoat, _ texture: MTLTexture) { outfit = Outfit(texture: texture, eyes: .named(c.eyes)); settings.painted = c.id }
    func wear(_ c: Coat) { outfit = nil; settings.painted = nil; settings.coat = c }
}
