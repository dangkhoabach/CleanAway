import Foundation

/// What macOS wrote down of the programs it ran through Rosetta: the
/// "Rosetta Software" of System Information, which `system_profiler
/// SPLegacySoftwareDataType -json` prints. Apple doesn't describe it, so an
/// entry that looks different is passed over, and no list is an empty one.
public struct RosettaHistory: Sendable {
    struct Entry: Equatable, Sendable {
        let path: String
        let launches: Int
        let last: Date?
        /// It ran through Rosetta for having code only for Intel. Without
        /// this, it may be a universal tool another program ran as Intel.
        let isIntelOnly: Bool
        /// The program macOS holds responsible for it.
        let starter: String
    }

    let entries: [Entry]

    public init(json: Data) {
        guard let all = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let list = all["SPLegacySoftwareDataType"] as? [[String: Any]]
        else {
            entries = []
            return
        }
        entries = list.compactMap { entry in
            func path(_ key: String) -> String? {
                ((entry[key] as? [String: Any])?["identity_path"] as? String).flatMap { $0.hasPrefix("/") ? $0 : nil }
            }
            guard let program = path("process_identity") else { return nil }
            return Entry(path: program, launches: entry["number_of_times_launched"] as? Int ?? 0,
                         last: (entry["previously_launched_date"] as? String).flatMap { try? Date($0, strategy: .iso8601) },
                         isIntelOnly: entry["reason"] as? String == "reason_x86_only", starter: path("responsible_identity") ?? "")
        }
    }
}
