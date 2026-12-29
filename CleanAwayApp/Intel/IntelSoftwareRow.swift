import AppKit
import CleanAwayCore
import SwiftUI
import UniformTypeIdentifiers

/// One row of Intel Software. A view of its own, with one shape for every
/// kind of row: a list builds all of its rows to number them unless it can
/// tell that each is a single view, and then only those in sight.
struct IntelSoftwareRow<Actions: View>: View {
    let row: IntelSoftwareModel.Row
    /// What VoiceOver says of how sure it is.
    let certainty: String
    let facts: IntelSoftwareModel.Facts
    let button: LocalizedStringKey
    let press: () -> Void
    @ViewBuilder let menu: Actions
    @Environment(\.locale) private var locale

    var body: some View {
        let words = IntelWords(locale: locale)
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch icon {
                case .app(let path): AppIcon(path: path)
                case .symbol(let name): Image(systemName: name).font(.system(size: 16)).foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: row.name).fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: words.kind(row)).badge(in: Theme.secondaryText).fixedSize()
                }
                Group {
                    Text(verbatim: words.caption(row, facts: facts)).foregroundStyle(Theme.secondaryText)
                    ForEach(row.outlook?.advice ?? [], id: \.self) { advice in
                        Text(verbatim: words.advice(advice)).foregroundStyle(advice.isWarning ? Theme.warning : Theme.info)
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            .help(Text(verbatim: row.paths.joined(separator: "\n")))
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(verbatim: certainty))
            Spacer(minLength: 8)
            Button(button, action: press).controlSize(.small).fixedSize()
            Menu {
                menu
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text("More about \(row.name)"))
        }
        .padding(.vertical, 4)
        .padding(.leading, isUnderApp ? 38 : 0)
    }

    private var isUnderApp: Bool { if case .thing(_, true, _) = row { true } else { false } }

    private var icon: Picture {
        switch row {
        case .thing(let things, _, _): things[0].picture
        case .app(let path, _, _, _): .app(path)
        }
    }

}

/// The icon of an app, read off the main thread: macOS can take tens of
/// milliseconds for one it hasn't shown before.
private struct AppIcon: View {
    let path: String
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSImage()).resizable().task(id: path) { image = await Self.read(path).image }
    }

    private struct Read: @unchecked Sendable { let image: NSImage }

    /// One after the other, and not on the threads the scan shares.
    private static let queue = DispatchQueue(label: "com.dangkhoabach.cleanaway.intel-icons", qos: .userInitiated)

    private static func read(_ path: String) async -> Read {
        await withCheckedContinuation { continuation in
            queue.async {
                // Asking for the icon of an app registers it with macOS,
                // which the made-up apps of the tests must not be.
                let image = AppDatabaseLocation.isTestHost ? NSWorkspace.shared.icon(for: .applicationBundle) : NSWorkspace.shared.icon(forFile: path)
                // Drawn once here, so that the page finds it ready.
                var size = NSRect(x: 0, y: 0, width: 56, height: 56)
                _ = image.cgImage(forProposedRect: &size, context: nil, hints: nil)
                continuation.resume(returning: Read(image: image))
            }
        }
    }
}

// MARK: - Names

private enum Picture {
    case app(String), symbol(String)
}

private extension IntelItem {
    /// Only apps of their own show their icon. Asking for that of an app
    /// inside another, or of a plug-in, would register it with macOS.
    var picture: Picture {
        switch role {
        case .app, .game, .libraries, .starter: .app(path)
        default: .symbol(role.symbol)
        }
    }
}

extension IntelItem.Role {
    fileprivate var symbol: String {
        switch self {
        case .plugin(let kind):
            switch kind {
            case .audioUnit, .vst, .vst3, .aax, .clap, .mas, .audioDriver: "waveform"
            case .ofx, .adobe, .colorPicker, .screenSaver: "photo"
            case .quickLook, .spotlight: "doc.text.magnifyingglass"
            case .preferencePane: "gearshape"
            case .inputMethod: "keyboard"
            case .camera: "video"
            }
        case .printer: "printer"
        case .scanner: "scanner"
        case .backgroundItem: "gearshape.2"
        case .tool, .runtime: "terminal"
        case .engine: "macwindow"
        case .kernelExtension: "puzzlepiece.extension"
        case .installer: "shippingbox"
        case .app, .game, .part, .libraries, .starter: "puzzlepiece"
        }
    }

    var title: String.LocalizationValue {
        switch self {
        case .app, .starter: "App"
        case .game: "Game"
        case .part: "Helper"
        case .plugin: "Plug-in"
        case .printer: "Printer"
        case .scanner: "Scanner"
        case .backgroundItem: "Background item"
        case .tool: "Command-line tool"
        case .runtime: "Runtime"
        case .engine: "Windows engine"
        case .kernelExtension: "Kernel extension"
        case .libraries: "Libraries"
        case .installer: "Installer"
        }
    }
}

private extension IntelAdvice {
    var isWarning: Bool {
        switch self {
        case .newestNeedsRosetta, .ended: true
        default: false
        }
    }
}

extension IntelItem.PluginKind {
    var title: String.LocalizationValue {
        switch self {
        case .audioUnit: "Audio Unit"
        case .vst: "VST"
        case .vst3: "VST3"
        case .aax: "AAX"
        case .clap: "CLAP"
        case .mas: "MAS"
        case .audioDriver: "Audio driver"
        case .ofx: "OpenFX"
        case .adobe: "For Adobe apps"
        case .quickLook: "Quick Look"
        case .spotlight: "Spotlight"
        case .screenSaver: "Screen saver"
        case .preferencePane: "Settings pane"
        case .colorPicker: "Color picker"
        case .inputMethod: "Input method"
        case .camera: "Camera"
        }
    }
}
