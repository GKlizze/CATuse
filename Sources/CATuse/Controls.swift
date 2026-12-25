import SwiftUI

extension Color {
    static let gold = Color(red: 0.898, green: 0.659, blue: 0.180)
    static let paper = Color(red: 0.902, green: 0.902, blue: 0.902)
    init(_ c: SIMD3<Float>) { self.init(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }
}

/// The buttons of every tab.
struct Pill: View {
    let title: String, icon: String?, on: Bool, height: CGFloat, action: () -> Void
    init(_ title: String, icon: String? = nil, on: Bool = false, height: CGFloat = 32, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.on = on; self.height = height; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                // room for the bold text, so that nothing moves when it is chosen
                ZStack { Text(title).font(.system(size: 13, weight: .bold)).hidden(); Text(title).font(.system(size: 13, weight: on ? .bold : .medium)) }.lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 11).frame(minWidth: 0, maxWidth: .infinity).frame(height: height)
            .background(Capsule().fill(on ? Color.gold : Color(white: 0.965))).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct RoundIcon: View {
    let icon: String, on: Bool, action: () -> Void
    init(_ icon: String, on: Bool = false, action: @escaping () -> Void) { self.icon = icon; self.on = on; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).frame(width: 34, height: 34)
                .background(Circle().fill(on ? Color.gold : Color(white: 0.965))).contentShape(Circle())
        }.buttonStyle(.plain)
    }
}

/// Buttons in even columns; those of an unfinished last row share its whole width.
struct Columns<Item: Hashable, Cell: View>: View {
    let items: [Item], count: Int, spacing: CGFloat
    @ViewBuilder let cell: (Item) -> Cell
    init(_ items: [Item], _ count: Int = 3, spacing: CGFloat = 6, @ViewBuilder cell: @escaping (Item) -> Cell) { self.items = items; self.count = count; self.spacing = spacing; self.cell = cell }
    var body: some View {
        VStack(spacing: spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: count)), id: \.self) { r in
                HStack(spacing: spacing) { ForEach(items[r..<min(r + count, items.count)], id: \.self) { cell($0).frame(minWidth: 0, maxWidth: .infinity) } }
            }
        }
    }
}

/// A cat to choose, on a tile.
struct PortraitTile: View {
    let image: NSImage?, side: CGFloat, on: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.24)
        ZStack {
            shape.fill(Color(white: 0.86))
            if let image { Image(nsImage: image).resizable().interpolation(.high).frame(width: side, height: side) }
        }
        .frame(width: side, height: side).clipShape(shape)
        .overlay(shape.strokeBorder(on ? Color.gold : .clear, lineWidth: side > 50 ? 3 : 2.5)).contentShape(Rectangle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
