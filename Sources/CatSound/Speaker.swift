import AVFoundation
import CatCore

/// Lets the cat be heard. Everything about the sound device happens on a queue of its own, so that the picture never waits for it.
public final class Speaker: @unchecked Sendable {
    private struct Line { let node = AVAudioPlayerNode(); var until = 0.0, since = 0.0 }
    private struct Loop { let node = AVAudioPlayerNode(); var on = false, level: Float = 0, goal: Float = 0, pan: Float = 0 }

    private let bank: SoundBank, engine = AVAudioEngine(), queue = DispatchQueue(label: "sound", qos: .userInteractive)
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundBank.rate, channels: 1)!
    private var lines: [Line] = (0..<12).map { _ in Line() }, loops: [Hum: Loop] = [:]
    private var last: [Noise: (time: Double, take: Int)] = [:]
    private var volume: Float = 0, pitch: Float = 1, left: Float = 0, width: Float = 1
    private var busyAt = 0.0, tickAt = 0.0, retryAt = 0.0, quietAt = -9.0, isQuiet = false, muted = false
    private var timer: DispatchSourceTimer?, watcher: NSObjectProtocol?
    private let offline: Bool
    private var rendered = 0.0
    private var dice = SystemRandomNumberGenerator()
    /// How many noises were really played; for tests.
    public private(set) var played = 0
    /// Asked every now and then: whether somebody needs silence, because a microphone is open.
    public var needsQuiet: (() -> Bool)?

    /// `offline`: nothing reaches the loudspeakers, `render` hands the sound out instead.
    public init(bank: SoundBank, offline: Bool = false) {
        self.bank = bank; self.offline = offline
        for h in Hum.allCases { loops[h] = Loop() }
        if offline { try? engine.enableManualRenderingMode(.offline, format: AVAudioFormat(standardFormatWithSampleRate: SoundBank.rate, channels: 2)!, maximumFrameCount: 4096) }
        for n in lines.map(\.node) + loops.values.map(\.node) { engine.attach(n) }
        // other headphones: the engine has stopped by itself and starts again with the next sound
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in self?.queue.async { self?.wired = false; self?.rest() } }
    }
    deinit { timer?.cancel(); if let w = watcher { NotificationCenter.default.removeObserver(w) }; engine.stop() }

    // MARK: from outside, any thread

    /// 0: silent … 1: as loud as the system allows.
    public func set(volume v: Float) { run { s in s.volume = v; if v <= 0 { s.rest() } else if s.wired { s.engine.mainMixerNode.outputVolume = v } } }
    public func set(pitch p: Float) { run { s in guard abs(p - s.pitch) > 1e-3 else { return }; s.pitch = p; for h in Hum.allCases where h.isVoice { s.end(h) } } }
    /// The part of the plane, in points, that lies between the left and the right loudspeaker.
    public func set(left l: Float, width w: Float) { run { s in s.left = l; s.width = max(w, 1) } }
    /// Nobody is there to listen: the screen is locked or asleep.
    public func set(muted m: Bool) { run { s in s.muted = m; if m { s.rest() } } }
    /// Gets the device ready for a sound that is about to come.
    public func wake() { run { s in if s.mayPlay { s.busyAt = s.now; _ = s.start() } } }
    /// Ends everything at once.
    public func hush() { run { $0.rest() } }

    public func play(_ c: Cue) { run { $0.strike(c) } }
    /// What hums right now; to be told with every picture.
    public func hum(_ h: [Hum: Tone], dt: Float) {
        fading = h.isEmpty ? fading - dt : 2                                          // long enough for everything to die away
        if fading > 0 { run { $0.drone(h, dt) } }
    }
    private var fading: Float = 0

    /// The next stretch of sound of an offline speaker: left and right.
    public func render(_ seconds: Double) -> (left: [Float], right: [Float]) {
        queue.sync {
            var l: [Float] = [], r: [Float] = [], left = Int((rendered + seconds) * SoundBank.rate) - Int(rendered * SoundBank.rate)
            rendered += seconds
            guard start(), let b = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else { return (l, r) }
            while left > 0, (try? engine.renderOffline(AVAudioFrameCount(min(left, 4096)), to: b)) == .success {
                l += UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)); r += UnsafeBufferPointer(start: b.floatChannelData![1], count: Int(b.frameLength))
                left -= Int(b.frameLength)
            }
            return (l, r)
        }
    }
    /// Whether the sound device is in use. An idle cat leaves it alone.
    public var isRunning: Bool { queue.sync { engine.isRunning } }

    // MARK: on the queue

    private func run(_ f: @escaping (Speaker) -> Void) { if offline { queue.sync { f(self) } } else { queue.async { [weak self] in if let self { f(self) } } } }
    private var now: Double { offline ? rendered : ProcessInfo.processInfo.systemUptime }
    private var mayPlay: Bool {
        guard volume > 0, !muted else { return false }
        if let ask = needsQuiet, now - quietAt > 1.5 { quietAt = now; let q = ask(); if q, !isQuiet { rest() }; isQuiet = q }
        return !isQuiet || needsQuiet == nil
    }
    private var wired = false

    private func start() -> Bool {
        if engine.isRunning { return true }
        guard now >= retryAt else { return false }
        if !wired {
            for n in lines.map(\.node) + loops.values.map(\.node) { engine.connect(n, to: engine.mainMixerNode, format: format) }
            wired = true
        }
        engine.mainMixerNode.outputVolume = volume
        do { try engine.start() } catch { retryAt = now + 5; return false }          // no loudspeaker at all: try again later
        for l in lines { l.node.play() }
        if !offline {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100)); t.setEventHandler { [weak self] in self?.check() }
            timer?.cancel(); timer = t; t.resume()
        }
        return true
    }
    /// Gives the device back: while it is held, the Mac would not go to sleep.
    private func rest() {
        for h in Hum.allCases { end(h) }
        for k in lines.indices { lines[k].node.stop(); lines[k].until = 0 }
        timer?.cancel(); timer = nil
        if engine.isRunning { engine.pause() }
    }
    private func check() {
        if loops.values.contains(where: \.on) {
            busyAt = now
            if now - tickAt > 1 { for h in Hum.allCases { end(h) } }                 // the pictures have stopped, so nobody would end the purring
            _ = mayPlay
        } else if now - busyAt > 6 { rest() }
    }

    private func pan(_ x: Float) -> Float { clamp((x - left) / width * 2 - 1, -1, 1) * 0.65 }
    private func buffer(_ x: [Float]) -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)) else { return nil }
        b.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        return b
    }

    private func strike(_ c: Cue) {
        let t = now, before = last[c.noise]
        guard c.gain > 0.01, mayPlay, t - (before?.time ?? -9) >= Double(c.noise.pause), let takes = bank.takes[c.noise], start() else { return }
        // never the same twice in a row
        var k = Int.random(in: 0..<takes.count, using: &dice)
        if takes.count > 1, k == before?.take { k = (k + Int.random(in: 1..<takes.count, using: &dice)) % takes.count }
        let vary: Float = c.noise.isVoice ? 0.03 : 0.08
        let x = SoundBank.bend(takes[k], by: (c.noise.isVoice ? pitch : 1) * Float.random(in: 1 - vary...1 + vary, using: &dice))
        guard let b = buffer(x), let i = lines.indices.min(by: { lines[$0].until < lines[$1].until }) else { return }
        if lines[i].until > t { lines[i].node.stop(); lines[i].node.play() }          // all taken: the one that ends first makes room
        lines[i].node.volume = c.gain; lines[i].node.pan = pan(c.at.x)
        lines[i].node.scheduleBuffer(b, completionHandler: nil)
        lines[i].until = t + Double(x.count) / SoundBank.rate; lines[i].since = t
        last[c.noise] = (t, k); busyAt = max(busyAt, lines[i].until); played += 1
    }

    private func drone(_ h: [Hum: Tone], _ dt: Float) {
        tickAt = now
        guard !h.isEmpty || loops.values.contains(where: \.on) else { return }
        let ok = mayPlay
        for k in Hum.allCases {
            var l = loops[k]!
            l.goal = ok ? h[k]?.gain ?? 0 : 0
            if let x = h[k]?.at.x { l.pan += (pan(x) - l.pan) * (l.on ? 1 - exp(-dt * 6) : 1) }
            if !l.on, l.goal > 0.01, start(), let b = buffer(SoundBank.bend(bank.loops[k]!, by: k.isVoice ? pitch : 1, loop: true)) {
                l.on = true; l.level = 0; l.node.volume = 0
                l.node.scheduleBuffer(b, at: nil, options: .loops); l.node.play()
            }
            if l.on {
                // purring comes slowly and goes slowly, a wheel starts and stops
                let slow = k.isVoice
                l.level += (l.goal - l.level) * (1 - exp(-dt / (l.goal > l.level ? (slow ? 0.18 : 0.05) : (slow ? 0.25 : 0.07))))
                l.node.volume = l.level; l.node.pan = l.pan; busyAt = now
            }
            loops[k] = l
            if l.on, l.goal <= 0.01, l.level < 0.004 { end(k) }
        }
    }
    private func end(_ h: Hum) { guard loops[h]!.on else { return }; loops[h]!.node.stop(); loops[h]!.on = false; loops[h]!.level = 0 }
}
