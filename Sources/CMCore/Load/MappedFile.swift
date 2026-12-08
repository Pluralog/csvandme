import Darwin
import Foundation

/// Blendet eine Datei per mmap ein, ohne bei fremden Änderungen abzustürzen.
///
/// Eine eingeblendete Datei, die ein anderes Programm kürzt, beendet den
/// Prozess beim nächsten Zugriff mit SIGBUS. Deshalb wird nach Möglichkeit ein
/// APFS-Klon eingeblendet (sofort, belegt keinen Platz, copy-on-write) und
/// gleich wieder gelöscht — die Einblendung bleibt gültig, Änderungen am
/// Original erreichen sie nicht. Ohne APFS (Netzlaufwerk, FAT-Stick) wird
/// das Original direkt eingeblendet.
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
