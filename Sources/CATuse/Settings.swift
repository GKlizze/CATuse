import CatCore
import Foundation

/// What the user picked.
final class Settings {
    /// How loud the cat may be: off, quiet, medium, loud.
    static var volumes: [(title: String, level: Float)] { [(tr("Вимкнено", "Off"), 0), (tr("Тихі", "Quiet"), 0.3), (tr("Середні", "Medium"), 0.6), (tr("Гучні", "Loud"), 1)] }
    static var sizes: [(title: String, points: Float)] { [(tr("Малий", "Small"), 54), (tr("Середній", "Medium"), 72), (tr("Великий", "Large"), 96)] }

    private let store: UserDefaults
    init(store: UserDefaults = .standard) { self.store = store; store.register(defaults: ["enabled": true, "size": 72, "loading": true, "alive": true, "sound": 2, "hushed": true]) }

    /// nil: the language of the system.
    var language: Tongue.Language? { get { store.string(forKey: "language").flatMap(Tongue.Language.init) } set { store.set(newValue?.rawValue, forKey: "language") } }
    /// The tab the window showed last. nil: it has never been open.
    var tab: String? { get { store.string(forKey: "tab") } set { store.set(newValue, forKey: "tab") } }
    var enabled: Bool { get { store.bool(forKey: "enabled") } set { store.set(newValue, forKey: "enabled") } }
    /// The cat lives its own life instead of being the pointer.
    var alive: Bool { get { store.bool(forKey: "alive") } set { store.set(newValue, forKey: "alive") } }
    /// The things of the cat and their places. nil: never set out yet.
    var things: [Room.Saved]? {
        get { store.data(forKey: "things").flatMap { try? JSONDecoder().decode([Room.Saved].self, from: $0) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "things") }
    }
    var coat: Coat { get { Coat(rawValue: store.integer(forKey: "coat")) ?? .black } set { store.set(newValue.rawValue, forKey: "coat") } }
    /// The painted coat worn instead of `coat`.
    var painted: String? { get { store.string(forKey: "painted") } set { store.set(newValue, forKey: "painted") } }
    /// Another folder for painted coats, only as a launch argument: -coats <folder>
    var coats: URL? { store.volatileDomain(forName: UserDefaults.argumentDomain)["coats"].flatMap { $0 as? String }.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    var size: Float { get { clamp(store.float(forKey: "size"), 32, 160) } set { store.set(newValue, forKey: "size") } }
    var sound: Int { get { min(max(store.integer(forKey: "sound"), 0), Settings.volumes.count - 1) } set { store.set(newValue, forKey: "sound") } }
    /// 0...1. Another one only as a launch argument, for trying things out: -level <number>
    var level: Float { store.volatileDomain(forName: UserDefaults.argumentDomain)["level"].flatMap { Float("\($0)") } ?? Settings.volumes[sound].level }
    /// No sound while a program listens to the microphone.
    var hushed: Bool { get { store.bool(forKey: "hushed") } set { store.set(newValue, forKey: "hushed") } }
    var alwaysShowDot: Bool { get { store.bool(forKey: "dot") } set { store.set(newValue, forKey: "dot") } }
    var showLoading: Bool { get { store.bool(forKey: "loading") } set { store.set(newValue, forKey: "loading") } }
}
