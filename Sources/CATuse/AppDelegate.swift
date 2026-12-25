import AppKit
import CatCore
import CatRender
import CatSound
import Metal
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let settings: Settings
    var wardrobe: Wardrobe?
    private(set) var overlay: CatOverlay?, window: CatWindow?
    /// The settings tab, which outlives the window.
    let panel = SettingsModel()
    private let hider = CursorHider()
    private var asset: CatAsset?, queue: MTLCommandQueue?, renderer: CatRenderer?
    private var item: NSStatusItem?, busyPainting = false

    init(settings: Settings = Settings()) {
        self.settings = settings; super.init()
        Tongue.shared.language = settings.language ?? .system()
        panel.app = self
    }

    func applicationDidFinishLaunching(_: Notification) {
        do {
            guard let device = MTLCreateSystemDefaultDevice(), let q = device.makeCommandQueue() else { throw CatRenderer.Failure.setup("Metal") }
            let a = try CatAsset.bundled(), r = try CatRenderer(device: device, asset: a)
            prepare(a, r, q)
            overlay = CatOverlay(asset: a, renderer: r, queue: q, settings: settings, wardrobe: wardrobe!, speaker: (try? SoundBank.bundled()).map { Speaker(bank: $0) })
        } catch {
            let alert = NSAlert()
            alert.messageText = tr("Не вдалося запустити CATuse", "CATuse could not start")
            alert.informativeText = "\(error)"
            alert.runModal(); NSApp.terminate(nil); return
        }
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        i.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "CATuse")
        let menu = NSMenu(); menu.delegate = self; i.menu = menu; item = i
        overlay?.onMenu = { [weak menu] e, v in if let menu { NSMenu.popUpContextMenu(menu, with: e, for: v) } }
        apply()
        let n = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            n.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        // a locked or dark screen has no cat, so there is nothing to be heard either
        for (name, m) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.sessionDidResignActiveNotification, true), (NSWorkspace.screensDidWakeNotification, false), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            n.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.away(m) }
        }
        for (name, m) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in self?.locked = m; self?.away(m) }
        }
        away(false)
        NSApp.mainMenu = shortcuts()
        tidyMemory()
        // the first start shows where everything is; later the cat simply appears
        if let i = CommandLine.arguments.firstIndex(of: "--tab"), i + 1 < CommandLine.arguments.count { openWindow(.init(rawValue: CommandLine.arguments[i + 1])) }
        else if settings.tab == nil { openWindow(.settings) }
    }

    /// Everything the window needs, apart from the cat on the screen.
    func prepare(_ a: CatAsset, _ r: CatRenderer, _ q: MTLCommandQueue) {
        asset = a; queue = q; renderer = r; panel.portraits = Portraits(asset: a, renderer: r, queue: q)
        if wardrobe == nil { wardrobe = Wardrobe(store: CoatStore(folder: settings.coats ?? CoatStore.standardFolder, layout: a.mesh.layout), settings: settings, queue: q) }
    }

    /// Starting the app again while it runs is the way in when the menu bar has no room for the icon.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        openWindow(nil); return false
    }

    func applicationWillTerminate(_: Notification) { window?.model.paint?.flush(); overlay?.stop(); hider.show() }

    @objc private func refresh() { hider.show(); apply() }

    private var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    private func away(_ m: Bool) { overlay?.speaker?.set(muted: m || locked) }

    private func apply() {
        overlay?.tune()
        if settings.enabled { overlay?.start(); if busyPainting || settings.alive { hider.show() } else { hider.hide() } } else { hider.show(); overlay?.stop() }
    }

    // MARK: menu

    /// The menu only chooses what the cat is; everything else is in the window.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ on: Bool = false, tag: Int = 0, key: String = "") {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self; i.state = on ? .on : .off; i.tag = tag; menu.addItem(i)
        }
        add(tr("Живе своїм життям", "Lives its own life"), #selector(pickLife), settings.enabled && settings.alive, tag: 1)
        add(tr("Замість курсора", "Instead of the pointer"), #selector(pickLife), settings.enabled && !settings.alive, tag: 0)
        menu.addItem(.separator())
        add(tr("Відкрити CATuse…", "Open CATuse…"), #selector(openLast), key: ",")
        add(tr("Завершити CATuse", "Quit CATuse"), #selector(quit), key: "q")
    }
    @objc private func pickLife(_ s: NSMenuItem) { live(s.tag == 1) }
    @objc private func openLast() { openWindow(nil) }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: what the settings tab does

    func change(_ f: (Settings) -> Void) { f(settings); apply(); panel.touch() }
    func live(_ on: Bool) { change { $0.alive = on; $0.enabled = true } }
    func callCat() { overlay?.mind.call() }
    func toggleThing(_ k: ThingKind) { overlay?.toggle(k); panel.touch() }
    func setOut() { overlay?.setOut(); panel.touch() }
    func setSound(_ k: Int) { change { $0.sound = k }; overlay?.sample() }
    func speak(_ l: Tongue.Language) { Tongue.shared.language = l; change { $0.language = l }; NSApp?.mainMenu = shortcuts() }
    /// "black", "orange" or the id of a painted coat.
    func wear(_ id: String) {
        if let own = ["black": Coat.black, "orange": .orange][id] { wardrobe?.wear(own) }
        else {
            window?.model.paint?.open(id)
            if wardrobe?.worn != id, wardrobe?.wear(id) != true { complain(CocoaError(.fileReadCorruptFile)) }
        }
        change { _ in }
    }
    var startsAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    func startAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSAlert(error: error).runModal() }
        panel.touch()
    }

    // MARK: window

    /// Reading the model and painting go through big blocks that the allocator would hold on to.
    private func tidyMemory() { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { malloc_zone_pressure_relief(nil, 0) } }

    private func complain(_ e: Error) {
        let a = NSAlert(); a.messageText = tr("Не вдалося відкрити або зберегти розфарбування", "The painted coat could not be opened or saved"); a.informativeText = e.localizedDescription; a.runModal()
    }

    /// nil: the tab that was open last.
    func openWindow(_ tab: WindowModel.Tab?) {
        let t = tab ?? settings.tab.flatMap(WindowModel.Tab.init) ?? .settings
        if window == nil { window = makeWindow() }
        guard let w = window else { return }
        w.model.show(t)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if t == .editor, let c = w.model.canvas { w.makeFirstResponder(c) }
    }

    func makeWindow() -> CatWindow? {
        guard let asset, let queue, let renderer, let wardrobe else { return nil }
        let m = WindowModel(.settings, settings: panel)
        m.problem = { [weak self] in self?.complain($0) }
        m.makePaint = { [weak self, settings] in
            let p = try PaintModel(asset: asset, renderer: renderer, queue: queue, wardrobe: wardrobe, start: settings.coat == .orange ? .orangeTabby : .black)
            p.problem = { self?.complain($0) }
            return p
        }
        m.onCanvas = { [weak self] at in
            guard let self else { return }
            // the brush needs a precise pointer: the arrow comes back and the cat waits in the corner
            busyPainting = at != nil; overlay?.waitAt = at; if at != nil { overlay?.guestAt = at }; apply()
        }
        m.makeMechanics = {
            // its own renderer: the working textures are sized for one view
            (try? CatRenderer(device: queue.device, asset: asset)).map { MechanismModel(asset: asset, renderer: $0, queue: queue) { (wardrobe.outfit, wardrobe.own) } }
        }
        m.onTab = { [weak self] t in self?.settings.tab = t.rawValue; if t != .editor { self?.overlay?.guestAt = nil } }
        let w = CatWindow(model: m)
        // the big working textures go away with the window
        w.onClose = { [weak self] in self?.window?.model.paint?.flush(); self?.overlay?.guestAt = nil; DispatchQueue.main.async { self?.window = nil; self?.tidyMemory() } }
        return w
    }

    /// Never shown, since the app lives in the menu bar, but its shortcuts work in the window.
    private func shortcuts() -> NSMenu {
        let bar = NSMenu()
        func menu(_ items: [(String, Selector, String)], tags: Bool = false) {
            let m = NSMenu(); for (k, (t, a, key)) in items.enumerated() { let i = NSMenuItem(title: t, action: a, keyEquivalent: key); if tags { i.tag = k }; m.addItem(i) }
            let i = NSMenuItem(); i.submenu = m; bar.addItem(i)
        }
        menu([(tr("Завершити CATuse", "Quit CATuse"), #selector(NSApplication.terminate), "q")])
        menu([(tr("Скасувати", "Undo"), #selector(CatWindow.undoPaint), "z"), (tr("Повернути", "Redo"), #selector(CatWindow.redoPaint), "Z"), (tr("Вирізати", "Cut"), #selector(NSText.cut), "x"),
              (tr("Копіювати", "Copy"), #selector(NSText.copy), "c"), (tr("Вставити", "Paste"), #selector(NSText.paste), "v"), (tr("Вибрати все", "Select All"), #selector(NSText.selectAll), "a")])
        menu([(tr("Закрити", "Close"), #selector(NSWindow.performClose), "w"), (tr("Згорнути", "Minimize"), #selector(NSWindow.performMiniaturize), "m")])
        menu(WindowModel.Tab.allCases.enumerated().map { ($0.element.title, #selector(CatWindow.showTab), "\($0.offset + 1)") }, tags: true)
        return bar
    }
}
