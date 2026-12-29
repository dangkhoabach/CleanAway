import Foundation
import Testing
@testable import CleanAwayCore

@Suite struct IntelReportTests {
    /// Reads a table as RFC 4180 has it, for want of a spreadsheet.
    private func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", isQuoted = false
        var scalars = Array(text.unicodeScalars)[...]
        while let next = scalars.popFirst() {
            switch next {
            case "\"" where isQuoted && scalars.first == "\"":
                scalars.removeFirst()
                field.unicodeScalars.append(next)
            case "\"": isQuoted.toggle()
            case "," where !isQuoted:
                row.append(field)
                field = ""
            case "\r" where !isQuoted && scalars.first == "\n":
                scalars.removeFirst()
                rows.append(row + [field])
                (row, field) = ([], "")
            default: field.unicodeScalars.append(next)
            }
        }
        #expect(!isQuoted && row.isEmpty && field.isEmpty)
        return rows
    }

    @Test func theTableReadsBackCellForCell() throws {
        let names = ["Kitebird", "Sketch, \"Pro\"", "Two\nlines", "Two\r\nlines", "Sổ tay của Tý", "\"", "a,b", " spaced ", "=1+1"]
        let day = Date(timeIntervalSince1970: 1_797_235_200)
        let lines = names.map { name in
            var item = IntelItem(path: "/Applications/\(name).app", name: name, role: .app, certainty: .stops, reason: .intelOnly, version: "4.2", modified: day)
            item.use = .init(launches: 21, last: day)
            return IntelReport.Line(item: item, isKept: name == "Kitebird", newerVersion: "5.0", note: "Said by \(name)")
        }
        let text = IntelReport.csv(lines)
        #expect(text.hasPrefix("\u{FEFF}certainty,"))
        let rows = parse(String(text.dropFirst()))
        #expect(rows.count == names.count + 1 && rows[0] == IntelReport.columns && rows.allSatisfy { $0.count == rows[0].count })
        func column(_ name: String) throws -> [String] {
            let index = try #require(rows[0].firstIndex(of: name))
            return rows.dropFirst().map { $0[index] }
        }
        #expect(try column("name") == names && column("path") == names.map { "/Applications/\($0).app" } && column("note") == names.map { "Said by \($0)" })
        #expect(try column("kept_for_now") == ["yes"] + Array(repeating: "no", count: names.count - 1))
        #expect(try Set(column("rosetta_launches")) == ["21"] && Set(column("last_rosetta_launch")) == ["2026-12-14T08:00:00Z"])
    }

    /// Whatever a line says, it says on what grounds.
    @Test func everyLineNamesWhatItRestsOn() throws {
        let reasons: [IntelItem.Reason] = [.intelOnly, .prefersIntel, .hasAppleSiliconTwin, .legacyCode, .kernelExtension, .neverLoaded, .saysIntel, .startedIntel]
        let rows = parse(String(IntelReport.csv(reasons.map {
            .init(item: IntelItem(path: "/a", name: "a", role: .plugin(.vst3), certainty: .check, reason: $0))
        }).dropFirst()))
        let index = try #require(rows[0].firstIndex(of: "based_on"))
        #expect(Set(rows.dropFirst().map { $0[index] }).count == reasons.count && rows.allSatisfy { !$0[index].isEmpty })
        #expect(rows[1][2] == "plug-in (vst3)" && rows[1][7].isEmpty)
    }

    @Test func aNameDoesNotChangeTheDocument() {
        let text = IntelReport.markdown(.init(
            title: "Intel Software", introduction: ["macOS 28 ends them."], columns: ["Name", "Location"],
            sections: [.init(title: "To check", detail: nil, rows: [["a|b <i>*x*", "/two\nlines"]])], notesTitle: "Not looked at", notes: ["Disk images."]
        ))
        #expect(text == """
        # Intel Software

        macOS 28 ends them.

        ## To check

        | Name | Location |
        | --- | --- |
        | a\\|b \\<i\\>\\*x\\* | /two lines |

        ## Not looked at

        Disk images.

        """)
    }
}
