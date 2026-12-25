import CoreGraphics
import Foundation
import ImageIO

/// What is remembered about a painted coat besides its picture.
public struct PaintedCoat: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var eyes: String
    public var pattern: StartCoat
    public var created: Date
    /// Which unwrapping of the model it was painted on.
    public var layout: String
    public init(id: String = UUID().uuidString, name: String, eyes: String, pattern: StartCoat, created: Date = Date(), layout: String) {
        self.id = id; self.name = name; self.eyes = eyes; self.pattern = pattern; self.created = created; self.layout = layout
    }
}

/// Painted coats as files: `<id>.png` with the flat picture, `<id>.json` with the rest.
public final class CoatStore {
    public let folder: URL
    public let layout: String
    public private(set) var coats: [PaintedCoat] = []
    /// What becomes of the files of a removed coat.
    var discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    public static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CATuse/Coats", isDirectory: true)
    }

    public init(folder: URL = CoatStore.standardFolder, layout: String) { self.folder = folder; self.layout = layout; reload() }

    public func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        coats = files.filter { $0.pathExtension == "json" }
            .compactMap { f in (try? Data(contentsOf: f)).flatMap { try? JSONDecoder().decode(PaintedCoat.self, from: $0) }.flatMap { $0.id == f.deletingPathExtension().lastPathComponent ? $0 : nil } }
            .filter { $0.layout == layout && FileManager.default.fileExists(atPath: picture($0.id).path) }
            .sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }
    public func coat(_ id: String) -> PaintedCoat? { coats.first { $0.id == id } }
    public func picture(_ id: String) -> URL { folder.appendingPathComponent(id + ".png") }
    private func card(_ id: String) -> URL { folder.appendingPathComponent(id + ".json") }

    /// The picture goes first: a card without a picture would be a coat that cannot be worn.
    public func save(_ c: PaintedCoat, pixels: Data?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let pixels { try CoatStore.writePNG(pixels, to: picture(c.id)) }
        try JSONEncoder().encode(c).write(to: card(c.id), options: .atomic)
    }
    /// Keeps the list in step with what is about to be written.
    public func note(_ c: PaintedCoat) { if let i = coats.firstIndex(where: { $0.id == c.id }) { coats[i] = c } else { coats.append(c) } }

    /// Moves the files to the Trash.
    public func remove(_ id: String) throws {
        for u in [card(id), picture(id)] where FileManager.default.fileExists(atPath: u.path) { try discard(u) }
        coats.removeAll { $0.id == id }
    }
    public func pixels(_ id: String) -> Data? { CoatStore.readPNG(picture(id)) }

    // MARK: pictures

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func writePNG(_ d: Data, to url: URL) throws {
        let n = Painter.size, out = NSMutableData()
        guard d.count == n * n * 4, let p = CGDataProvider(data: d as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        try (out as Data).write(to: url, options: .atomic)
    }

    /// Also takes a picture that went through another program, as long as it kept its size.
    public static func readPNG(_ url: URL) -> Data? {
        let n = Painter.size
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(s, 0, nil), img.width == n, img.height == n else { return nil }
        var d = Data(count: n * n * 4)
        let ok = d.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.setBlendMode(.copy); c.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return ok ? d : nil
    }
}
