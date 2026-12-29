import Foundation
import Testing
@testable import CleanAwayCore

/// Installer packages put together in memory: a xar header, a compressed
/// table of contents and the description. They install nothing.
enum SamplePackage {
    static func data(hostArchitectures: String?, isPacked: Bool = true, description: String? = nil, name: String = "Distribution") throws -> Data {
        let options = hostArchitectures.map { "<options customize=\"never\" hostArchitectures=\"\($0)\"/>" } ?? "<options customize=\"never\"/>"
        let text = Data((description ?? "<?xml version=\"1.0\"?><installer-gui-script minSpecVersion=\"1\">\(options)</installer-gui-script>").utf8)
        let stored = isPacked ? try zlib(text) : text
        let style = isPacked ? "application/x-gzip" : "application/octet-stream"
        let toc = Data("""
        <?xml version="1.0"?><xar><toc><file id="1"><name>Bom</name></file><file id="2"><data><length>\(stored.count)</length><offset>20</offset>\
        <size>\(text.count)</size><encoding style="\(style)"/></data><name>\(name)</name></file></toc></xar>
        """.utf8)
        let packed = try zlib(toc)
        return header(packed: packed.count, unpacked: toc.count) + packed + Data(count: 20) + stored
    }

    static func header(packed: Int, unpacked: Int) -> Data {
        var data = Data("xar!".utf8) + [0, 28, 0, 1]
        for number in [UInt64(packed), UInt64(unpacked)] { withUnsafeBytes(of: number.bigEndian) { data.append(contentsOf: $0) } }
        return data + [0, 0, 0, 1]
    }

    /// The stream Apple's own compressor makes, in zlib's wrapping.
    private static func zlib(_ data: Data) throws -> Data {
        Data([0x78, 0x9C]) + (try (data as NSData).compressed(using: .zlib) as Data) + Data(count: 4)
    }
}

@Suite struct InstallerPackageTests {
    private func chips(_ data: Data) throws -> Set<String>? {
        let path = NSTemporaryDirectory() + "InstallerPackageTests-\(UUID().uuidString).pkg"
        try data.write(to: URL(fileURLWithPath: path))
        defer { unlink(path) }
        return InstallerPackage.hostArchitectures(at: path)
    }

    @Test func readsTheChipsAPackageNames() throws {
        #expect(try chips(SamplePackage.data(hostArchitectures: "x86_64")) == ["x86_64"])
        #expect(try chips(SamplePackage.data(hostArchitectures: "x86_64, arm64")) == ["x86_64", "arm64"])
        #expect(try chips(SamplePackage.data(hostArchitectures: "x86_64", isPacked: false)) == ["x86_64"])
    }

    @Test func aPackageThatDoesNotSayHasNone() throws {
        #expect(try chips(SamplePackage.data(hostArchitectures: nil)) == nil)
        // One component by itself has no description.
        #expect(try chips(SamplePackage.data(hostArchitectures: "x86_64", name: "PackageInfo")) == nil)
    }

    @Test func isNotFooledByBrokenFiles() throws {
        let whole = try SamplePackage.data(hostArchitectures: "x86_64")
        for length in [0, 4, 27, 28, 60, whole.count - 30] { #expect(try chips(whole.prefix(length)) == nil, "\(length)") }
        #expect(try chips(Data("PK\u{3}\u{4}".utf8) + Data(count: 100)) == nil)
        // Sizes past every limit, and one that promises more than there is.
        #expect(try chips(SamplePackage.header(packed: 100, unpacked: 1 << 40) + Data(count: 200)) == nil)
        #expect(try chips(SamplePackage.header(packed: Int.max, unpacked: 100) + Data(count: 200)) == nil)
        #expect(try chips(SamplePackage.header(packed: 100, unpacked: 5000) + Data(count: 200)) == nil)
        #expect(InstallerPackage.hostArchitectures(at: NSTemporaryDirectory()) == nil)
    }

    /// What the text refers to is not fetched, from the disk or the network.
    @Test func fetchesNothing() throws {
        let secret = NSTemporaryDirectory() + "InstallerPackageTests-\(UUID().uuidString).txt"
        try Data("x86_64".utf8).write(to: URL(fileURLWithPath: secret))
        defer { unlink(secret) }
        let text = "<?xml version=\"1.0\"?><!DOCTYPE a [<!ENTITY chip SYSTEM \"file://\(secret)\">]><a>&chip;<options hostArchitectures=\"arm64\"/></a>"
        let found = try chips(SamplePackage.data(hostArchitectures: nil, description: text))
        #expect(found == ["arm64"] || found == nil)
    }
}
