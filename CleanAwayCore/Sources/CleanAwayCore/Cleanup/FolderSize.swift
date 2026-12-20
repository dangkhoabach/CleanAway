import Foundation

/// The space a folder's files take on the disk.
///
/// Read with `getattrlistbulk`, which gives a folder's entries with their
/// sizes in one call, where asking file by file takes about twice as long.
/// Two things are counted as the disk holds them, not as each file reports
/// them:
///
/// - A file with several names (hard links) counts once.
/// - A copy that shares all its blocks with other copies (an APFS clone,
///   what `cp -c` and most build tools make) counts as its share of them.
///   Counted in full, Xcode's DerivedData showed half as much again as it
///   holds, and a package cache a third more.
///
/// Only regular files count. Links are not followed, and a folder that
/// can't be read is stepped over.
public enum FolderSize {
    /// Nil when `path` isn't a folder that can be listed this way; the
    /// caller then measures file by file.
    public static func allocatedBytes(of path: String) -> Int64? {
        var walker = Walker()
        defer { walker.buffer.deallocate() }
        return walker.walk(path) ? walker.total : nil
    }

    /// What a whole clone counts for: its share of the blocks.
    static func counted(allocated: Int64, sharesAllBlocks: Bool, copies: UInt32) -> Int64 {
        sharesAllBlocks && copies > 1 ? allocated / Int64(copies) : allocated
    }

    private struct FileKey: Hashable {
        var device: Int32
        var id: UInt64
    }

    /// One entry of a folder, as `getattrlistbulk` gives it. Its name
    /// lives in the walker's buffer: read it before the next entry.
    struct Entry {
        fileprivate let namePointer: UnsafeMutableRawPointer?
        let isFolder: Bool
        let isFile: Bool
        /// What a regular file counts for; 0 for anything else, and for a
        /// file already counted under another name.
        let bytes: Int64

        var name: String { namePointer.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) } ?? "" }

        func isNamed(_ other: String) -> Bool {
            guard let namePointer else { return false }
            return strcmp(namePointer.assumingMemoryBound(to: CChar.self), other) == 0
        }
    }

    struct Walker {
        static let bufferSize = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        var total: Int64 = 0
        /// Hard-linked files already counted.
        private var seen: Set<FileKey> = []
        /// False once a file system has refused the clone attributes: its
        /// files then count in full.
        var asksForClones = true
        /// True while listing a folder in iCloud Drive. iCloud keeps a clone
        /// of every file it uploads where no folder shows it, and lets it go
        /// with the download, so a file there takes its whole size.
        var countsClonesInFull = false

        /// Adds up `root` and everything below it. False when `root` itself
        /// can't be opened or listed. It may be reached through a link; the
        /// folders found inside never are.
        mutating func walk(_ root: String) -> Bool {
            var pending = [root]
            var isRoot = true
            var sum: Int64 = 0
            while let path = pending.popLast() {
                defer { isRoot = false }
                let fd = open(path, O_RDONLY | O_DIRECTORY | (isRoot ? 0 : O_NOFOLLOW))
                guard fd >= 0 else {
                    if isRoot { return false }
                    continue
                }
                let listed = list(fd) { entry in
                    if entry.isFolder {
                        pending.append(path + "/" + entry.name)
                    } else {
                        sum += entry.bytes
                    }
                }
                close(fd)
                if isRoot && !listed { return false }
            }
            total = sum
            return true
        }

        /// Hands each entry of the open folder `fd` to `visit`. False when
        /// the folder can't be listed.
        mutating func list(_ fd: Int32, _ visit: (Entry) -> Void) -> Bool {
            var attributes = attrlist()
            attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            // With `ATTR_CMN_ERROR` an entry that can't be read says so
            // itself; without it one such entry fails the whole call.
            attributes.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID)
                | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_ERROR)
            attributes.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
            var readAny = false
            while true {
                attributes.forkattr = asksForClones ? attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) | attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT) : 0
                let count = getattrlistbulk(fd, &attributes, buffer, Self.bufferSize, asksForClones ? UInt64(FSOPT_ATTR_CMN_EXTENDED) : 0)
                if count < 0, errno == EINTR { continue }
                if count < 0, errno == EINVAL, asksForClones, !readAny {
                    asksForClones = false
                    continue
                }
                guard count >= 0 else { return readAny }
                guard count > 0 else { return true }
                readAny = true
                var entry = buffer
                for _ in 0..<count {
                    if let parsed = parse(entry) { visit(parsed) }
                    entry += Int(entry.load(as: UInt32.self))
                }
            }
        }

        /// One entry. Its fields come in the order of their bits: the
        /// common ones, the file ones, then the extended common ones, and
        /// only those the returned set names.
        private mutating func parse(_ entry: UnsafeMutableRawPointer) -> Entry? {
            var field = entry + MemoryLayout<UInt32>.size
            let returned = field.loadUnaligned(as: attribute_set_t.self)
            field += MemoryLayout<attribute_set_t>.size
            func has(_ group: attrgroup_t, _ bit: Int32) -> Bool { group & attrgroup_t(bit) != 0 }
            func next<T>(_ type: T.Type) -> T {
                defer { field += MemoryLayout<T>.size }
                return field.loadUnaligned(as: type)
            }

            if has(returned.commonattr, ATTR_CMN_ERROR), next(UInt32.self) != 0 { return nil }
            var name: UnsafeMutableRawPointer?
            if has(returned.commonattr, ATTR_CMN_NAME) {
                name = field + Int(field.loadUnaligned(as: attrreference_t.self).attr_dataoffset)
                field += MemoryLayout<attrreference_t>.size
            }
            let device = has(returned.commonattr, ATTR_CMN_DEVID) ? next(Int32.self) : 0
            let type = has(returned.commonattr, ATTR_CMN_OBJTYPE) ? next(UInt32.self) : VNON.rawValue
            let id = has(returned.commonattr, ATTR_CMN_FILEID) ? next(UInt64.self) : 0

            if type == VDIR.rawValue {
                return name == nil ? nil : Entry(namePointer: name, isFolder: true, isFile: false, bytes: 0)
            }
            guard type == VREG.rawValue else { return Entry(namePointer: name, isFolder: false, isFile: false, bytes: 0) }
            let links = has(returned.fileattr, ATTR_FILE_LINKCOUNT) ? next(UInt32.self) : 1
            let allocated = has(returned.fileattr, ATTR_FILE_ALLOCSIZE) ? next(Int64.self) : 0
            let flags = has(returned.forkattr, ATTR_CMNEXT_EXT_FLAGS) ? next(UInt64.self) : 0
            let copies = has(returned.forkattr, ATTR_CMNEXT_CLONE_REFCNT) ? next(UInt32.self) : 1

            if links > 1, !seen.insert(FileKey(device: device, id: id)).inserted {
                return Entry(namePointer: name, isFolder: false, isFile: true, bytes: 0)
            }
            let bytes = countsClonesInFull ? max(0, allocated) : FolderSize.counted(
                allocated: max(0, allocated), sharesAllBlocks: flags & UInt64(EF_SHARES_ALL_BLOCKS) != 0, copies: copies
            )
            return Entry(namePointer: name, isFolder: false, isFile: true, bytes: bytes)
        }
    }
}
