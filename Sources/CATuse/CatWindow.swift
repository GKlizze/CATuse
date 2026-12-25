import AppKit
import CatCore
import CatRender
import SwiftUI

/// What the window shows. The painting and the mechanics are made when their tab is opened for the first time.
@Observable final class WindowModel {
    enum Tab: String, CaseIterable {
        case editor, mechanics, settings
        var title: String { switch self { case .editor: tr("Редактор", "Editor"); case .mechanics: tr("Механіка", "Mechanics"); case .settings: tr("Налаштування", "Settings") } }
    }
    private(set) var tab: Tab
    private(set) var paint: PaintModel?
    private(set) var canvas: PaintCanvas?
    private(set) var mechanics: MechanismModel?
    @ObservationIgnored let settings: SettingsModel
    @ObservationIgnored var makePaint: (() throws -> PaintModel)?
    @ObservationIgnored var makeMechanics: (() -> MechanismModel?)?
    @ObservationIgnored var problem: ((Error) -> Void)?
    @ObservationIgnored var onTab: ((Tab) -> Void)?
    /// Where the live cat should wait while one paints, nil when it is free again.
    @ObservationIgnored var onCanvas: ((CGPoint?) -> Void)?

    init(_ tab: Tab, settings: SettingsModel) { self.tab = tab; self.settings = settings }

    func show(_ t: Tab) {
        if t == .editor, paint == nil {
            do { paint = try makePaint?(); canvas = paint.map(PaintCanvas.init); canvas?.onCanvas = { [weak self] in self?.onCanvas?($0) } } catch { problem?(error); return }
        }
        if t == .mechanics, mechanics == nil { mechanics = makeMechanics?() }
        if t != .editor { canvas?.leave() }
        if t != .mechanics { mechanics?.resting = true } else { mechanics?.resting = false; mechanics?.refresh() }
        if t == .settings { settings.load() }
        tab = t; onTab?(t)
    }
}

/// The one window of the program: painting, looking at how the cat moves, and all the settings.
final class CatWindow: NSWindow, NSWindowDelegate {
    let model: WindowModel
    var onClose: (() -> Void)?

    init(model: WindowModel) {
        self.model = model
        let size = NSSize(width: 1000, height: 700)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "CATuse"; titlebarAppearsTransparent = true; titleVisibility = .hidden; isReleasedWhenClosed = false
        appearance = NSAppearance(named: .aqua)
        backgroundColor = NSColor(srgbRed: 0.902, green: 0.902, blue: 0.902, alpha: 1)
        let host = NSHostingView(rootView: CatWindowView(model: model))
        host.safeAreaRegions = []                    // the page runs under the title bar
        contentView = host
        contentMinSize = NSSize(width: 890, height: 690)
        setContentSize(size); center(); delegate = self
    }
    /// Brings the three round buttons down to the middle of the tabs. The system puts them back whenever the window changes its size.
    private func alignButtons() {
        guard !styleMask.contains(.fullScreen), let bar = standardWindowButton(.closeButton)?.superview?.superview else { return }
        let h: CGFloat = 50
        bar.frame = NSRect(x: 0, y: frame.height - h, width: frame.width, height: h)
        for (k, b) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = standardWindowButton(b) else { continue }
            b.setFrameOrigin(NSPoint(x: 20 + CGFloat(k) * 21, y: (h - b.frame.height) / 2))
        }
    }
    override func layoutIfNeeded() { super.layoutIfNeeded(); alignButtons() }
    func windowDidResize(_: Notification) { alignButtons() }
    func windowDidBecomeKey(_: Notification) { alignButtons() }
    func windowDidExitFullScreen(_: Notification) { alignButtons() }
    func windowDidResignKey(_: Notification) { model.canvas?.leave() }
    func windowWillClose(_: Notification) { model.canvas?.leave(); onClose?() }

    /// While a name is being typed, undo belongs to the text.
    @objc func undoPaint(_: Any?) { if let t = firstResponder as? NSTextView { t.undoManager?.undo() } else if editing { model.paint?.undo() } }
    @objc func redoPaint(_: Any?) { if let t = firstResponder as? NSTextView { t.undoManager?.redo() } else if editing { model.paint?.redo() } }
    private var editing: Bool { model.tab == .editor && model.canvas?.painting == false }
    @objc func showTab(_ s: NSMenuItem) { model.show(WindowModel.Tab.allCases[s.tag]) }
}

struct CatWindowView: View {
    @State var model: WindowModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            switch model.tab {
            case .editor: if let p = model.paint, let c = model.canvas { PaintView(model: p, canvas: c) }
            case .mechanics: if let m = model.mechanics { MechanismView(model: m) }
            case .settings: SettingsView(model: model.settings)
            }
            TabBar(model: model).padding(.leading, 94).padding(.top, 8.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.paper).foregroundStyle(.black)
    }
}

private struct TabBar: View {
    let model: WindowModel
    var body: some View {
        HStack(spacing: 2) {
            ForEach(WindowModel.Tab.allCases, id: \.self) { t in
                let on = model.tab == t
                Button { model.show(t) } label: {
                    Text(t.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(on ? 1 : 0.55)).fixedSize()
                        .padding(.horizontal, 13).frame(height: 27).background(Capsule().fill(on ? Color(white: 0.985) : .clear)).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3).background(Capsule().fill(Color(white: 0.83)))
        .accessibilityElement(children: .contain).accessibilityLabel(tr("Вкладки", "Tabs"))
    }
}
