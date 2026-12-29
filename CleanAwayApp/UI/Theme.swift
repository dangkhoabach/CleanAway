import AppKit
import SwiftUI

/// CleanAway's colours, light and dark, taken from the teal of its icon.
/// Text on each of them has a contrast of 4.5:1 or more.
enum Theme {
    static let windowColor = nsColor(light: 0xF8FBFB, dark: 0x121717)
    static let window = Color(nsColor: windowColor)
    static let sidebar = color(light: 0xEEF4F4, dark: 0x171F1E)
    static let card = color(light: 0xFFFFFF, dark: 0x1C2423)
    static let line = color(light: 0xDEE8E7, dark: 0x2C3535)

    static let text = color(light: 0x162221, dark: 0xF3F4F6)
    static let secondaryText = color(light: 0x5A6C6B, dark: 0x9CABAA)
    static let tertiaryText = color(light: 0x667776, dark: 0x869594)

    /// The icon's teal, under `onAccent` text only.
    static let accent = color(light: 0x2DD4BF, dark: 0x5EEAD4)
    static let onAccent = color(light: 0x032622, dark: 0x032622)
    /// The accent as text, links and outlines.
    static let accentText = color(light: 0x0B665D, dark: 0x5EEAD4)
    /// Behind what is selected.
    static let selection = color(light: 0xD0F2EC, dark: 0x21403C)

    static let warning = color(light: 0x8A4B00, dark: 0xFFC46B)
    static let danger = color(light: 0xB3261E, dark: 0xFF9A91)
    static let good = color(light: 0x0B6B45, dark: 0x4ADE80)
    static let info = color(light: 0x0B4F78, dark: 0x9AD6F5)

    static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: nsColor(light: light, dark: dark))
    }

    private static func nsColor(light: UInt32, dark: UInt32) -> NSColor {
        func make(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let lightColor = make(light), darkColor = make(dark)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor }
    }
}

extension View {
    /// The theme for everything in a window or panel: groups are cards, and
    /// lists and forms show the window's colour behind them. Checkboxes,
    /// switches and segments take the asset catalog's AccentColor, a teal
    /// dark enough for the white macOS writes on it. The colour of the text
    /// is not set here: macOS would fill buttons and pop-up menus with it.
    func themed() -> some View {
        groupBoxStyle(CardGroupBoxStyle())
            .scrollContentBackground(.hidden)
    }

    func card() -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line))
    }

    /// A button beside the main one.
    @ViewBuilder
    func sideButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).buttonBorderShape(.capsule)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// The selection of a list row, in place of the one macOS draws: that
    /// one is as strong as the accent, and the row's own colours can't be
    /// read on it.
    func selectionBackground(_ isSelected: Bool) -> some View {
        background(SystemSelectionRemover())
            .listRowBackground(isSelected ? RoundedRectangle(cornerRadius: 10).fill(Theme.selection).padding(.horizontal, 10) : nil)
    }

    /// A button that reads as a link.
    func linkButton() -> some View { buttonStyle(LinkButtonStyle()) }

    /// A small word beside a name: "Check first", "Permanent".
    func badge(in color: Color) -> some View {
        font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

/// The one main button of a page: Liquid Glass from macOS 26, the prominent
/// button before it. Written dark on the accent, where macOS would write in
/// white.
struct MainButton: View {
    let title: LocalizedStringKey
    var systemImage: String?
    /// As wide as it can be, in the menu bar panel.
    var fillsWidth = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    /// macOS takes the accent away behind another window, and what is
    /// written on the accent can't be read on the grey left.
    @Environment(\.controlActiveState) private var activeState

    init(_ title: LocalizedStringKey, systemImage: String? = nil, fillsWidth: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.fillsWidth = fillsWidth
        self.action = action
    }

    var body: some View {
        if #available(macOS 26, *) {
            button.buttonStyle(.glassProminent).tint(Theme.accent).buttonBorderShape(.capsule)
        } else {
            button.buttonStyle(.borderedProminent).tint(Theme.accent)
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
                Text(title)
            }
            .fontWeight(.semibold)
            .foregroundStyle(!isEnabled ? Theme.secondaryText : activeState == .inactive ? Theme.text : Theme.onAccent)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
        }
    }
}

/// Every `GroupBox` of the pages is drawn as a card.
struct CardGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.content
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }
}

/// A link in the accent: macOS writes its own in blue.
private struct LinkButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.accentText)
            .underline(isHovered)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

/// Something in the title bar without the glass macOS 26 puts behind buttons.
struct PlainToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: placement) { content }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { content }
        }
    }
}

/// Pushes the buttons after it to the right end of the title bar.
struct ToolbarGap: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        } else {
            ToolbarItem(placement: .primaryAction) { Spacer() }
        }
    }
}

/// Turns off the selection macOS draws in the list the view is a row of.
/// The list still selects, by mouse and by keyboard.
private struct SystemSelectionRemover: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // Not in the list yet when it is made.
        DispatchQueue.main.async {
            var parent = view.superview
            while let current = parent, !(current is NSTableView) { parent = current.superview }
            (parent as? NSTableView)?.selectionHighlightStyle = .none
        }
    }
}
