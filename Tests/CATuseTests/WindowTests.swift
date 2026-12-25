import AppKit
@testable import CatCore
@testable import CatRender
@testable import CATuse
import Metal
import simd
import Testing

private let asset = try! CatAsset.bundled()
private let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()

/// Settings and coats of its own, so that nothing of the user's is touched.
@Suite(.enabled(if: queue != nil), .serialized) @MainActor final class Window {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("coats-\(UUID().uuidString)")
    /// A path instead of a name keeps the file out of the Preferences folder.
    let suite = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)").path
    let settings: Settings, renderer: CatRenderer
    var wardrobe: Wardrobe

    init() throws {
        Tongue.shared.language = .uk
        settings = Settings(store: UserDefaults(suiteName: suite)!)
        renderer = try CatRenderer(device: queue!.device, asset: asset)
        wardrobe = Wardrobe(store: CoatStore(folder: folder, layout: asset.mesh.layout), settings: settings, queue: queue!)
        wardrobe.store.discard = { try FileManager.default.removeItem(at: $0) }
    }
    deinit { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(atPath: suite + ".plist") }

    private func model(_ start: StartCoat = .black) throws -> PaintModel { try PaintModel(asset: asset, renderer: renderer, queue: queue!, wardrobe: wardrobe, start: start) }
    /// What a new start of the program would find.
    private func restarted() -> Wardrobe { Wardrobe(store: CoatStore(folder: folder, layout: asset.mesh.layout), settings: settings, queue: queue!) }

    @Test func anUntouchedCatIsNotKept() throws {
        let m = try model()
        #expect(m.isNew && m.coats.isEmpty && wardrobe.outfit == nil)
        m.flush()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
    @Test func theFirstChangeIsWornAndKept() throws {
        let m = try model()
        m.color = .named("cream"); m.fill(); m.eyes(.named("blue")); m.rename("  Сніжок ")
        #expect(wardrobe.worn == m.coat.id)
        m.flush()
        let w = restarted()
        #expect(w.worn == m.coat.id && w.outfit?.eyes.id == "blue" && w.store.coats.map(\.name) == ["Сніжок"])
        #expect(w.store.pixels(m.coat.id) == m.painter.pixels())
    }
    @Test func undoTakesBackColoursEyesAndTheStartingCoat() throws {
        let m = try model(); let before = m.painter.pixels()
        m.use(.siamese); let siamese = m.painter.pixels()
        m.fill()
        #expect(m.canUndo && !m.canRedo)
        m.undo(); #expect(m.painter.pixels() == siamese && m.coat.pattern == .siamese)
        m.undo(); #expect(m.painter.pixels() == before && m.coat.pattern == .black && m.coat.eyes == "gold" && !m.canUndo)
        m.redo(); #expect(m.painter.pixels() == siamese && m.coat.eyes == "blue")
        m.flush()
        #expect(restarted().store.pixels(m.coat.id) == siamese)
    }
    @Test func goesFromCatToCat() throws {
        let m = try model(); m.use(.calico); let first = m.coat.id, calico = m.painter.pixels()
        m.startNew(); m.use(.tuxedo); let second = m.coat.id
        #expect(m.coats.map(\.id) == [first, second] && m.coats.map(\.name) == ["Мій кіт 1", "Мій кіт 2"])
        m.open(first)
        #expect(m.painter.pixels() == calico && wardrobe.worn == first && !m.canUndo)
        m.remove()
        #expect(m.coat.id == second && wardrobe.worn == second)
        m.remove()
        #expect(m.isNew && wardrobe.outfit == nil && settings.painted == nil)
        m.flush(); #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
    @Test func aLostPictureLeavesTheCatItsOwnCoat() throws {
        let m = try model(); m.use(.blue); m.flush()
        try Data("not a picture".utf8).write(to: wardrobe.store.picture(m.coat.id))
        #expect(restarted().outfit == nil)
    }
    @Test func turningAndZoomingKeepThePlaceUnderThePointer() throws {
        let m = try model(), size = CGSize(width: 628, height: 700), p = CGPoint(x: 400, y: 300)
        let before = m.spot(p, size); m.zoom(2.5, at: p, size); let after = m.spot(p, size)
        #expect(simd_distance(before, after) < 1e-3)
        m.zoom(0.01, at: p, size); #expect(m.look.zoom == 1 && m.look.pan == .zero)
    }
    /// A program with everything but the cat on the screen.
    private func program() -> AppDelegate { let a = AppDelegate(settings: settings); Tongue.shared.language = .uk; a.wardrobe = wardrobe; a.prepare(asset, renderer, queue!); return a }
    private func menu(_ app: AppDelegate) -> [NSMenuItem] { let m = NSMenu(); app.menuNeedsUpdate(m); return m.items }

    @Test func theMenuOnlyChoosesBetweenLifeAndPointer() throws {
        let app = program(); settings.enabled = false
        func item(_ t: String) throws -> NSMenuItem { try #require(menu(app).first { $0.title == t }) }
        #expect(menu(app).map(\.title) == ["Живе своїм життям", "Замість курсора", "", "Відкрити CATuse…", "Завершити CATuse"])
        #expect(settings.alive, "the cat lives its own life unless told otherwise")
        #expect(menu(app).allSatisfy { $0.state == .off }, "the cat is not on the screen")
        let p = try item("Замість курсора"); _ = (p.target as? NSObject)?.perform(try #require(p.action), with: p)
        #expect(!settings.alive && settings.enabled)
        #expect(try item("Замість курсора").state == .on && item("Живе своїм життям").state == .off)
        let l = try item("Живе своїм життям"); _ = (l.target as? NSObject)?.perform(try #require(l.action), with: l)
        #expect(settings.alive)
        #expect(try item("Живе своїм життям").state == .on && item("Замість курсора").state == .off)
    }
    @Test func speaksBothLanguages() throws {
        defer { Tongue.shared.language = .uk }
        let app = program()
        app.speak(.en)
        #expect(settings.language == .en && menu(app).map(\.title) == ["Lives its own life", "Instead of the pointer", "", "Open CATuse…", "Quit CATuse"])
        #expect(WindowModel.Tab.allCases.map(\.title) == ["Editor", "Mechanics", "Settings"])
        let english: [String] = ThingKind.allCases.map(\.title) + Deed.allCases.map(\.title) + FurColor.all.map(\.name) + EyeColor.all.map(\.name) + StartCoat.allCases.map(\.title)
            + MechanismModel.groups.flatMap { $0 }.map(MechanismModel.title) + Settings.sizes.map(\.title) + Settings.volumes.map(\.title) + PaintModel.Side.allCases.map(\.title)
        #expect(english.filter { $0.isEmpty || $0.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } } == [])
        app.speak(.uk)
        let ours: [String] = ThingKind.allCases.map(\.title) + Deed.allCases.map(\.title) + FurColor.all.map(\.name) + EyeColor.all.map(\.name) + StartCoat.allCases.map(\.title)
            + MechanismModel.groups.flatMap { $0 }.map(MechanismModel.title) + Settings.sizes.map(\.title) + Settings.volumes.map(\.title) + PaintModel.Side.allCases.map(\.title)
        #expect(ours.filter { $0.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic } } == [])
        #expect(AppDelegate(settings: settings).settings.language == .uk && Tongue.shared.language == .uk, "remembered")
        #expect(Tongue.Language.system(["uk-UA", "en"]) == .uk && Tongue.Language.system(["de-DE", "uk"]) == .en)
    }
    @Test func theWindowMakesWhatATabNeeds() throws {
        let app = program(), w = try #require(app.makeWindow()), m = w.model
        #expect(m.paint == nil && m.mechanics == nil, "nothing heavy before it is needed")
        m.show(.settings); #expect(m.tab == .settings && m.paint == nil && settings.tab == "settings")
        m.show(.editor); #expect(m.paint != nil && m.canvas != nil && settings.tab == "editor")
        let p = m.paint; m.paint?.use(.siamese)
        m.show(.mechanics)
        #expect(m.mechanics?.wear == .painted && m.mechanics?.resting == false, "the mechanics show what the cat wears")
        m.show(.editor)
        #expect(m.paint === p && m.mechanics?.resting == true)
        app.wear("orange"); m.show(.mechanics)
        #expect(m.mechanics?.wear == .own(.orange))
        p?.flush()
    }
    @Test func theSettingsActAtOnce() throws {
        let m = try model(); m.use(.siamese); m.rename("Мурчик"); m.flush()
        let app = program(), panel = app.panel; panel.load()
        #expect(panel.cats.map(\.name) == ["Чорний", "Рудий", "Мурчик"] && panel.pictures.count == 3)
        #expect(panel.worn == m.coat.id)
        app.wear("orange"); #expect(panel.worn == "orange" && wardrobe.outfit == nil && settings.coat == .orange)
        app.wear(m.coat.id); #expect(panel.worn == m.coat.id && wardrobe.outfit != nil)
        #expect(panel.value(\.sound) == 2 && panel.value(\.hushed))
        app.setSound(0); panel.bind(\.hushed).wrappedValue = false
        #expect(settings.sound == 0 && !settings.hushed && panel.value(\.sound) == 0)
        settings.sound = 99; #expect(settings.sound == Settings.volumes.count - 1)
        panel.set(\.size, 96); #expect(settings.size == 96)
    }
    @Test func theMechanicsShowEveryAction() throws {
        let m = MechanismModel(asset: asset, renderer: renderer, queue: queue!) { (nil, .black) }
        let shown = MechanismModel.groups.flatMap { $0 }
        #expect(Set(shown) == Set(asset.actions.keys).subtracting(["DragHold", "DragWalk"]) && shown.count == Set(shown).count, "all but the two halves of a drag")
        for c in shown { m.clip = c; m.show(frame: m.last); #expect(m.frame == m.last); m.step(1); #expect(m.frame == 0) }
        m.playing = true; m.resting = true; m.advance(0.5); #expect(m.time < 0.01, "stands still behind another tab")
    }
    @Test func thingsAreRemembered() throws {
        let o = CatOverlay(asset: asset, renderer: renderer, queue: queue!, settings: settings, wardrobe: wardrobe)
        #expect(settings.things == nil)
        o.setOut(); #expect(settings.things?.count == ThingKind.allCases.count)
        o.toggle(.box); #expect(!o.has(.box) && settings.things?.count == ThingKind.allCases.count - 1)
        for k in ThingKind.allCases where o.has(k) { o.toggle(k) }
        #expect(settings.things == [], "nothing at all is a choice too")
        o.toggle(.box); #expect(o.has(.box))
    }
}
