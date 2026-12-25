import AppKit
import CatCore
import CatRender
import SwiftUI

extension ThingKind {
    var title: String {
        switch self {
        case .ball: tr("Клубок", "Yarn"); case .mouse: tr("Заводна мишка", "Toy mouse"); case .bowl: tr("Миска", "Bowl")
        case .box: tr("Коробка", "Box"); case .post: tr("Дряпка", "Scratching post"); case .plant: tr("Вазон", "Plant")
        }
    }
}

/// What the settings tab reads and does. The values live in `Settings`; every change goes through the program, which acts on it at once.
@Observable final class SettingsModel {
    struct Cat: Identifiable { let id: String, name: String, painted: Bool }
    @ObservationIgnored weak var app: AppDelegate?
    @ObservationIgnored var portraits: Portraits?
    private(set) var pictures: [String: NSImage] = [:]
    private(set) var cats: [Cat] = []
    private var beat = 0

    /// Something changed, here or in the menu.
    func touch() { beat += 1; cats = [Cat(id: "black", name: tr("Чорний", "Black"), painted: false), Cat(id: "orange", name: tr("Рудий", "Ginger"), painted: false)] + (app?.wardrobe?.store.coats ?? []).map { Cat(id: $0.id, name: $0.name, painted: true) } }
    /// Called when the tab opens: the painted cats may look different by now.
    func load() {
        touch()
        guard let portraits, let app, let w = app.wardrobe else { return }
        pictures["black"] = portraits.picture(.black); pictures["orange"] = portraits.picture(.orange)
        for c in w.store.coats { if let px = w.store.pixels(c.id), let t = Painter.texture(px, w.queue) { pictures[c.id] = portraits.picture(t, c.eyes) } }
    }

    func value<T>(_ k: KeyPath<Settings, T>) -> T { _ = beat; return app![keyPath: \.settings][keyPath: k] }
    func set<T>(_ k: ReferenceWritableKeyPath<Settings, T>, _ v: T) { app?.change { $0[keyPath: k] = v } }
    func bind(_ k: ReferenceWritableKeyPath<Settings, Bool>) -> Binding<Bool> { Binding { self.value(k) } set: { self.set(k, $0) } }
    var worn: String { _ = beat; return app?.wardrobe?.worn ?? (app?.settings.coat == .orange ? "orange" : "black") }
    func has(_ t: ThingKind) -> Bool { _ = beat; return app?.overlay?.has(t) ?? app?.settings.things?.contains { $0.kind == t } ?? true }
    var login: Binding<Bool> { Binding { _ = self.beat; return self.app?.startsAtLogin ?? false } set: { self.app?.startAtLogin($0) } }
}

