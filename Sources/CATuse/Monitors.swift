import AppKit
import CoreAudio
import Darwin

/// Clicks and scrolling anywhere on screen. Mouse monitors need no permission.
final class MouseMonitor {
    var onPress: ((Int) -> Void)?, onRelease: (() -> Void)?, onScroll: ((Float) -> Void)?
    private var tokens: [Any] = []

    init() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel]
        if let t = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) { tokens.append(t) }
        if let t = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0); return $0 }) { tokens.append(t) }
    }
    deinit { tokens.forEach(NSEvent.removeMonitor) }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: onPress?(e.buttonNumber)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: onRelease?()
        case .scrollWheel:
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
            let d = abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) ? e.scrollingDeltaY : e.scrollingDeltaX
            if d != 0 { onScroll?(Float(d * k)) }
        default: break
        }
    }
}

/// Reports changes of the system output volume.
final class VolumeMonitor {
    var onChange: ((Float) -> Void)?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var last: Float?
    private var volume = AudioObjectPropertyAddress(mSelector: AudioObjectPropertySelector(0x766D_7663), // 'vmvc', the main volume
                                                    mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private lazy var volumeChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.report() }

    init() {
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, .main) { [weak self] _, _ in self?.attach() }
        attach()
    }

    private func attach() {
        if device != kAudioObjectUnknown { AudioObjectRemovePropertyListenerBlock(device, &volume, .main, volumeChanged) }
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &output, 0, nil, &size, &id) == noErr else { device = 0; return }
        device = id; last = read()
        AudioObjectAddPropertyListenerBlock(id, &volume, .main, volumeChanged)
    }

    private func read() -> Float? {
        var v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &volume, 0, nil, &size, &v) == noErr ? v : nil
    }

    private func report() {
        guard let v = read(), abs(v - (last ?? -1)) > 0.001 else { return }
        last = v; onChange?(v)
    }
}

/// Tells whether a program listens to the microphone, as during a call. Core Audio says so without asking for a permission.
enum Microphone {
    /// Listens all day for "Siri" and does not count.
    private static let ears = ["com.apple.corespeechd", "com.apple.CoreSpeech", "com.apple.SiriNCService", "com.apple.siri"]

    static var isOpen: Bool {
        guard #available(macOS 14.2, *) else { return false }
        func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ start: T) -> T? {
            var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), v = start, n = UInt32(MemoryLayout<T>.size)
            return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(o, &a, 0, nil, &n, $0) } == noErr ? v : nil
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), n = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &n) == noErr, n > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &n, &ids) == noErr else { return false }
        return ids.contains { i in
            guard get(i, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1 else { return false }
            let who = get(i, kAudioProcessPropertyBundleID, nil as Unmanaged<CFString>?)??.takeRetainedValue() as String? ?? ""
            return !ears.contains { who.hasPrefix($0) }
        }
    }
}

/// True while the processor stays busy.
final class LoadMonitor {
    private(set) var busy = false
    /// Share of all cores in use during the last second.
    private(set) var use = 0.0
    private let high, low: Double
    private var before: (busy: UInt64, total: UInt64)?, streak = 0
    private var timer: Timer?

    init(high: Double = 0.85, low: Double = 0.6) {
        self.high = high; self.low = low
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    deinit { timer?.invalidate() }

    private func sample() {
        var info = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n) }
        }
        guard ok == KERN_SUCCESS else { return }
        let t = info.cpu_ticks, idle = UInt64(t.2), work = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), now = (busy: work, total: work + idle)
        defer { before = now }
        guard let b = before, now.total > b.total, now.busy >= b.busy else { return }
        use = Double(now.busy - b.busy) / Double(now.total - b.total)
        streak = use > (busy ? low : high) ? streak + 1 : 0
        busy = streak >= (busy ? 1 : 4)
    }
}

enum Menus {
    /// Whether an open menu lies under the point (global, y down). Window bounds need no permission.
    static func contain(_ p: CGPoint) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains { w in
            guard w[kCGWindowLayer as String] as? Int == level, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return r.width > 40 && r.height > 20 && r.contains(p)
        }
    }
}
