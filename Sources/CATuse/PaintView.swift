import AppKit
import CatCore
import CatRender
import SwiftUI

struct PaintView: View {
    @State var model: PaintModel
    let canvas: PaintCanvas
    @State private var name = ""
    @State private var asking = false
    @FocusState private var naming: Bool

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                floor
                Canvas3D(canvas: canvas)
                VStack {
                    HStack(spacing: 8) {
                        Spacer()
                        RoundIcon("arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo).opacity(model.canUndo ? 1 : 0.4).help(tr("Скасувати (⌘Z)", "Undo (⌘Z)")).accessibilityLabel(tr("Скасувати", "Undo"))
                        RoundIcon("arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo).opacity(model.canRedo ? 1 : 0.4).help(tr("Повернути (⇧⌘Z)", "Redo (⇧⌘Z)")).accessibilityLabel(tr("Повернути", "Redo"))
                    }.padding(.top, 9).padding(.trailing, 16)
                    Spacer()
                    Text(tr("Малюйте просто по коту. Тягніть повз нього, щоб крутити; щипок або коліщатко змінює масштаб.", "Paint right on the cat. Drag beside it to turn it; pinch or use the wheel to zoom."))
                        .font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.55)).padding(.horizontal, 10).padding(.vertical, 3).background(Capsule().fill(Color.paper.opacity(0.88))).allowsHitTesting(false)
                    HStack(spacing: 8) { ForEach(PaintModel.Side.allCases, id: \.self) { s in Pill(s.title) { canvas.show(s) }.fixedSize() } }
                        .padding(.bottom, 18)
                }
            }
            panel.frame(width: 372).background(Color(white: 0.935))
        }
        .background(Color.paper).foregroundStyle(.black)
        .onAppear { name = model.coat.name }
        .onChange(of: model.coat.name) { _, n in name = n }
        .alert(tr("Видалити «\(model.coat.name)»?", "Delete “\(model.coat.name)”?"), isPresented: $asking) {
            Button(tr("Видалити", "Delete"), role: .destructive) { model.remove() }
            Button(tr("Залишити", "Keep"), role: .cancel) {}
        } message: { Text(tr("Розфарбування потрапить у Смітник, звідти його можна повернути.", "The coat goes to the Trash, and you can get it back from there.")) }
    }

    /// The turntable under the cat, seen from the same height.
    private var floor: some View {
        Canvas { g, size in
            let (k, root) = model.placement(size), s = CGFloat(sin(model.look.pitch)), r = CGFloat(k) * 0.62
            guard s > 0.02 else { return }
            let c = CGPoint(x: CGFloat(root.x), y: CGFloat(root.y))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * s, width: r * 2, height: r * 2 * s)), with: .color(.black.opacity(0.045)))
            for i in 0..<8 {
                let a = Double(i) * .pi / 4 + Double(model.look.heading), p = CGPoint(x: c.x + sin(a) * r * 0.9, y: c.y + cos(a) * r * 0.9 * s), d: CGFloat = i == 0 ? 8 : 4
                g.fill(Path(ellipseIn: CGRect(x: p.x - d, y: p.y - d * s, width: 2 * d, height: 2 * d * s)), with: .color(i == 0 ? .gold : .black.opacity(0.18)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 19) {
            gallery
            HStack(spacing: 8) {
                TextField(tr("Ім’я", "Name"), text: $name).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).focused($naming)
                    .padding(.horizontal, 13).frame(height: 32).background(Capsule().fill(.white))
                    .onSubmit { naming = false }.onChange(of: naming) { _, on in if !on { model.rename(name); name = model.coat.name } }
                RoundIcon("trash") { asking = true }.disabled(model.isNew).opacity(model.isNew ? 0.4 : 1).help(tr("Видалити", "Delete")).accessibilityLabel(tr("Видалити", "Delete"))
            }
            section(tr("Почати з", "Start from"), StartCoat.allCases.first { $0 == model.coat.pattern }?.title) {
                HStack(spacing: 5) {
                    ForEach(StartCoat.allCases, id: \.self) { p in
                        Button { model.use(p) } label: { portrait(PaintModel.key(p), 37.5, model.coat.pattern == p) }.buttonStyle(.plain).help(p.title).accessibilityLabel(p.title)
                    }
                }
            }
            section(tr("Фарби", "Paints"), model.color.name) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(31), spacing: 6.6), count: 9), spacing: 7) {
                    ForEach(FurColor.all) { c in swatch(Color(c.rgb), Color(c.rgb), model.color.id == c.id && model.tool == .brush, c.name) { model.color = c } }
                }
            }
            section(tr("Чим малювати", "Tools"), nil) {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Pill(tr("Пензель", "Brush"), icon: "paintbrush.pointed.fill", on: model.tool == .brush) { model.tool = .brush }
                        Pill(tr("Гумка", "Eraser"), icon: "eraser.fill", on: model.tool == .eraser) { model.tool = .eraser }
                        Pill(tr("Піпетка", "Picker"), icon: "eyedropper", on: model.tool == .dropper) { model.tool = .dropper }
                    }
                    HStack(spacing: 6) {
                        Pill(tr("Дзеркально", "Mirror"), icon: "arrow.left.and.right", on: model.mirror) { model.mirror.toggle() }.help(tr("Малювати одразу на обох боках (M)", "Paint both sides at once (M)"))
                        Pill(tr("М’який край", "Soft edge"), icon: "aqi.medium", on: model.soft) { model.soft.toggle() }
                    }
                    HStack(spacing: 10) {
                        Text(tr("Розмір", "Size")).font(.system(size: 13, weight: .medium))
                        size
                        Pill(tr("Залити все", "Fill all"), icon: "drop.fill") { model.fill() }.fixedSize().help(tr("Пофарбувати всього кота вибраною фарбою", "Paint the whole cat in this color"))
                    }
                }
            }
            section(tr("Очі", "Eyes"), EyeColor.named(model.coat.eyes).name) {
                HStack(spacing: 6.6) { ForEach(EyeColor.all) { e in swatch(Color(e.right), Color(e.left), model.coat.eyes == e.id, e.name, eye: true) { model.eyes(e) } } }
            }
            Spacer(minLength: 0)
            Text(tr("Усе зберігається саме, а кіт одразу одягає намальоване.", "Everything is saved by itself, and the cat wears it at once.")).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.5))
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 14)
    }

    private var gallery: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { model.startNew() } label: {
                        VStack(spacing: 3) { Image(systemName: "plus").font(.system(size: 17, weight: .bold)); Text(tr("Новий", "New")).font(.system(size: 11, weight: .medium)) }
                            .frame(width: 76, height: 76).background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.975))).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tr("Новий кіт", "New cat"))
                    ForEach(model.coats) { c in
                        Button { model.open(c.id) } label: { portrait(c.id, 76, model.coat.id == c.id) }.buttonStyle(.plain).help(c.name).accessibilityLabel(c.name).id(c.id)
                    }
                    if model.isNew { portrait(model.coat.id, 76, true).id(model.coat.id) }
                }.padding(2)
            }
            .onChange(of: model.coat.id) { _, id in withAnimation { r.scrollTo(id) } }
            .onAppear { r.scrollTo(model.coat.id) }
        }.frame(height: 80)
    }

    private func portrait(_ key: String, _ side: CGFloat, _ on: Bool) -> some View { PortraitTile(image: model.thumbs[key], side: side, on: on) }

    private func section(_ title: String, _ value: String?, @ViewBuilder _ body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 13, weight: .bold))
                Spacer()
                if let value { Text(value).font(.system(size: 12)).foregroundStyle(.black.opacity(0.55)) }
            }
            body()
        }
    }

    private func swatch(_ a: Color, _ b: Color, _ on: Bool, _ name: String, eye: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            ZStack {
                Circle().fill(LinearGradient(stops: [.init(color: a, location: 0.5), .init(color: b, location: 0.5)], startPoint: .leading, endPoint: .trailing))
                if eye { Circle().fill(Color(white: 0.04)).frame(width: 13, height: 13) }
                Circle().strokeBorder(.black.opacity(0.14), lineWidth: 1)
            }
            .frame(width: 26, height: 26).padding(2.5).overlay(Circle().strokeBorder(on ? Color.gold : .clear, lineWidth: 2.5).padding(-1)).contentShape(Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var size: some View {
        GeometryReader { g in
            let lo = log(PaintModel.radii.lowerBound), hi = log(PaintModel.radii.upperBound), t = CGFloat((log(model.radius) - lo) / (hi - lo))
            let d = 7 + 17 * t, w = g.size.width - 24
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.16)).frame(height: 4)
                Circle().fill(.black).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: d, height: d).frame(width: 24, height: 24).offset(x: w * t)
            }
            .frame(height: 32).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in model.radius = exp(lo + (hi - lo) * Float(min(max((v.location.x - 12) / w, 0), 1))) })
        }
        .frame(height: 32)
        .accessibilityElement().accessibilityLabel(tr("Розмір пензля", "Brush size")).accessibilityValue("\(Int(model.radius * 1000))")
        .accessibilityAdjustableAction { model.grow($0 == .increment ? 1.15 : 1 / 1.15) }
    }
}
