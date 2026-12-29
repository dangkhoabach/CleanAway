import AppKit
import CleanAwayCore
import SwiftUI
import UniformTypeIdentifiers

/// One row of Intel Software. A view of its own, with one shape for every
/// kind of row: a list builds all of its rows to number them unless it can
/// tell that each is a single view, and then only those in sight.
struct IntelSoftwareRow<Actions: View>: View {
    let row: IntelSoftwareModel.Row
    let group: IntelSoftwareModel.Group
    let isRunning: Bool
    let show: () -> Void
    @ViewBuilder let menu: Actions
    @Environment(\.locale) private var locale

    var body: some View {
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
                    Text(kind).badge(in: Theme.secondaryText).fixedSize()
                }
                caption.font(.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            .help(Text(verbatim: row.paths.joined(separator: "\n")))
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(IntelSoftwareTab.title(of: group)))
            Spacer(minLength: 8)
            Button("Show in Finder", action: show).controlSize(.small).fixedSize()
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

    private var isUnderApp: Bool { if case .thing(_, true) = row { true } else { false } }

    private var icon: Picture {
        switch row {
        case .thing(let things, _): things[0].picture
        case .app(let path, _, _): .app(path)
        }
    }

    private var kind: LocalizedStringKey { row.things.first?.role.title ?? "App" }

    // MARK: - What it says

    private var caption: Text {
        switch row {
        case .thing(let things, _): caption(things)
        case .app(_, let version, let parts): Self.joined([Text("Apple silicon, with \(parts) Intel parts"), version.map { Text(verbatim: $0) }])
        }
    }

    private static func joined(_ texts: [Text?]) -> Text {
        let texts = texts.compactMap { $0 }
        return texts.dropFirst().reduce(texts.first ?? Text(verbatim: "")) { $0 + Text(verbatim: " · ") + $1 }
    }

    private func caption(_ things: [IntelItem]) -> Text {
        let item = things[0]
        return Self.joined([
            kinds(of: things),
            item.role == .part || item.role == .engine ? item.owner.map { Text("Part of \(IntelSoftwareModel.name(of: $0))") } : nil,
            item.role == .installer ? place(of: item) : nil,
            reason(item),
            count(item),
            item.version.map { Text(verbatim: $0) },
            item.role == .installer ? nil : item.modified.map { Text($0, format: .dateTime.day().month().year()) },
            item.printers.isEmpty ? nil : Text("Printer \(item.printers.joined(separator: ", ")) uses it"),
            isRunning ? Text("Running now through Rosetta") : use(things),
        ])
    }

    /// "Audio Unit, VST3": what the plug-in is for.
    private func kinds(of things: [IntelItem]) -> Text? {
        let kinds = things.compactMap { if case .plugin(let kind) = $0.role { kind } else { nil } }
        guard let first = kinds.first else { return nil }
        return Set(kinds).subtracting([first]).sorted { $0.rawValue < $1.rawValue }
            .reduce(Text(first.title)) { $0 + Text(verbatim: ", ") + Text($1.title) }
    }

    private func place(of installer: IntelItem) -> Text {
        installer.path.contains("/Desktop/") ? Text("On the Desktop") : Text("In Downloads")
    }

    private func reason(_ item: IntelItem) -> Text? {
        if item.role == .engine, item.reason == .intelOnly { return Text("Runs Windows programs through Rosetta. Ask its maker.") }
        return switch item.reason {
        case .intelOnly: Text("Intel only")
        case .prefersIntel: Text("Has Apple silicon code, but asks to run as Intel")
        case .hasAppleSiliconTwin: Text("For Intel Macs: the same for Apple silicon lies beside it")
        case .legacyCode: Text("32-bit or PowerPC code, which macOS no longer runs")
        case .kernelExtension: Text("Intel only, and Rosetta doesn't run kernel extensions")
        case .neverLoaded: nil
        case .saysIntel: Text("The installer says it is for Intel.")
        case .startedIntel: Text("Has started Intel code that it unpacks when it runs")
        }
    }

    private func count(_ item: IntelItem) -> Text? {
        guard let count = item.count else { return nil }
        return switch item.role {
        case .libraries: Text("\(count) libraries for Intel, which an app for Apple silicon can't load")
        case _ where item.name == "Homebrew": Text("\(count) packages")
        case _ where count == 0: nil
        default: Text("\(count) binary modules to install again with it")
        }
    }

    private func use(_ things: [IntelItem]) -> Text? {
        let uses = things.compactMap(\.use)
        let launches = uses.reduce(0) { $0 + $1.launches }
        guard launches > 0 else { return nil }
        guard let last = uses.compactMap(\.last).max() else { return Text("Ran through Rosetta \(launches) times") }
        return Text("Ran through Rosetta \(launches) times, last on \(last.formatted(.dateTime.day().month().year().locale(locale)))")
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

    var title: LocalizedStringKey {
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

extension IntelItem.PluginKind {
    var title: LocalizedStringKey {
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
