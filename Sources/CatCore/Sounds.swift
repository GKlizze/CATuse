import simd

/// Sounds that are over by themselves. Every noise has a few takes among the files: pat1.wav, pat2.wav, …; Art/sound.py makes them.
public enum Noise: String, CaseIterable, Sendable {
    case meow, mew, trill, yowl, mumble                                                             // the voice
    case sniff, lick, crunch, pat, pats, step, land, rub, drop, scratch, whoosh, thud               // the body
    case pour, clink, windup, wool, toy, clay, crash, card, wood                                    // the things

    /// Comes from the throat, so it is higher or lower from cat to cat.
    public var isVoice: Bool { switch self { case .meow, .mew, .trill, .yowl, .mumble: true; default: false } }
    /// Seconds until the same may be heard again.
    public var pause: Float { switch self { case .meow: 0.7; case .mew, .trill: 0.35; case .crash, .pour, .windup: 0.3; default: 0.045 } }
}

/// Sounds that go on for as long as something lasts.
public enum Hum: String, CaseIterable, Sendable {
    case purr, sleep, tumble, clockwork
    public var isVoice: Bool { self == .purr || self == .sleep }
}

/// One noise, now.
public struct Cue: Equatable, Sendable {
    public var noise: Noise, gain: Float
    /// Where on the screen it comes from, in points, y down.
    public var at: V2
    public init(_ noise: Noise, _ gain: Float = 1, at: V2) { self.noise = noise; self.gain = gain; self.at = at }
}

/// How loud a hum is at the moment, and where.
public struct Tone: Equatable, Sendable {
    public var gain: Float, at: V2
    public init(_ gain: Float, at: V2) { self.gain = gain; self.at = at }
}

extension Effects {
    typealias Beat = (time: Float, noise: Noise, gain: Float)

    /// What is heard while a clip plays. `every`: the clip goes on, and so do its sounds. The times belong to the clips in Art/anim.
    static func beats(_ clip: String, loud: Bool) -> (every: Float?, list: [Beat]) {
        switch clip {
        case "LeftPaw", "RightPaw": (nil, [(hit(clip)!, .pat, 1)])
        case "BothPaws": (nil, [(hit(clip)!, .pats, 1)])
        case "Pounce": (nil, [(0.46, .pats, 0.8)])
        case "Jump": (nil, [(0.60, .land, 0.8)])
        case "Push": (nil, [(0.34, .pat, 0.25), (0.58, .pat, 0.3), (1.22, .rub, 0.5)])
        // a loud one swells twice like the head in the clip, a quiet cat says it twice instead
        case "Meow": (nil, loud ? [(0.12, .meow, 1)] : [(0.12, .mew, 1), (0.60, .mew, 0.8)])
        case "SpinAndFall": (nil, [(0.22, .whoosh, 0.8), (0.48, .whoosh, 1), (0.74, .whoosh, 0.8), (0.90, .yowl, 1), (1.55, .thud, 1), (2.60, .land, 0.7)])
        case "Stretch": (nil, [(0.78, .mumble, 1)])
        case "WakeUp": (nil, [(1.18, .mumble, 0.8)])
        case "LieDown": (nil, [(1.10, .drop, 0.35)])
        case "Sniff": (nil, (0..<4).map { (0.34 + 0.18 * Float($0), .sniff, 1) })
        case "Eat": (3.2, (0..<6).map { (0.08 + 0.32 * Float($0), .crunch, 0.45) } + (0..<6).map { (2.0 + 0.2 * Float($0), .crunch, 1) })
        case "Groom": (4.8, (0..<6).map { (0.1 + 0.4 * Float($0), .lick, 1) } + [(2.55, .rub, 0.2), (3.65, .rub, 0.2)])
        case "Scratch": (0.9, [(0.20, .scratch, 1), (0.65, .scratch, 1)])
        default: (nil, [])
        }
    }

    /// The beats of a clip after `a` and up to `b`.
    static func noises(_ clip: String, loud: Bool = true, after a: Float, upTo b: Float) -> [(noise: Noise, gain: Float)] {
        let (every, list) = beats(clip, loud: loud)
        return list.filter { x in
            guard let T = every else { return x.time > a && x.time <= b }
            return ((b - x.time) / T).rounded(.down) > ((a - x.time) / T).rounded(.down) && b >= x.time
        }.map { ($0.noise, $0.gain) }
    }
}

extension ThingKind {
    /// What it sounds like when it knocks against something.
    var knock: Noise { switch self { case .ball: .wool; case .mouse: .toy; case .bowl: .clink; case .box: .card; case .post: .wood; case .plant: .clay } }
}

extension CatSim {
    /// Everything that hums: purring, breathing in its sleep, rolling about.
    public var hums: [Hum: Tone] {
        var h: [Hum: Tone] = [:]
        func add(_ k: Hum, _ g: Float) { if g > 0.01 { h[k] = Tone(g, at: screenRoot) } }
        let purr = max(fondness, mode == .action("PurrAndTurn") ? smooth(0, 0.25, clipAge) * (1 - smooth(1.8, 2.1, clipAge)) : 0)
        add(.purr, purr)
        // a cat that sleeps for minutes is not heard for minutes
        if mode == .rest("Sleep") { add(.sleep, smooth(0, 1.5, clipAge) * (1 - smooth(12.5, 15, clipAge)) * (1 - purr)) }
        if mode == .roll { add(.tumble, saturate(tumbling / 2.2)) }
        return h
    }
}

extension Mind {
    public var hums: [Hum: Tone] {
        var h = sim.hums
        if let m = room[.mouse], m.wound > 0, !m.held { h[.clockwork] = Tone(smooth(0, 0.8, m.wound), at: room.screen(m)) }
        return h
    }
    /// The things are heard too.
    func hear(_ e: Room.Event) {
        func at(_ k: ThingKind) -> V2 { room[k].map(room.screen) ?? sim.screenRoot }
        switch e {
        case .filled: sim.onNoise?(Cue(.pour, at: at(.bowl)))
        case .wound: sim.onNoise?(Cue(.windup, at: at(.mouse)))
        case .fell: sim.onNoise?(Cue(.crash, at: at(.plant)))
        case .hit(let k, let v): if v > 0.2 { sim.onNoise?(Cue(k.knock, saturate(v / 3), at: at(k))) }
        case .taken, .dropped, .righted: break
        }
    }
}
