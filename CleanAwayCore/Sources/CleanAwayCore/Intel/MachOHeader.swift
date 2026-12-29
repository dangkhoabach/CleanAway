import Foundation

/// Which chips a file of code was built for, read from its first bytes.
/// The file is never loaded or run: running an Intel file to see whether it
/// needs Rosetta adds it to the list macOS keeps of what ran through Rosetta.
public struct MachOHeader: Equatable, Sendable {
    public enum Code: String, Sendable {
        /// Runs on Apple silicon only through Rosetta.
        case intelOnly
        case appleSilicon
        case universal
        /// 32-bit Intel or PowerPC only: no macOS CleanAway supports runs it.
        case legacy
        /// Built for something else, such as an iPhone.
        case other
    }

    public let code: Code
    /// It starts a process of its own; other code is loaded into one.
    /// Known only for a file that holds code for one chip, or none for
    /// Apple silicon.
    public let isProgram: Bool
    /// Made to be loaded while a program runs, as plug-ins are; not a
    /// library a program is linked with.
    public let isLoadable: Bool

    /// The header is asked for this many bytes, in one read: room for the
    /// table of twenty slices. A file whose slices are all for older chips
    /// is read once more, 16 bytes at its Intel slice, for its type.
    static let tableBytes = 1008
    static let sliceBytes = 16
    /// Java's class files start with the same four bytes as a file with
    /// several slices and have their version, 45 or more, where the count is.
    private static let mostSlices = 20

    /// Nil when `path` can't be opened or isn't Mach-O. `opened` is told
    /// how many bytes were read, for each file opened.
    static func read(at path: String, opened: (Int) -> Void = { _ in }) -> MachOHeader? {
        // Without O_NONBLOCK a named pipe would hold the scan up for ever.
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return withUnsafeTemporaryAllocation(byteCount: tableBytes, alignment: 8) { buffer in
            var total = 0
            defer { opened(total) }
            let count = Darwin.read(fd, buffer.baseAddress, tableBytes)
            guard count > 0 else { return nil }
            total = count
            return MachOHeader(UnsafeRawBufferPointer(rebasing: buffer[..<count])) { offset in
                withUnsafeTemporaryAllocation(byteCount: sliceBytes, alignment: 8) { slice in
                    let count = pread(fd, slice.baseAddress, sliceBytes, off_t(clamping: offset))
                    guard count == sliceBytes else { return nil }
                    total += count
                    return Self.thin(UnsafeRawBufferPointer(slice))?.type
                }
            }
        }
    }

    /// `sliceType` gives the file type of the slice at an offset.
    init?(_ bytes: UnsafeRawBufferPointer, sliceType: (UInt64) -> UInt32?) {
        if let thin = Self.thin(bytes) {
            self.init(code: Self.code(of: [thin.cpu]), type: thin.type)
            return
        }
        guard bytes.count >= 8 else { return nil }
        let magic = Self.big(bytes, 0)
        guard magic == FAT_MAGIC || magic == FAT_MAGIC_64 else { return nil }
        let count = Int(Self.big(bytes, 4))
        let size = magic == FAT_MAGIC ? MemoryLayout<fat_arch>.size : MemoryLayout<fat_arch_64>.size
        guard (1...Self.mostSlices).contains(count), 8 + count * size <= bytes.count else { return nil }
        let slices = (0..<count).map { index in
            let start = 8 + index * size
            let offset = magic == FAT_MAGIC ? UInt64(Self.big(bytes, start + 8))
                : UInt64(Self.big(bytes, start + 8)) << 32 | UInt64(Self.big(bytes, start + 12))
            return (cpu: cpu_type_t(bitPattern: Self.big(bytes, start)), offset: offset)
        }
        let code = Self.code(of: slices.map(\.cpu))
        let read = code == .intelOnly ? slices.first { $0.cpu == CPU_TYPE_X86_64 } : nil
        self.init(code: code, type: read.flatMap { sliceType($0.offset) })
    }

    private init(code: Code, type: UInt32?) {
        self.code = code
        isProgram = type == UInt32(MH_EXECUTE)
        isLoadable = type == UInt32(MH_BUNDLE)
    }

    private static func code(of cpus: [cpu_type_t]) -> Code {
        switch (cpus.contains(CPU_TYPE_X86_64), cpus.contains(CPU_TYPE_ARM64)) {
        case (true, true): .universal
        case (true, false): .intelOnly
        case (false, true): .appleSilicon
        case (false, false):
            cpus.allSatisfy { [CPU_TYPE_I386, CPU_TYPE_POWERPC, CPU_TYPE_POWERPC64].contains($0) } ? .legacy : .other
        }
    }

    /// The chip and the type in the header of a file, or a slice, for one
    /// chip; PowerPC's are written the other way round.
    private static func thin(_ bytes: UnsafeRawBufferPointer) -> (cpu: cpu_type_t, type: UInt32)? {
        guard bytes.count >= 16 else { return nil }
        let swapped: Bool
        switch big(bytes, 0) {
        case MH_MAGIC, MH_MAGIC_64: swapped = false
        case MH_CIGAM, MH_CIGAM_64: swapped = true
        default: return nil
        }
        let cpu = big(bytes, 4), type = big(bytes, 12)
        return (cpu_type_t(bitPattern: swapped ? cpu.byteSwapped : cpu), swapped ? type.byteSwapped : type)
    }

    private static func big(_ bytes: UnsafeRawBufferPointer, _ offset: Int) -> UInt32 {
        UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }
}

private let CPU_TYPE_POWERPC64 = CPU_TYPE_POWERPC | cpu_type_t(CPU_ARCH_ABI64)
