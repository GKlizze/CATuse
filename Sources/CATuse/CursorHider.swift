import AppKit

/// Hides the system arrow while another app is in front.
///
/// macOS only lets the active app hide the cursor. The window server lifts that limit for a
/// connection that sets "SetsCursorInBackground"; the call is private, so every symbol is looked
/// up at run time and a missing one simply leaves the arrow visible. The window server
/// restores the arrow by itself when this process ends, even after a crash.
final class CursorHider {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
    private typealias IsVisible = @convention(c) () -> Int32

    private let isVisible: IsVisible?
    private let allowed: Bool
    private(set) var hidden = false
    private var timer: Timer?

    init() {
        let libs = ["/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                    "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"].map { (p: String) in dlopen(p, RTLD_LAZY) }
        func find<T>(_ names: [String], _: T.Type) -> T? {
            for n in names { for l in libs { if let s = dlsym(l, n) { return unsafeBitCast(s, to: T.self) } } }
            return nil
        }
        isVisible = find(["CGCursorIsVisible"], IsVisible.self)
        if let c = find(["CGSMainConnectionID", "SLSMainConnectionID"], Connection.self),
           let set = find(["CGSSetConnectionProperty", "SLSSetConnectionProperty"], SetProperty.self) {
            allowed = set(c(), c(), "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
        } else { allowed = false }
    }

    var works: Bool { allowed && (isVisible?() ?? 0) == 0 }

    func hide() {
        guard allowed, !hidden else { return }
        hidden = true
        CGDisplayHideCursor(CGMainDisplayID())
        // Some system transitions bring the arrow back; hiding is counted, so keep it balanced.
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self, self.hidden, let v = self.isVisible, v() != 0 else { return }
            CGDisplayShowCursor(CGMainDisplayID()); CGDisplayHideCursor(CGMainDisplayID())
        }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    func show() {
        guard hidden else { return }
        hidden = false; timer?.invalidate(); timer = nil
        CGDisplayShowCursor(CGMainDisplayID())
    }
}
