import Foundation

/// The folders and the files of code in one folder, read with
/// `getattrlistbulk`: a folder's entries with their permissions in one call.
struct FolderListing {
    private static let bufferSize = 256 * 1024
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
    /// How many entries the folder has, of any kind.
    private(set) var count = 0
    private(set) var folders: [String] = []
    /// Files that may be run, and libraries by their extension.
    private(set) var code: [String] = []

    func close() { buffer.deallocate() }

    private static let libraries = [".dylib", ".so", ".node"]
    /// The shortest header there is.
    private static let smallestCode = 28

    /// Links aren't followed. A folder that can't be read is empty.
    mutating func read(_ folder: String) {
        count = 0
        folders.removeAll(keepingCapacity: true)
        code.removeAll(keepingCapacity: true)
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }

        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        // With `ATTR_CMN_ERROR` an entry that can't be read says so itself;
        // without it one such entry fails the whole call.
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_ACCESSMASK) | attrgroup_t(ATTR_CMN_ERROR)
        wanted.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)
        while true {
            let read = getattrlistbulk(fd, &wanted, buffer, Self.bufferSize, 0)
            if read < 0, errno == EINTR { continue }
            guard read > 0 else { return }
            count += Int(read)
            var entry = buffer
            for _ in 0..<read {
                take(entry)
                entry += Int(entry.load(as: UInt32.self))
            }
        }
    }

    /// The fields of an entry come in the order of their bits, and only
    /// those the returned set names.
    private mutating func take(_ entry: UnsafeMutableRawPointer) {
        var field = entry + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size
        func has(_ bit: Int32) -> Bool { returned.commonattr & attrgroup_t(bit) != 0 }
        func next<T>(_ type: T.Type) -> T {
            defer { field += MemoryLayout<T>.size }
            return field.loadUnaligned(as: type)
        }

        if has(ATTR_CMN_ERROR), next(UInt32.self) != 0 { return }
        guard has(ATTR_CMN_NAME), has(ATTR_CMN_OBJTYPE) else { return }
        let name = (field + Int(field.loadUnaligned(as: attrreference_t.self).attr_dataoffset)).assumingMemoryBound(to: CChar.self)
        field += MemoryLayout<attrreference_t>.size
        let type = next(UInt32.self)
        let permissions = has(ATTR_CMN_ACCESSMASK) ? next(UInt32.self) : 0
        if type == VDIR.rawValue {
            folders.append(String(cString: name))
        } else if type == VREG.rawValue, returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH) != 0,
                  next(Int64.self) >= Self.smallestCode {
            // Most files are neither: told before a String is made of the name.
            let mayRun = permissions & 0o111 != 0
            guard mayRun || Self.libraries.contains(where: { Self.ends(name, with: $0) }) else { return }
            code.append(String(cString: name))
        }
    }

    private static func ends(_ name: UnsafePointer<CChar>, with ending: String) -> Bool {
        let length = strlen(name), size = ending.utf8.count
        return length > size && strcmp(name + length - size, ending) == 0
    }
}
