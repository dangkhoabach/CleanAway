import AppKit
import CleanAwayCore
import UniformTypeIdentifiers

/// Writes the list of Intel Software to a file the user names, or copies it.
/// It holds paths of this Mac, so it goes nowhere else.
@MainActor
struct IntelReportExporter {
    enum Format {
        case csv, markdown

        var fileExtension: String { self == .csv ? "csv" : "md" }
    }

    let model: IntelSoftwareModel
    let words: IntelWords

    func save(_ format: Format) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .plainText]
        panel.nameFieldStringValue = "\(words("Intel Software")) \(Date().formatted(.iso8601.year().month().day())).\(format.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text(format).utf8).write(to: url, options: .atomic)
        } catch {
            CleanupViewModel.shared.statusMessage = words("Could not save \(url.lastPathComponent).")
        }
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(.markdown), forType: .string)
        CleanupViewModel.shared.statusMessage = words("Copied the list.")
    }

    func text(_ format: Format) -> String { format == .csv ? IntelReport.csv(lines) : IntelReport.markdown(document) }

    // MARK: - What is in it

    /// The same words on every Mac, for whoever puts several tables together.
    private var lines: [IntelReport.Line] {
        let words = IntelWords(locale: AppLocale.en.locale)
        return model.sections.flatMap { section in
            var app: IntelOutlook?
            return section.rows.flatMap { row -> [IntelReport.Line] in
                // An app for Apple silicon has no line of its own: what is
                // known of it stands with its parts.
                if case .app = row { app = row.outlook }
                var outlook = row.outlook
                if case .thing(_, true, _) = row { outlook = app }
                return row.things.map { item in
                    var notes = (outlook?.advice ?? []).map(words.advice)
                    if !item.printers.isEmpty { notes.append(words("Printer \(item.printers.joined(separator: ", ")) uses it")) }
                    if model.facts.running.contains(item.id) { notes.append(words("Running now through Rosetta")) }
                    if let count = words.count(item) { notes.append(count) }
                    return .init(item: item, isKept: section.group == .kept, lastOpened: model.facts.lastOpened[item.path],
                                 newerVersion: outlook?.advice.lazy.compactMap(\.version).first, note: notes.joined(separator: "; "))
                }
            }
        }
    }

    private var document: IntelReport.Document {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let version = "macOS \(system.majorVersion).\(system.minorVersion)" + (system.patchVersion > 0 ? ".\(system.patchVersion)" : "")
        let mac = [model.lookedAt.map(words.day), version, Self.chip].compactMap { $0 }.joined(separator: " · ")
        let count = model.needed == 1 ? words("thing on this Mac needs Rosetta") : words("things on this Mac need Rosetta")
        let introduction = [mac, "\(model.needed) \(count)", words.due(model.needed, isPast: model.isPast), words.rosetta(model.facts, isPast: model.isPast),
                            model.wasStopped ? words("Stopped before the look was finished.") : nil]
        return .init(
            title: words("Intel Software"), introduction: introduction.compactMap { $0 },
            columns: [words("Name"), words("Kind"), words("What is known"), words("Location")],
            sections: model.sections.map { section in
                .init(title: "\(words.title(of: section.group, isPast: model.isPast)) (\(section.count))", detail: words.detail(of: section.group),
                      rows: section.rows.map { row in
                          let known = [words.caption(row, facts: model.facts)] + (row.outlook?.advice ?? []).map(words.advice)
                          return [row.name, words.kind(row), known.joined(separator: " · "), row.paths.joined(separator: ", ")]
                      })
            },
            notesTitle: words("What this page doesn't look at"), notes: words.notLookedAt(model.facts)
        )
    }

    /// "Apple M3".
    private static var chip: String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var name = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
    }
}

private extension IntelAdvice {
    /// The newer version it speaks of.
    var version: String? {
        switch self {
        case .newerForAppleSilicon(let version), .newerInFeed(let version), .newerUnmarked(let version): version
        case .newestNeedsRosetta, .hasAppleSiliconBuild, .fromAppStore, .ended: nil
        }
    }
}
