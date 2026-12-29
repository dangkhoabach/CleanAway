import Foundation

/// Something on this Mac that has code only for Intel chips, or that asks
/// to run as Intel.
public struct IntelItem: Identifiable, Hashable, Codable, Sendable {
    public enum Role: Hashable, Codable, Sendable {
        case app, game
        /// Runs on its own inside the app `owner`: a helper, an extension,
        /// a login item.
        case part
        case plugin(PluginKind)
        case printer, scanner
        /// Started by launchd, or a helper with an administrator's rights.
        case backgroundItem
        case tool
        /// Runs other programs or scripts: a JDK, Python, Homebrew.
        case runtime
        /// Runs Windows programs.
        case engine
        case kernelExtension
        /// The libraries for Intel inside an app that runs without them.
        case libraries
        /// An installer package kept in Downloads or on the Desktop.
        case installer
        /// An app that unpacks code for Intel when it runs and starts it.
        case starter
    }

    public enum PluginKind: String, CaseIterable, Codable, Sendable {
        case audioUnit, vst, vst3, aax, clap, mas, audioDriver, ofx, adobe, quickLook, spotlight, screenSaver, preferencePane,
             colorPicker, inputMethod, camera
    }

    /// How sure it is that macOS 28 ends this, most certain first.
    public enum Certainty: Int, CaseIterable, Comparable, Codable, Sendable {
        /// A process of its own, for Intel only.
        case stops
        /// Loaded into another program, which has to run as Intel for that.
        case needsRosettaToLoad
        /// Apple keeps Rosetta for some older games, without saying which.
        case mayKeepWorking
        /// CleanAway can't tell.
        case check
        /// It doesn't run on this Mac, with Rosetta or without.
        case noLongerOfUse

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

        /// It counts as something that needs Rosetta.
        public var isCounted: Bool { self == .stops || self == .needsRosettaToLoad }
    }

    /// What the certainty rests on.
    public enum Reason: String, Codable, Sendable {
        case intelOnly
        /// Universal, but its Info.plist asks for Intel first.
        case prefersIntel
        /// The same file for Apple silicon lies beside it: this one is
        /// there for Intel Macs.
        case hasAppleSiliconTwin
        /// 32-bit Intel or PowerPC.
        case legacyCode
        /// Rosetta never translates kernel extensions.
        case kernelExtension
        /// A program for Apple silicon can't load a library for Intel.
        case neverLoaded
        /// The package says it installs on Intel Macs only.
        case saysIntel
        /// macOS wrote down that it started code for Intel.
        case startedIntel
    }

    /// What macOS wrote down about it running through Rosetta.
    public struct Use: Hashable, Codable, Sendable {
        public var launches: Int
        public var last: Date?
    }

    /// The libraries of an app share its path.
    public var id: String { role == .libraries ? path + "/#libraries" : path }
    public let path: String
    public let name: String
    public let role: Role
    public let certainty: Certainty
    public let reason: Reason
    /// The app this is a part of.
    public var owner: String?
    public var version: String?
    public var modified: Date?
    /// The printers set up on this Mac that use it.
    public var printers: [String] = []
    /// How many: the libraries, the packages of an Intel Homebrew, or the
    /// binary modules of a runtime.
    public var count: Int?
    public var use: Use?
}