struct SettingsView: View {
    let model: SettingsModel
    @State private var listening = false

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) { life; looks; things }
                VStack(spacing: 14) { sounds; program; language; about }
            }
            .padding(.horizontal, 22).padding(.top, 58).padding(.bottom, 22)
        }
        .scrollIndicators(.never)
        .task {
            while !Task.isCancelled {
                listening = await Task.detached { Microphone.isOpen }.value
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: cards

    private var life: some View {
        card(tr("Кіт", "Cat")) {
            row(tr("Кіт на екрані", "Cat on the screen"), nil, model.bind(\.enabled))
            HStack(spacing: 8) {
                choice(tr("Живе своїм життям", "Lives its own life"), tr("Гуляє, грається, їсть і спить, а за курсором біжить, коли схоче.", "Walks, plays, eats and sleeps, and chases the pointer when it feels like it."), "pawprint.fill", model.value(\.alive)) { model.app?.live(true) }
                choice(tr("Замість курсора", "Instead of the pointer"), tr("Бігає за мишею і б’є лапою, коли ви клацаєте.", "Runs with the mouse and swats whenever you click."), "cursorarrow", !model.value(\.alive)) { model.app?.live(false) }
            }
            if model.value(\.enabled), model.value(\.alive), let o = model.app?.overlay {
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in Text(tr("Зараз \(o.doing)", "Right now: \(o.doing)")).font(.system(size: 12)).foregroundStyle(.black.opacity(0.55)) }
                    Spacer()
                    soft(tr("Покликати кота", "Call the cat"), false) { model.app?.callCat() }.fixedSize()
                }
            }
        }
    }

    private var looks: some View {
        card(tr("Вигляд", "Looks")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.cats) { c in
                        Button { model.app?.wear(c.id) } label: { PortraitTile(image: model.pictures[c.id], side: 64, on: model.worn == c.id) }.buttonStyle(.plain).help(c.name).accessibilityLabel(c.name)
                    }
                    Button { model.app?.openWindow(.editor) } label: {
                        VStack(spacing: 3) { Image(systemName: "paintbrush.pointed.fill").font(.system(size: 15, weight: .bold)); Text(tr("Малювати", "Paint")).font(.system(size: 10.5, weight: .medium)) }
                            .frame(width: 64, height: 64).background(RoundedRectangle(cornerRadius: 15).fill(Color(white: 0.90))).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tr("Розфарбувати кота", "Paint the cat"))
                }.padding(1)
            }.frame(height: 66)
            label(tr("Розмір", "Size")) {
                HStack(spacing: 6) { ForEach(Settings.sizes, id: \.points) { s in soft(s.title, model.value(\.size) == s.points) { model.set(\.size, s.points) } } }
            }
        }
    }

    private var things: some View {
        card(tr("Речі", "Things")) {
            Columns(ThingKind.allCases) { t in soft(t.title, model.has(t)) { model.app?.toggleThing(t) } }
            HStack {
                Text(tr("Їх можна перетягувати й кидати просто на екрані.", "Drag and throw them right on the screen.")).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.5))
                Spacer()
                soft(tr("Розставити", "Tidy up"), false) { model.app?.setOut() }.fixedSize()
            }
        }
        .disabled(!model.value(\.alive)).opacity(model.value(\.alive) ? 1 : 0.45)
    }

    private var sounds: some View {
        card(tr("Звуки", "Sounds")) {
            HStack(spacing: 6) { ForEach(Settings.volumes.indices, id: \.self) { k in soft(Settings.volumes[k].title, model.value(\.sound) == k) { model.app?.setSound(k) } } }
            row(tr("Мовчати, коли ввімкнено мікрофон", "Silent while the microphone is on"), model.value(\.hushed) && model.value(\.sound) > 0 && listening ? tr("Зараз мовчить: мікрофон увімкнено.", "Silent right now: the microphone is on.") : tr("Щоб не заважати під час дзвінків.", "So that it never disturbs a call."), model.bind(\.hushed))
        }
    }

    private var program: some View {
        card(tr("Програма", "App")) {
            row(tr("Показувати навантаження процесора", "Show when the processor is busy"), tr("Поки Мак важко працює, кіт сидить і чекає.", "While the Mac works hard, the cat sits and waits."), model.bind(\.showLoading))
            row(tr("Завжди показувати крапку вказівника", "Always show the dot of the pointer"), tr("Лише коли кіт замість курсора.", "Only when the cat is the pointer."), model.bind(\.alwaysShowDot))
            row(tr("Запускати під час входу", "Open at login"), nil, model.login)
        }
    }

    private var language: some View {
        card(tr("Мова", "Language")) {
            HStack(spacing: 6) { ForEach(Tongue.Language.allCases, id: \.self) { l in soft(l.title, Tongue.shared.language == l) { model.app?.speak(l) } } }
        }
    }

    private var about: some View {
        HStack {
            Text("CATuse \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.5))
            Spacer()
            Link("GitHub", destination: URL(string: "https://github.com/GKlizze/CATuse")!).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.black.opacity(0.6)).pointerStyleLink()
        }.padding(.horizontal, 16)
    }

    // MARK: parts

    private func card(_ title: String, @ViewBuilder _ body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 13) { Text(title).font(.system(size: 14, weight: .bold)); body() }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 20).fill(Color(white: 0.965)))
    }
    private func label(_ title: String, @ViewBuilder _ body: () -> some View) -> some View {
        HStack(spacing: 14) { Text(title).font(.system(size: 13, weight: .medium)); body() }
    }
    private func row(_ title: String, _ note: String?, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if let note { Text(note).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.5)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            Knob(on: on, title: title)
        }
    }
    /// A pill for a light card.
    private func soft(_ title: String, _ on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            ZStack { Text(title).font(.system(size: 13, weight: .bold)).hidden(); Text(title).font(.system(size: 13, weight: on ? .bold : .medium)) }.lineLimit(1).fixedSize()
                .padding(.horizontal, 11).frame(minWidth: 0, maxWidth: .infinity).frame(height: 31).background(Capsule().fill(on ? Color.gold : Color(white: 0.90))).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func choice(_ title: String, _ note: String, _ icon: String, _ on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(height: 19)
                Text(title).font(.system(size: 13, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(note).font(.system(size: 11.5)).foregroundStyle(.black.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading).padding(12).frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 15).fill(on ? Color.gold.opacity(0.30) : Color(white: 0.90)))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(on ? Color.gold : .clear, lineWidth: 2.5)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A switch in the colours of the cat.
private struct Knob: View {
    @Binding var on: Bool
    let title: String
    var body: some View {
        Button { on.toggle() } label: {
            Capsule().fill(on ? Color.gold : Color(white: 0.80)).frame(width: 40, height: 24)
                .overlay(Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1).padding(2.5).frame(width: 24).offset(x: on ? 8 : -8)).contentShape(Capsule())
                .animation(.easeOut(duration: 0.14), value: on)
        }.buttonStyle(.plain).accessibilityRepresentation { Toggle(title, isOn: $on) }
    }
}

private extension View {
    @ViewBuilder func pointerStyleLink() -> some View { if #available(macOS 15, *) { pointerStyle(.link) } else { self } }
}
