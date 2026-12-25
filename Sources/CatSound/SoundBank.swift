import AVFoundation
import CatCore

/// The sound files, read into memory: 44.1 kHz, one channel.
public final class SoundBank: @unchecked Sendable {
    public enum Failure: Error { case missing(String) }
    public static let rate: Double = 44100
    public let takes: [Noise: [[Float]]], loops: [Hum: [Float]]

    public static func bundled() throws -> SoundBank {
        // inside CATuse.app the sounds sit next to the other resources
        guard let folder = Bundle.main.url(forResource: "sounds", withExtension: nil) ?? Bundle.module.url(forResource: "sounds", withExtension: nil) else { throw Failure.missing("sounds") }
        return try SoundBank(folder: folder)
    }
    public init(folder: URL) throws {
        func read(_ name: String) throws -> [Float]? {
            let u = folder.appendingPathComponent(name + ".wav")
            guard FileManager.default.fileExists(atPath: u.path) else { return nil }
            let f = try AVAudioFile(forReading: u)
            guard f.processingFormat.sampleRate == SoundBank.rate, f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw Failure.missing(name) }
            try f.read(into: b)
            return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        }
        var t: [Noise: [[Float]]] = [:], l: [Hum: [Float]] = [:]
        for n in Noise.allCases {
            var all: [[Float]] = []
            while let x = try read("\(n.rawValue)\(all.count + 1)") { all.append(x) }
            guard !all.isEmpty else { throw Failure.missing(n.rawValue) }
            t[n] = all
        }
        for h in Hum.allCases { guard let x = try read(h.rawValue) else { throw Failure.missing(h.rawValue) }; l[h] = x }
        takes = t; loops = l
    }

    /// The same sound played `rate` times as fast, and so as much higher. A loop stays one.
    static func bend(_ x: [Float], by rate: Float, loop: Bool = false) -> [Float] {
        guard abs(rate - 1) > 1e-4, x.count > 1 else { return x }
        let n = max(1, Int(Float(x.count) / rate)), step = loop ? Float(x.count) / Float(n) : rate
        return (0..<n).map { i in
            let p = Double(i) * Double(step), k = min(Int(p), x.count - 1), f = Float(p - Double(k))
            return x[k] + ((k + 1 < x.count ? x[k + 1] : loop ? x[0] : 0) - x[k]) * f
        }
    }
}

/// Every cat has a voice of its own.
public enum Voice {
    /// How much higher than usual: the ginger one is deeper, a painted one keeps whatever voice it got, and big cats are deeper than small ones.
    public static func pitch(coat: Coat, painted: String? = nil, size: Float = 72) -> Float {
        let own: Float
        if let p = painted {
            let h = p.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
            own = 0.88 + 0.24 * Float((h >> 24) % 1000) / 999
        } else { own = coat == .orange ? 0.89 : 1.05 }
        return own * pow(72 / max(size, 1), 0.18)
    }
}

public enum SoundFile {
    /// Two channels, 44.1 kHz, 16 bits.
    public static func write(_ left: [Float], _ right: [Float], to url: URL) throws {
        let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundBank.rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(max(left.count, 1))) else { return }
        b.frameLength = AVAudioFrameCount(left.count)
        for (k, x) in [left, right].enumerated() { x.withUnsafeBufferPointer { if let p = $0.baseAddress { b.floatChannelData![k].update(from: p, count: x.count) } } }
        try f.write(from: b)
    }
}
