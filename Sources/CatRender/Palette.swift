import CatCore
import Metal
import simd

/// Colours that real cats have, in the flat style of the reference.
public struct FurColor: Identifiable, Sendable {
    public let id: String
    public let rgb: SIMD3<Float>
    private let uk, en: String
    public var name: String { tr(uk, en) }
    init(_ id: String, _ uk: String, _ en: String, _ hex: UInt32) { self.id = id; self.uk = uk; self.en = en; rgb = SIMD3(hex: hex) }

    public static let all: [FurColor] = [
        FurColor("black", "Чорний", "Black", 0x050505), FurColor("smoke", "Димчастий", "Smoke", 0x3A393C), FurColor("graphite", "Графітовий", "Graphite", 0x5C6067),
        FurColor("blue", "Блакитний", "Blue", 0x7F8B99), FurColor("silver", "Сріблястий", "Silver", 0xB9BEC4), FurColor("white", "Білий", "White", 0xF6F3EE),
        FurColor("lilac", "Ліловий", "Lilac", 0xB7A5A3), FurColor("pink", "Рожевий, як ніс", "Nose pink", 0xE8A09C), FurColor("cream", "Кремовий", "Cream", 0xF1DFC3),
        FurColor("seal", "Сіл-поінт", "Seal point", 0x3B2820), FurColor("chocolate", "Шоколадний", "Chocolate", 0x5F3B29), FurColor("tabby", "Бурий", "Brown tabby", 0x86705A),
        FurColor("cinnamon", "Корицевий", "Cinnamon", 0x9C5A33), FurColor("red", "Темно-рудий", "Red", 0xBD5812), FurColor("orange", "Рудий", "Ginger", 0xEB8230),
        FurColor("apricot", "Абрикосовий", "Apricot", 0xF2B074), FurColor("sand", "Пісочний", "Sand", 0xDEC698), FurColor("fawn", "Палевий", "Fawn", 0xCDAB88),
    ]
    public static func named(_ id: String) -> FurColor { all.first { $0.id == id } ?? all[0] }
}

public struct EyeColor: Identifiable, Sendable {
    public let id: String
    public let left, right: SIMD3<Float>
    private let uk, en: String
    public var name: String { tr(uk, en) }
    init(_ id: String, _ uk: String, _ en: String, _ left: UInt32, _ right: UInt32? = nil) {
        self.id = id; self.uk = uk; self.en = en; self.left = SIMD3(hex: left); self.right = SIMD3(hex: right ?? left)
    }
    public static let all: [EyeColor] = [
        EyeColor("copper", "Мідні", "Copper", 0xCB6A2A), EyeColor("amber", "Бурштинові", "Amber", 0xE39A2C), EyeColor("gold", "Золоті", "Gold", 0xE0A83D),
        EyeColor("lime", "Оливкові", "Olive", 0xBCC04B), EyeColor("green", "Зелені", "Green", 0x74B65C), EyeColor("teal", "Бірюзові", "Teal", 0x52B5A8),
        EyeColor("blue", "Блакитні", "Blue", 0x6DB1E8), EyeColor("deep", "Сині", "Deep blue", 0x4480D6), EyeColor("odd", "Різні", "Odd", 0x6DB1E8, 0xE39A2C),
    ]
    public static func named(_ id: String) -> EyeColor { all.first { $0.id == id } ?? all[2] }
}

/// Coats to start from. The eraser brings the chosen one back.
public enum StartCoat: Int, CaseIterable, Codable, Sendable {
    case white, black, orangeTabby, greyTabby, siamese, tuxedo, calico, blue
    public var title: String {
        [tr("Білий", "White"), tr("Чорний", "Black"), tr("Рудий смугастий", "Orange tabby"), tr("Сірий смугастий", "Grey tabby"), tr("Сіамський", "Siamese"), tr("Смокінг", "Tuxedo"), tr("Триколірний", "Calico"), tr("Блакитний", "Blue")][rawValue]
    }
    public var eyes: String { ["odd", "gold", "lime", "green", "blue", "lime", "green", "amber"][rawValue] }
}

extension SIMD3 where Scalar == Float {
    init(hex: UInt32) { self.init(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255) }
}

/// A painted coat, ready to be worn.
public struct Outfit {
    public var texture: MTLTexture
    public var eyes: EyeColor
    public init(texture: MTLTexture, eyes: EyeColor) { self.texture = texture; self.eyes = eyes }
}
