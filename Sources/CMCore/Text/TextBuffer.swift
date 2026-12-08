import Foundation

/// UTF-8-Bytes mit stabilem Zeiger — entweder die per mmap eingeblendete
/// Originaldatei (UTF-8) oder eine einmal umkodierte Kopie.
public final class TextBuffer: @unchecked Sendable {
    private let storage: NSData
    public let base: UnsafePointer<UInt8>
    /// Erstes Byte nach einer eventuellen BOM.
    public let start: Int
    public let end: Int

    private static let emptyByte: UnsafeMutablePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        p.pointee = 0
        return p
    }()

    init(storage: NSData, start: Int) {
        self.storage = storage
        if storage.length > 0 {
            base = storage.bytes.assumingMemoryBound(to: UInt8.self)
        } else {
            base = UnsafePointer(TextBuffer.emptyByte)
        }
        self.start = min(start, storage.length)
        end = storage.length
    }

    public var count: Int { end - start }

    /// Zeichenkette für einen Byte-Bereich (UTF-8, fehlertolerant).
    @inline(__always)
    public func string(_ from: Int, _ to: Int) -> String {
        if to <= from { return "" }
        return String(decoding: UnsafeBufferPointer(start: base + from, count: to - from), as: UTF8.self)
    }

    public func bytes(_ from: Int, _ to: Int) -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(start: base + from, count: max(0, to - from))
    }

    // MARK: Erzeugen

    /// Baut aus den Rohbytes einer Datei einen UTF-8-Puffer.
    public static func make(raw: NSData, encoding: TextEncoding) -> TextBuffer {
        let n = raw.length
        let p = n > 0 ? raw.bytes.assumingMemoryBound(to: UInt8.self) : UnsafePointer(emptyByte)
        switch encoding {
        case .utf8:
            let bom = n >= 3 && p[0] == 0xEF && p[1] == 0xBB && p[2] == 0xBF
            return TextBuffer(storage: raw, start: bom ? 3 : 0)
        case .utf16LE, .utf16BE:
            return TextBuffer(storage: transcodeUTF16(p, n, littleEndian: encoding == .utf16LE), start: 0)
        default:
            return TextBuffer(storage: transcodeSingleByte(p, n, encoding: encoding), start: 0)
        }
    }

    private static func transcodeUTF16(_ p: UnsafePointer<UInt8>, _ n: Int, littleEndian: Bool) -> NSData {
        let out = NSMutableData(capacity: n + 16) ?? NSMutableData()
        var buf = [UInt8]()
        buf.reserveCapacity(1 << 20)
        var i = 0
        // BOM überspringen
        if n >= 2 && ((littleEndian && p[0] == 0xFF && p[1] == 0xFE) || (!littleEndian && p[0] == 0xFE && p[1] == 0xFF)) {
            i = 2
        }
        @inline(__always) func unit(_ k: Int) -> UInt32 {
            littleEndian ? UInt32(p[k]) | UInt32(p[k + 1]) << 8 : UInt32(p[k]) << 8 | UInt32(p[k + 1])
        }
        while i + 1 < n {
            var c = unit(i)
            i += 2
            if c >= 0xD800 && c < 0xDC00 {
                if i + 1 < n {
                    let lo = unit(i)
                    if lo >= 0xDC00 && lo < 0xE000 {
                        c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00)
                        i += 2
                    } else {
                        c = 0xFFFD
                    }
                } else {
                    c = 0xFFFD
                }
            } else if c >= 0xDC00 && c < 0xE000 {
                c = 0xFFFD
            }
            if c < 0x80 {
                buf.append(UInt8(c))
            } else if c < 0x800 {
                buf.append(UInt8(0xC0 | (c >> 6)))
                buf.append(UInt8(0x80 | (c & 0x3F)))
            } else if c < 0x10000 {
                buf.append(UInt8(0xE0 | (c >> 12)))
                buf.append(UInt8(0x80 | ((c >> 6) & 0x3F)))
                buf.append(UInt8(0x80 | (c & 0x3F)))
            } else {
                buf.append(UInt8(0xF0 | (c >> 18)))
                buf.append(UInt8(0x80 | ((c >> 12) & 0x3F)))
                buf.append(UInt8(0x80 | ((c >> 6) & 0x3F)))
                buf.append(UInt8(0x80 | (c & 0x3F)))
            }
            if buf.count >= (1 << 20) - 8 {
                out.append(buf, length: buf.count)
                buf.removeAll(keepingCapacity: true)
            }
        }
        out.append(buf, length: buf.count)
        return out
    }

    private static func transcodeSingleByte(_ p: UnsafePointer<UInt8>, _ n: Int, encoding: TextEncoding) -> NSData {
        // Tabelle Byte → UTF-8-Sequenz, einmal aus Foundation abgeleitet.
        var table = [[UInt8]](repeating: [], count: 256)
        for b in 0..<256 {
            let s = String(bytes: [UInt8(b)], encoding: encoding.stringEncoding) ?? "\u{FFFD}"
            table[b] = Array(s.utf8)
        }
        let out = NSMutableData(capacity: n + n / 8) ?? NSMutableData()
        var buf = [UInt8]()
        buf.reserveCapacity(1 << 20)
        for i in 0..<n {
            let b = p[i]
            if b < 0x80 {
                buf.append(b)
            } else {
                buf.append(contentsOf: table[Int(b)])
            }
            if buf.count >= (1 << 20) - 8 {
                out.append(buf, length: buf.count)
                buf.removeAll(keepingCapacity: true)
            }
        }
        out.append(buf, length: buf.count)
        return out
    }
}
