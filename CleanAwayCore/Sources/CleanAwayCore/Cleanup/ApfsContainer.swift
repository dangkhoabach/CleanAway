import Foundation

/// The APFS container the startup disk is in: every volume in it takes from
/// the same free space, and most of them have no folder to look into.
public struct ApfsContainer: Sendable, Equatable {
    public struct Volume: Sendable, Equatable {
        /// As `diskutil` names it, such as `disk3s1`.
        public let device: String
        /// What macOS uses it for: `VM`, `Preboot`, …; empty for a volume
        /// somebody added.
        public let roles: [String]
        public let bytes: Int64
    }

    public let capacity: Int64
    public let free: Int64
    public let volumes: [Volume]

    public var used: Int64 { max(0, capacity - free) }

    /// - Parameters:
    ///   - plist: what `diskutil apfs list -plist` prints.
    ///   - device: a volume, or a snapshot of one, in the container wanted:
    ///     `/dev/disk3s3s1`, as `statfs` gives it for `/`.
    public init?(plist: Data, holding device: String) {
        guard let disk = Self.disk(of: device),
              let list = try? PropertyListDecoder().decode(List.self, from: plist),
              let found = list.Containers.first(where: { $0.ContainerReference == disk })
        else { return nil }
        capacity = found.CapacityCeiling
        free = found.CapacityFree
        volumes = found.Volumes.map { Volume(device: $0.DeviceIdentifier, roles: $0.Roles ?? [], bytes: $0.CapacityInUse) }
    }

    /// The volume mounted from `device`, or from a snapshot of it.
    public func volume(of device: String) -> Volume? {
        let name = device.split(separator: "/").last.map(String.init) ?? device
        return volumes.first { name == $0.device || name.hasPrefix($0.device + "s") }
    }

    /// `disk3` of `/dev/disk3s3s1`.
    private static func disk(of device: String) -> String? {
        guard let name = device.split(separator: "/").last, name.hasPrefix("disk") else { return nil }
        let number = name.dropFirst(4).prefix(while: \.isNumber)
        return number.isEmpty ? nil : "disk" + number
    }

    private struct List: Decodable {
        struct Container: Decodable {
            struct Volume: Decodable {
                let DeviceIdentifier: String
                let Roles: [String]?
                let CapacityInUse: Int64
            }
            let ContainerReference: String
            let CapacityCeiling: Int64
            let CapacityFree: Int64
            let Volumes: [Volume]
        }
        let Containers: [Container]
    }
}
