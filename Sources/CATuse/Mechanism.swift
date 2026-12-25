import AppKit
import CatCore
import CatRender
import MetalKit
import SwiftUI

/// How the cat moves: every action, eight directions, frame stepping, bones.
@Observable final class MechanismModel {
    /// The actions, by what they are about.
    static let groups: [[String]] = [
        ["Idle", "Walk", "Run", "Sprint", "Jump", "Stalk"],
        ["Sit", "LieDown", "Sleep", "WakeUp", "Stretch", "Loading"],
        ["LeftPaw", "RightPaw", "BothPaws", "Push", "Scratch", "Pounce"],
        ["Meow", "PurrAndTurn", "SpinAndFall", "Groom", "Eat", "Sniff", "Roll", "Carried"],
    ]
    static func title(_ clip: String) -> String {
        switch clip {
        case "Idle": tr("Стоїть", "Idle"); case "Walk": tr("Йде", "Walk"); case "Run": tr("Біжить", "Run"); case "Sprint": tr("Мчить", "Sprint"); case "Jump": tr("Стрибає", "Jump")
        case "Sit": tr("Сидить", "Sit"); case "LieDown": tr("Лягає", "Lie down"); case "Sleep": tr("Спить", "Sleep"); case "WakeUp": tr("Прокидається", "Wake up"); case "Stretch": tr("Потягується", "Stretch"); case "Loading": tr("Чекає", "Loading")
        case "LeftPaw": tr("Ліва лапа", "Left paw"); case "RightPaw": tr("Права лапа", "Right paw"); case "BothPaws": tr("Обидві лапи", "Both paws"); case "Push": tr("Штовхає", "Push"); case "Scratch": tr("Точить кігті", "Scratch"); case "Stalk": tr("Чатує", "Stalk"); case "Pounce": tr("Кидається", "Pounce")
        case "Meow": tr("Нявкає", "Meow"); case "PurrAndTurn": tr("Муркоче", "Purr and turn"); case "SpinAndFall": tr("Крутиться", "Spin and fall"); case "Groom": tr("Вмивається", "Groom"); case "Eat": tr("Їсть", "Eat"); case "Sniff": tr("Нюхає", "Sniff"); case "Roll": tr("Котиться", "Roll"); case "Carried": tr("На руках", "Carried")
        default: clip
        }
    }
    enum Wear: Hashable { case painted, own(Coat) }

    let asset: CatAsset
    @ObservationIgnored let renderer: CatRenderer
    @ObservationIgnored let queue: MTLCommandQueue
    @ObservationIgnored private let worn: () -> (Outfit?, Coat)
    /// Another tab is in front.
    @ObservationIgnored var resting = false
    var clip = "Walk" { didSet { time = 0 } }
    var time: Float = 0
    var heading: Float = -.pi / 4
    var playing = true
    var speed: Float = 1
    var bones = false
    var wear = Wear.own(.black)
    private(set) var outfit: Outfit?

    /// `worn`: what the living cat wears now.
    init(asset: CatAsset, renderer: CatRenderer, queue: MTLCommandQueue, worn: @escaping () -> (Outfit?, Coat)) {
        self.asset = asset; self.renderer = renderer; self.queue = queue; self.worn = worn
        refresh()
    }
    /// Puts on what the living cat wears.
    func refresh() { let (o, c) = worn(); outfit = o; wear = o == nil ? .own(c) : .painted }
    var coat: Coat { if case .own(let c) = wear { c } else { .black } }

    var current: Clip { asset.actions[clip]! }
    var last: Int { current.frames - (current.loops ? 2 : 1) }
    var frame: Int { min(Int((time * Clip.fps).rounded(.down)), last) }

    func advance(_ dt: Float) {
        guard playing, !resting else { return }
        time += dt * speed
        if time >= Float(last + 1) / Clip.fps { time = 0 }
    }
    func step(_ n: Int) { show(frame: (frame + n + last + 1) % (last + 1)) }
    /// Stops on a frame. The small offset keeps rounding from showing the frame before it.
    func show(frame n: Int) { playing = false; time = (Float(n) + 0.01) / Clip.fps }
    func picture() -> CatFrame { asset.frame(current, at: time, heading: heading) }
}

struct MechanismView: View {
    @State var model: MechanismModel
    @State private var dragged: CGFloat = 0

