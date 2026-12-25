import AppKit
@testable import CatCore
@testable import CatRender
@testable import CATuse
import Metal
import Testing

/// Takes pictures of the real window for the trailer, without showing it and without the cat, which is filmed apart:
///   CATUSE_PICTURES=<folder> swift test --filter WindowPictures
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CATUSE_PICTURES"] != nil), .serialized) @MainActor struct WindowPictures {
    @Test func take() throws {
        let to = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CATUSE_PICTURES"]!), tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp); try? FileManager.default.removeItem(atPath: tmp.path + ".plist"); Tongue.shared.language = .uk }
        _ = NSApplication.shared
        let asset = try CatAsset.bundled(), queue = MTLCreateSystemDefaultDevice()!.makeCommandQueue()!, renderer = try CatRenderer(device: queue.device, asset: asset)
        var apps: [AppDelegate] = []
        for l in Tongue.Language.allCases {
            let app = AppDelegate(settings: Settings(store: UserDefaults(suiteName: tmp.path)!))
            apps.append(app)
            app.wardrobe = Wardrobe(store: CoatStore(folder: tmp.appendingPathComponent(l.rawValue), layout: asset.mesh.layout), settings: app.settings, queue: queue)
            app.prepare(asset, renderer, queue)
            Tongue.shared.language = l
            let w = app.makeWindow()!, view = w.contentView!
            func shoot(_ name: String) throws {
                for _ in 0..<4 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)); view.layoutSubtreeIfNeeded() }
                let k = 3, r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1000 * k, pixelsHigh: 700 * k, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                r.size = view.bounds.size; view.cacheDisplay(in: view.bounds, to: r)
                try r.representation(using: .png, properties: [:])!.write(to: to.appendingPathComponent("\(l.rawValue)-\(name).png"))
            }
            w.model.show(.editor)
            let p = w.model.paint!
            p.startNew(.white)
            for c in ["orange", "black", "pink"] { p.color = .named(c); try shoot("editor-\(c)") }
            p.eyes(.named("green")); try shoot("editor-eyes")
            w.model.show(.mechanics)
            let m = w.model.mechanics!; m.playing = true; m.resting = true
            for (c, bones) in [("Walk", false), ("Walk", true), ("Sprint", true), ("Pounce", true)] { m.clip = c; m.bones = bones; try shoot("mechanics-\(c)\(bones ? "-bones" : "")") }
            w.model.show(.settings); try shoot("settings")
            p.flush()
        }
    }
}
