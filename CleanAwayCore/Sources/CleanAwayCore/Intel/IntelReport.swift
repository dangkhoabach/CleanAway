import Foundation

/// The list of Intel Software as a file: CSV for a table, with the same
/// column names and words in every language, and Markdown to read and send.
public enum IntelReport {
    /// One thing found, with what is known beside the item itself.
    public struct Line: Sendable {
        let item: IntelItem
        let isKept: Bool
        let lastOpened: Date?
        let newerVersion: String?
        let note: String

        public init(item: IntelItem, isKept: Bool = false, lastOpened: Date? = nil, newerVersion: String? = nil, note: String = "") {
            self.item = item
            self.isKept = isKept
            self.lastOpened = lastOpened
            self.newerVersion = newerVersion
            self.note = note
        }
    }

    // MARK: - CSV

    static let columns = ["certainty", "kept_for_now", "kind", "name", "part_of", "path", "version", "file_date", "architectures", "last_used",
                          "rosetta_launches", "last_rosetta_launch", "newer_version", "based_on", "note"]

    /// Lines end as RFC 4180 has it. The mark at the start tells Excel that
    /// the text is UTF-8.
    public static func csv(_ lines: [Line]) -> String {
        let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        let rows = lines.map { line -> [String] in
            let item = line.item, last = [line.lastOpened, item.use?.last].compactMap { $0 }.max()
            return [
                word(item.certainty), line.isKept ? "yes" : "no", word(item.role), item.name, item.owner ?? "", item.path, item.version ?? "",
                item.modified?.formatted(day) ?? "", architectures(item), last?.formatted(day) ?? "", item.use.map { String($0.launches) } ?? "",
                item.use?.last?.formatted(.iso8601) ?? "", line.newerVersion ?? "", basis(item), line.note,
            ]
        }
        return "\u{FEFF}" + ([columns] + rows).map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func field(_ text: String) -> String {
        // By scalar: a line break and the one before it are one character.
        text.unicodeScalars.contains { [",", "\"", "\r", "\n"].contains($0) } ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    private static func word(_ certainty: IntelItem.Certainty) -> String {
        switch certainty {
        case .stops: "stops"
        case .needsRosettaToLoad: "needs Rosetta to load"
        case .mayKeepWorking: "may keep working"
        case .check: "to check"
        case .noLongerOfUse: "no longer of use"
        }
    }

    private static func word(_ role: IntelItem.Role) -> String {
        switch role {
        case .app, .starter: "app"
        case .game: "game"
        case .part: "helper"
        case .plugin(let kind): "plug-in (\(kind.rawValue))"
        case .printer: "printer"
        case .scanner: "scanner"
        case .backgroundItem: "background item"
        case .tool: "command-line tool"
        case .runtime: "runtime"
        case .engine: "Windows engine"
        case .kernelExtension: "kernel extension"
        case .libraries: "libraries"
        case .installer: "installer"
        }
    }

    /// Those of the code that was found.
    private static func architectures(_ item: IntelItem) -> String {
        switch item.reason {
        case .intelOnly, .hasAppleSiliconTwin, .kernelExtension, .neverLoaded, .saysIntel, .startedIntel: "x86_64"
        case .prefersIntel: "x86_64 arm64"
        case .legacyCode: "i386 or ppc"
        }
    }

    /// Every line says what it rests on.
    private static func basis(_ item: IntelItem) -> String {
        switch item.reason {
        case .intelOnly: "the header of the file: code for x86_64 only"
        case .prefersIntel: "LSArchitecturePriority in Info.plist asks for x86_64 first"
        case .hasAppleSiliconTwin: "the header of the file, and the same file for arm64 beside it"
        case .legacyCode: "the header of the file: code for i386 or ppc only"
        case .kernelExtension: "the header of the file; Rosetta doesn't run kernel extensions"
        case .neverLoaded: "the headers of the files; an arm64 app can't load them"
        case .saysIntel: "hostArchitectures in the package"
        case .startedIntel: "Rosetta Software in System Information"
        }
    }

    // MARK: - Markdown

    /// All text, in the language of the reader.
    public struct Document: Sendable {
        public struct Section: Sendable {
            let title: String
            let detail: String?
            /// As many cells in each as there are columns.
            let rows: [[String]]

            public init(title: String, detail: String?, rows: [[String]]) {
                self.title = title
                self.detail = detail
                self.rows = rows
            }
        }

        let title: String
        let introduction: [String]
        let columns: [String]
        let sections: [Section]
        let notesTitle: String
        let notes: [String]

        public init(title: String, introduction: [String], columns: [String], sections: [Section], notesTitle: String, notes: [String]) {
            self.title = title
            self.introduction = introduction
            self.columns = columns
            self.sections = sections
            self.notesTitle = notesTitle
            self.notes = notes
        }
    }

    public static func markdown(_ document: Document) -> String {
        func row(_ cells: [String]) -> String { "| " + cells.map(escaped).joined(separator: " | ") + " |" }
        var blocks = ["# " + escaped(document.title)] + document.introduction.map(escaped)
        for section in document.sections {
            blocks.append("## " + escaped(section.title))
            if let detail = section.detail { blocks.append(escaped(detail)) }
            blocks.append(([row(document.columns), "|" + String(repeating: " --- |", count: document.columns.count)] + section.rows.map(row)).joined(separator: "\n"))
        }
        blocks.append("## " + escaped(document.notesTitle))
        return (blocks + document.notes.map(escaped)).joined(separator: "\n\n") + "\n"
    }

    /// A name shows as it is written, on one line, and changes nothing
    /// around it.
    private static func escaped(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").reduce(into: "") { result, character in
            if "\\`*_<>[]|#~".contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}
