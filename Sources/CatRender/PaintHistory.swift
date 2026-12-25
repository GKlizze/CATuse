import Foundation

/// Finished states of a painting, packed: flat colours shrink about fifty times.
public struct PaintHistory {
    public struct Step: Equatable {
        public var pixels: Data, eyes: String, pattern: StartCoat
        public init(pixels: Data, eyes: String, pattern: StartCoat) { self.pixels = pixels; self.eyes = eyes; self.pattern = pattern }
    }
    private struct Packed { var pixels: Data, eyes: String, pattern: StartCoat }
    private var steps: [Packed] = [], at = -1
    private let most: Int, room: Int

    public init(most: Int = 80, room: Int = 200_000_000) { self.most = most; self.room = room }
    public var isEmpty: Bool { steps.isEmpty }
    public var canUndo: Bool { at > 0 }
    public var canRedo: Bool { at + 1 < steps.count }

    /// Forgets everything and starts from here.
    public mutating func reset(_ s: Step) { steps = []; at = -1; push(s) }

    /// A new change drops what had been undone.
    public mutating func push(_ s: Step) {
        steps.removeSubrange((at + 1)...)
        steps.append(Packed(pixels: (try? (s.pixels as NSData).compressed(using: .lz4) as Data) ?? Data(), eyes: s.eyes, pattern: s.pattern))
        while steps.count > 2, steps.count > most || steps.reduce(0, { $0 + $1.pixels.count }) > room { steps.removeFirst() }
        at = steps.count - 1
    }
    public mutating func undo() -> Step? { canUndo ? go(at - 1) : nil }
    public mutating func redo() -> Step? { canRedo ? go(at + 1) : nil }

    private mutating func go(_ i: Int) -> Step? {
        guard let px = try? (steps[i].pixels as NSData).decompressed(using: .lz4) as Data else { return nil }
        at = i
        return Step(pixels: px, eyes: steps[i].eyes, pattern: steps[i].pattern)
    }
}