    /// Points per cat unit, and where the paws stand, on a stage of this size.
    static func place(_ s: CGSize) -> (scale: CGFloat, root: CGPoint) { (min(s.width * 0.40, s.height * 0.40), CGPoint(x: s.width / 2, y: s.height * 0.665)) }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                turntable
                Stage(model: model).gesture(DragGesture(minimumDistance: 2).onChanged { v in
                    model.heading += Float(v.translation.width - dragged) * 0.012; dragged = v.translation.width
                }.onEnded { _ in dragged = 0 })
                VStack {
                    Spacer()
                    Text(tr("Тягніть кота, щоб повернути його.", "Drag the cat to turn it.")).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.55)).padding(.bottom, 22).allowsHitTesting(false)
                }
            }
            panel.frame(width: 372).background(Color(white: 0.935))
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 17) {
            section(tr("Кіт", "Cat")) {
                HStack(spacing: 6) {
                    if model.outfit != nil { Pill(tr("Ваш кіт", "Your cat"), on: model.wear == .painted, height: 30) { model.wear = .painted } }
                    Pill(tr("Чорний", "Black"), on: model.wear == .own(.black), height: 30) { model.wear = .own(.black) }
                    Pill(tr("Рудий", "Ginger"), on: model.wear == .own(.orange), height: 30) { model.wear = .own(.orange) }
                }
            }
            section(tr("Дії", "Actions")) {
                VStack(spacing: 11) {
                    ForEach(MechanismModel.groups.indices, id: \.self) { g in
                        Columns(MechanismModel.groups[g], spacing: 5) { c in Pill(MechanismModel.title(c), on: model.clip == c, height: 28) { model.clip = c; model.playing = true } }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 20) {
                directions
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 7) {
                        RoundIcon("chevron.left") { model.step(-1) }.accessibilityLabel(tr("Попередній кадр", "Previous frame"))
                        RoundIcon(model.playing ? "pause.fill" : "play.fill") { model.playing.toggle() }.accessibilityLabel(model.playing ? tr("Пауза", "Pause") : tr("Грати", "Play"))
                        RoundIcon("chevron.right") { model.step(1) }.accessibilityLabel(tr("Наступний кадр", "Next frame"))
                        Text("\(model.frame + 1) / \(model.last + 1)").font(.system(size: 13)).monospacedDigit().foregroundStyle(.black.opacity(0.55)).fixedSize()
                    }
                    slider
                    HStack(spacing: 6) { ForEach([Float(0.25), 0.5, 1], id: \.self) { s in Pill(s == 1 ? "1x" : s == 0.5 ? "0.5x" : "0.25x", on: model.speed == s, height: 30) { model.speed = s } } }
                }
            }
            Pill(tr("Показати кістки", "Show bones"), icon: "point.3.connected.trianglepath.dotted", on: model.bones) { model.bones.toggle() }
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 18)
    }

    private func section(_ title: String, @ViewBuilder _ body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.system(size: 13, weight: .bold)); body() }
    }

    private var turntable: some View {
        Canvas { g, size in
            let (u, c) = MechanismView.place(size), r = u * 1.03, k = CGFloat(Camera.sinP)
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * k, width: r * 2, height: r * 2 * k)), with: .color(.black.opacity(0.045)))
            for i in 0..<8 {
                let a = Double(i) * .pi / 4, p = CGPoint(x: c.x + sin(a) * r * 0.9, y: c.y + cos(a) * r * 0.9 * k)
                g.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 1.6, width: 8, height: 3.2)), with: .color(.black.opacity(0.18)))
            }
            let h = Double(model.heading), p = CGPoint(x: c.x + sin(h) * r * 0.9, y: c.y + cos(h) * r * 0.9 * k)
            g.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 4, width: 20, height: 8)), with: .color(.gold))
        }.accessibilityHidden(true)
    }

    private var slider: some View {
        GeometryReader { g in
            let w = g.size.width - 14, x = w * CGFloat(model.frame) / CGFloat(max(model.last, 1))
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.16)).frame(height: 4)
                Circle().fill(.black).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 14, height: 14).offset(x: x)
            }
            .frame(height: 16).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                model.show(frame: Int((min(max((v.location.x - 7) / w, 0), 1) * CGFloat(model.last)).rounded()))
            })
        }
        .frame(height: 16)
        .accessibilityElement().accessibilityLabel(tr("Кадр", "Frame")).accessibilityValue("\(model.frame + 1) / \(model.last + 1)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private var directions: some View {
        let icons = ["arrow.up.left", "arrow.up", "arrow.up.right", "arrow.left", "", "arrow.right", "arrow.down.left", "arrow.down", "arrow.down.right"]
        let names = [tr("Угору ліворуч", "Up left"), tr("Угору", "Up"), tr("Угору праворуч", "Up right"), tr("Ліворуч", "Left"), "", tr("Праворуч", "Right"), tr("Униз ліворуч", "Down left"), tr("Униз", "Down"), tr("Униз праворуч", "Down right")]
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 5), count: 3), spacing: 5) {
            ForEach(0..<9, id: \.self) { i in
                if i == 4 { Circle().fill(.black.opacity(0.2)).frame(width: 6, height: 6) }
                else {
                    let a = atan2(Float(i % 3 - 1), Float(i / 3 - 1))
                    RoundIcon(icons[i], on: abs(wrapAngle(model.heading - a)) < 0.2) { model.heading = a }.accessibilityLabel(names[i])
                }
            }
        }.frame(width: 114)
    }
}

private struct Stage: NSViewRepresentable {
    let model: MechanismModel

    final class Coordinator: NSObject, MTKViewDelegate {
        let model: MechanismModel
        var last: CFTimeInterval = 0
        init(_ m: MechanismModel) { model = m }
        func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {}
        func draw(in v: MTKView) {
            let now = CACurrentMediaTime(); model.advance(last == 0 ? 0 : Float(min(now - last, 0.1))); last = now
            guard v.bounds.width > 0, let d = v.currentDrawable, let c = model.queue.makeCommandBuffer() else { return }
            let s = v.drawableSize.width / v.bounds.width, (u, root) = MechanismView.place(v.bounds.size)
            model.renderer.encode(c, frame: model.picture(), view: CatView(scale: Float(u * s), root: V2(Float(root.x * s), Float(root.y * s)), coat: model.coat, showBones: model.bones, outfit: model.wear == .painted ? model.outfit : nil),
                                  target: d.texture, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
            c.present(d); c.commit()
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: model.renderer.device)
        v.colorPixelFormat = .bgra8Unorm; v.layer?.isOpaque = false; v.delegate = context.coordinator
        (v.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        v.setAccessibilityLabel(tr("Кіт", "The cat")); v.setAccessibilityRole(.image)
        return v
    }
    func updateNSView(_: MTKView, context _: Context) {}
}
