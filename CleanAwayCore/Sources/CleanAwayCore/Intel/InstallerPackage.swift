import Compression
import Foundation

/// The chips an installer package says it is for. A package is an archive
/// in the xar format: a header, a compressed table of contents, the files.
/// Only the table and one of the files, the description of the
/// installation, are read; nothing is unpacked to the disk.
enum InstallerPackage {
    /// Tables and descriptions are a few kilobytes; more is not a package
    /// worth reading, or one made to use up memory.
    private static let mostBytes = 8 * 1_048_576

    /// Nil for a file that isn't a package, and for a package that doesn't
    /// say: macOS 27 takes that one for Apple silicon.
    static func hostArchitectures(at path: String) -> Set<String>? {
        // Reading a file that is only in iCloud would download all of it.
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0,
              let file = FileHandle(forReadingAtPath: path)
        else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 28), header.count == 28, header.prefix(4) == Data("xar!".utf8) else { return nil }
        func number(_ range: Range<Int>) -> Int { header[range].reduce(0) { $0 << 8 | Int($1) } }
        let headerSize = number(4..<6)
        // Read as unsigned 64-bit numbers they could be past what Int holds.
        guard header[8] == 0, header[16] == 0 else { return nil }
        let packed = number(8..<16), unpacked = number(16..<24)

        guard let table = read(file, at: headerSize, bytes: packed, unpacked: unpacked),
              let toc = xml(table),
              let entry = try? toc.nodes(forXPath: "/xar/toc/file[name='Distribution']/data").first
        else { return nil }
        func field(_ name: String) -> Int? { (try? entry.nodes(forXPath: name).first?.stringValue).flatMap { Int($0) } }
        guard let offset = field("offset"), let length = field("length"), let size = field("size"), offset >= 0, offset < Int(UInt32.max) else { return nil }
        let isPacked = (try? entry.nodes(forXPath: "encoding/@style").first?.stringValue) == "application/x-gzip"
        guard let description = read(file, at: headerSize + packed + offset, bytes: length, unpacked: isPacked ? size : nil),
              let document = xml(description),
              let chips = try? document.nodes(forXPath: "//options/@hostArchitectures").first?.stringValue
        else { return nil }
        return Set(chips.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// Never fetches what the text refers to.
    private static func xml(_ data: Data) -> XMLDocument? { try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever) }

    private static func read(_ file: FileHandle, at offset: Int, bytes: Int, unpacked: Int?) -> Data? {
        guard (1...mostBytes).contains(bytes), (1...mostBytes).contains(unpacked ?? bytes),
              (try? file.seek(toOffset: UInt64(offset))) != nil, let data = try? file.read(upToCount: bytes), data.count == bytes
        else { return nil }
        guard let unpacked else { return data }
        // The decoder wants the stream without its zlib header.
        guard bytes > 2 else { return nil }
        var result = Data(count: unpacked)
        let written = result.withUnsafeMutableBytes { result in
            data.withUnsafeBytes { data in
                compression_decode_buffer(result.baseAddress!.assumingMemoryBound(to: UInt8.self), unpacked,
                                          data.baseAddress!.assumingMemoryBound(to: UInt8.self) + 2, bytes - 2, nil, COMPRESSION_ZLIB)
            }
        }
        return written == unpacked ? result : nil
    }
}
