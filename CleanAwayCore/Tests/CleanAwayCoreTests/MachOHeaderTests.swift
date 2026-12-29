import Foundation
import Testing
@testable import CleanAwayCore

/// Headers written by hand, in memory: no test file is a program that runs.
enum MachO {
    static let intel = CPU_TYPE_X86_64, arm = CPU_TYPE_ARM64, intel32 = CPU_TYPE_I386, powerPC = CPU_TYPE_POWERPC
    static let program = UInt32(MH_EXECUTE), library = UInt32(MH_DYLIB), loadable = UInt32(MH_BUNDLE)

    static func thin(_ cpu: cpu_type_t, _ type: UInt32 = program, subtype: UInt32 = 0, bigEndian: Bool = false) -> Data {
        let is64 = cpu & cpu_type_t(CPU_ARCH_ABI64) != 0
        let fields = [is64 ? MH_MAGIC_64 : MH_MAGIC, UInt32(bitPattern: cpu), subtype, type, 0, 0, 0] + (is64 ? [0] : [])
        return words(fields, bigEndian: bigEndian)
    }

    /// The table of slices, then the slices, each at its offset.
    static func fat(_ slices: [Data], is64: Bool = false) -> Data {
        let entry = is64 ? 32 : 20
        var offset = 8 + slices.count * entry
        var table: [UInt32] = [is64 ? FAT_MAGIC_64 : FAT_MAGIC, UInt32(slices.count)]
        for slice in slices {
            let cpu = slice.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }
            table += is64 ? [cpu, 0, 0, UInt32(offset), 0, UInt32(slice.count), 0, 0] : [cpu, 0, UInt32(offset), UInt32(slice.count), 0]
            offset += slice.count
        }
        return slices.reduce(words(table, bigEndian: true)) { $0 + $1 }
    }

    static func words(_ words: [UInt32], bigEndian: Bool) -> Data {
        words.reduce(into: Data()) { data, word in
            withUnsafeBytes(of: bigEndian ? word.bigEndian : word.littleEndian) { data.append(contentsOf: $0) }
        }
    }
}

@Suite struct MachOHeaderTests {
    private func read(_ data: Data) throws -> (header: MachOHeader?, reads: [Int]) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MachOHeaderTests-\(UUID().uuidString)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var reads: [Int] = []
        return (MachOHeader.read(at: url.path) { reads.append($0) }, reads)
    }

    @Test func tellsTheChipsOfAFileForOne() throws {
        #expect(try read(MachO.thin(MachO.intel)).header?.code == .intelOnly)
        #expect(try read(MachO.thin(MachO.arm)).header?.code == .appleSilicon)
        #expect(try read(MachO.thin(MachO.arm, subtype: UInt32(CPU_SUBTYPE_ARM64E))).header?.code == .appleSilicon)
        #expect(try read(MachO.thin(MachO.intel32)).header?.code == .legacy)
        #expect(try read(MachO.thin(MachO.powerPC, bigEndian: true)).header?.code == .legacy)
        #expect(try read(MachO.thin(CPU_TYPE_ARM)).header?.code == .other)
    }

    @Test func tellsTheChipsOfAFileForSeveral() throws {
        let intel = MachO.thin(MachO.intel), arm = MachO.thin(MachO.arm), old = MachO.thin(MachO.intel32)
        #expect(try read(MachO.fat([intel, arm])).header?.code == .universal)
        #expect(try read(MachO.fat([intel, arm, old])).header?.code == .universal)
        #expect(try read(MachO.fat([arm])).header?.code == .appleSilicon)
        #expect(try read(MachO.fat([old, intel])).header?.code == .intelOnly)
        #expect(try read(MachO.fat([old, MachO.thin(MachO.powerPC, bigEndian: false)])).header?.code == .legacy)
        #expect(try read(MachO.fat([intel, arm], is64: true)).header?.code == .universal)
        #expect(try read(MachO.fat([intel], is64: true)).header == MachOHeader(MachO.thin(MachO.intel)))
    }

    /// A file for 32-bit and 64-bit Intel says whether it is a program only
    /// inside its slices.
    @Test func readsTheTypeFromTheIntelSlice() throws {
        let old = MachO.thin(MachO.intel32)
        #expect(try read(MachO.fat([old, MachO.thin(MachO.intel)])).header?.isProgram == true)
        let library = try #require(try read(MachO.fat([old, MachO.thin(MachO.intel, MachO.library)])).header)
        #expect(!library.isProgram && !library.isLoadable)
        #expect(try read(MachO.fat([old, MachO.thin(MachO.intel, MachO.loadable)])).header?.isLoadable == true)
        // The slice lies past the end of the file.
        #expect(try read(MachO.fat([old, MachO.thin(MachO.intel)]).prefix(60)).header?.isProgram == false)
    }

    @Test func isNotFooledByOtherFiles() throws {
        // A Java class: the same four bytes, then the version 52.
        #expect(try read(MachO.words([FAT_MAGIC, 52] + Array(repeating: 7, count: 300), bigEndian: true)).header == nil)
        // A table cut off, no slices at all, and files too short to say.
        #expect(try read(MachO.fat([MachO.thin(MachO.intel), MachO.thin(MachO.arm)]).prefix(30)).header == nil)
        #expect(try read(MachO.words([FAT_MAGIC, 0, 0, 0], bigEndian: true)).header == nil)
        #expect(try read(MachO.thin(MachO.intel).prefix(15)).header == nil)
        #expect(try read(Data()).header == nil)
        #expect(try read(Data("#!/bin/sh\nexit 0\n".utf8)).header == nil)
        #expect(MachOHeader.read(at: "/no/such/file") == nil)
        #expect(MachOHeader.read(at: NSTemporaryDirectory()) == nil)
    }

    /// Opened once, and never more than 1,024 bytes however big it is.
    @Test func readsLittle() throws {
        let filler = Data(count: 1 << 20)
        #expect(try read(MachO.thin(MachO.intel) + filler).reads == [1008])
        #expect(try read(MachO.fat([MachO.thin(MachO.intel32), MachO.thin(MachO.intel)]) + filler).reads == [1024])
        #expect(try read(filler).reads == [1008])
    }

    /// Waits for no one: a named pipe with nobody at the other end.
    @Test func leavesANamedPipeAlone() throws {
        let path = NSTemporaryDirectory() + "MachOHeaderTests-\(UUID().uuidString)"
        #expect(mkfifo(path, 0o600) == 0)
        defer { unlink(path) }
        #expect(MachOHeader.read(at: path) == nil)
    }
}

private extension MachOHeader {
    init?(_ data: Data) {
        let header = data.withUnsafeBytes { MachOHeader($0) { _ in nil } }
        guard let header else { return nil }
        self = header
    }
}
