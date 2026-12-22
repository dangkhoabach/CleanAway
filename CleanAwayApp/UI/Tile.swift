import CleanAwayCore
import SwiftUI

/// The colour of a tile and of the text on it.
struct TileColor {
    let fill: Color
    let text: Color

    static let teal = TileColor(fill: Theme.color(light: 0xB8EFE5, dark: 0x17524B), text: Theme.color(light: 0x073F38, dark: 0xE6FFFA))
    static let blue = TileColor(fill: Theme.color(light: 0xBFE3F7, dark: 0x1C4259), text: Theme.color(light: 0x0B3A55, dark: 0xE3F4FF))
    static let indigo = TileColor(fill: Theme.color(light: 0xCFD8FB, dark: 0x2F3B66), text: Theme.color(light: 0x1E2C6B, dark: 0xE9EDFF))
    static let purple = TileColor(fill: Theme.color(light: 0xE4D2F8, dark: 0x4A3560), text: Theme.color(light: 0x44205F, dark: 0xF6EBFF))
    static let amber = TileColor(fill: Theme.color(light: 0xFBE3B5, dark: 0x5A4420), text: Theme.color(light: 0x573A05, dark: 0xFFF3DC))
    static let slate = TileColor(fill: Theme.color(light: 0xDCE9E7, dark: 0x24383A), text: Theme.color(light: 0x1E3B38, dark: 0xDDEDEC))
    /// The items that share one tile.
    static let rest = TileColor(fill: Theme.color(light: 0xECF3F3, dark: 0x27302F), text: Theme.color(light: 0x3D4D4C, dark: 0xC8D0D0))
    /// What Junk Files can clean.
    static let ready = TileColor(fill: Theme.accent, text: Theme.onAccent)

    /// The colours of a folder's items, largest first, over and over.
    static let cycle: [TileColor] = [.teal, .blue, .indigo, .purple, .amber, .slate]
}

/// One tile of a map: a name and an amount, as much of them as its size has
/// room for. The whole tile is a button.
struct Tile: View {
    /// Between two tiles.
    static let gap: CGFloat = 8
    /// The smallest tile with room for a name and an amount.
    static let legible = CGSize(width: 112, height: 64)
    /// One with room for a longer name and the detail too.
    static let roomy = CGSize(width: 168, height: 100)

    let title: Text
    let systemImage: String
    let amount: String
    var detail: Text?
    let color: TileColor
    /// Where the layout puts it, half a gap around it included.
    let frame: CGRect
    var isSelected = false
    let action: () -> Void

    private var size: CGSize {
        // A sliver stays visible: it gives up less than the whole gap.
        CGSize(width: frame.width - min(Self.gap, frame.width / 2), height: frame.height - min(Self.gap, frame.height / 2))
    }
    private var isLarge: Bool { size.width >= 150 && size.height >= 110 }
    private var hasRoom: Bool { size.width >= Self.legible.width - Self.gap && size.height >= Self.legible.height - Self.gap }

    var body: some View {
        Button(action: action) {
            Group {
                if hasRoom { label } else { Color.clear }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .foregroundStyle(color.text)
        }
        .buttonStyle(TileButtonStyle(fill: color.fill, isSelected: isSelected, cornerRadius: min(15, min(size.width, size.height) / 3)))
        .help(Text("\(title), \(amount)"))
        .accessibilityLabel(title)
        .accessibilityValue(detail.map { Text(verbatim: amount + ", ") + $0 } ?? Text(verbatim: amount))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .position(x: frame.midX, y: frame.midY)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).frame(width: 16)
                title.lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
            }
            .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
            Text(verbatim: amount)
                .font(.system(size: isLarge ? 28 : 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail, size.height >= 92 {
                detail.font(.system(size: 12)).lineLimit(size.height >= 104 ? 2 : 1).minimumScaleFactor(0.9)
            }
        }
        .padding(.horizontal, isLarge ? 18 : 12)
        .padding(.vertical, isLarge ? 16 : 8)
    }
}

private struct TileButtonStyle: ButtonStyle {
    let fill: Color
    let isSelected: Bool
    let cornerRadius: CGFloat
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        configuration.label
            .background(fill, in: shape)
            .overlay(shape.fill(Theme.text.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0)))
            .overlay(shape.strokeBorder(Theme.accentText, lineWidth: isSelected ? 3 : 0))
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .onHover { isHovered = $0 }
    }
}
