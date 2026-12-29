import Foundation
import Testing
@testable import CleanAwayCore

/// The list of System Information, in its shape and with made-up programs.
enum SampleHistory {
    struct Row {
        let path: String, launches: Int, last: String, isIntelOnly: Bool, starter: String

        init(_ path: String, _ launches: Int, _ last: String, isIntelOnly: Bool, starter: String) {
            (self.path, self.launches, self.last, self.isIntelOnly, self.starter) = (path, launches, last, isIntelOnly, starter)
        }
    }

    static func json(_ rows: [Row]) throws -> Data {
        func identity(_ path: String) -> [String: Any] {
            ["identity_path": path, "identity_bundle_id": "<unknown>", "identity_team_id": "<unknown>", "identity_version": "1.0"]
        }
        return try JSONSerialization.data(withJSONObject: ["SPLegacySoftwareDataType": rows.map { row in
            var entry: [String: Any] = [
                "_name": (row.path as NSString).lastPathComponent, "number_of_times_launched": row.launches,
                "previously_launched_date": row.last, "process_identity": identity(row.path), "responsible_identity": identity(row.starter),
            ]
            if row.isIntelOnly { entry["reason"] = "reason_x86_only" }
            return entry
        }])
    }
}

@Suite struct RosettaHistoryTests {
    @Test func readsTheListOfSystemInformation() throws {
        let history = RosettaHistory(json: try SampleHistory.json([
            .init("/Applications/Kitebird.app/Contents/MacOS/Kitebird", 21, "2026-12-14T08:30:00Z", isIntelOnly: true, starter: "/Applications/Relay.app"),
            .init("/usr/bin/true", 8, "2026-12-28T10:00:00Z", isIntelOnly: false, starter: ""),
        ]))
        #expect(history.entries == [
            .init(path: "/Applications/Kitebird.app/Contents/MacOS/Kitebird", launches: 21, last: Date(timeIntervalSince1970: 1_797_237_000),
                  isIntelOnly: true, starter: "/Applications/Relay.app"),
            .init(path: "/usr/bin/true", launches: 8, last: Date(timeIntervalSince1970: 1_798_452_000), isIntelOnly: false, starter: ""),
        ])
    }

    /// Another version of macOS may write it differently, or not at all.
    @Test func whatItDoesNotKnowIsPassedOver() {
        for text in ["", "{", "[]", "{}", #"{"SPLegacySoftwareDataType": []}"#, #"{"SPLegacySoftwareDataType": {"a": 1}}"#,
                     #"{"SPLegacySoftwareDataType": [{"_name": "tool"}, {"process_identity": "tool"}, {"process_identity": {"identity_path": "<unknown>"}}]}"#] {
            #expect(RosettaHistory(json: Data(text.utf8)).entries.isEmpty, "\(text)")
        }
        let odd = #"{"SPLegacySoftwareDataType": [{"process_identity": {"identity_path": "/opt/tool"}, "number_of_times_launched": "9", "previously_launched_date": 5}]}"#
        #expect(RosettaHistory(json: Data(odd.utf8)).entries == [.init(path: "/opt/tool", launches: 0, last: nil, isIntelOnly: false, starter: "")])
    }
}
