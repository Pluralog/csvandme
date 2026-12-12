import Darwin
import Foundation

/// Maps a file via mmap without crashing on changes by others. A mapped file that another program
/// truncates terminates the process with SIGBUS on the next access. Therefore, where possible, an
/// APFS clone is mapped (instant, takes no space, copy-on-write) and deleted right away — the
/// mapping stays valid and changes to the original don't reach it. Without APFS (network drive, FAT
/// stick) the original is mapped directly.
public enum MappedFile {
    public static func data(_ url: URL) throws -> NSData {
        if let d = mapClone(of: url) { return d }
        return try NSData(contentsOf: url, options: .alwaysMapped)
    }

    private static func mapClone(of url: URL) -> NSData? {
        let fm = FileManager.default
        guard url.isFileURL,
              let dir = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        else { return nil }
        defer { try? fm.removeItem(at: dir) }
        let clone = dir.appendingPathComponent("clone")
        let ok = url.withUnsafeFileSystemRepresentation { src in
            clone.withUnsafeFileSystemRepresentation { dst in
                guard let src, let dst else { return false }
                return clonefile(src, dst, 0) == 0
            }
        }
        guard ok else { return nil }
        return try? NSData(contentsOf: clone, options: .alwaysMapped)
    }
}
