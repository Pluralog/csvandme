import Compression
import Foundation
import zlib

public enum ZipError: Error, LocalizedError {
    case notAZip
    case missingEntry(String)
    case unsupportedMethod(Int)
    case corrupt(String)

    public var errorDescription: String? {
        switch self {
        case .notAZip: String(localized: "The file is not a valid ZIP archive.")
        case .missingEntry(let n): String(localized: "“\(n)” is missing from the archive.")
        case .unsupportedMethod(let m): String(localized: "Unsupported compression (\(m)).")
        case .corrupt(let n): String(localized: "“\(n)” is damaged.")
        }
    }
}

/// Reads ZIP archives (stored/deflate) via the central directory.
public final class ZipReader {
    public struct Entry {
        public let name: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// Upper limit for an extracted entry.
    static let maxEntrySize = 2 << 30

    private let data: Data
    public private(set) var entries: [String: Entry] = [:]
    public private(set) var names: [String] = []

    public convenience init(url: URL) throws {
        try self.init(data: MappedFile.data(url) as Data)
    }

    public init(data: Data) throws {
        self.data = data
        try parseDirectory()
    }

    public static func isZip(_ data: Data) -> Bool {
        data.count >= 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B
            && data[data.startIndex + 2] == 0x03 && data[data.startIndex + 3] == 0x04
    }

    private func u16(_ o: Int) -> Int {
        let b = data.startIndex + o
        return Int(data[b]) | Int(data[b + 1]) << 8
    }

    private func u32(_ o: Int) -> Int {
        let b = data.startIndex + o
        return Int(data[b]) | Int(data[b + 1]) << 8 | Int(data[b + 2]) << 16 | Int(data[b + 3]) << 24
    }

    private func parseDirectory() throws {
        let n = data.count
        guard n >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = n - 22
        let lower = max(0, n - 22 - 65535)
        while i >= lower {
            if u32(i) == 0x06054B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x02014B50 else { throw ZipError.notAZip }
            let method = u16(p + 10)
            let csize = u32(p + 20)
            let usize = u32(p + 24)
            let nameLen = u16(p + 28)
            let extraLen = u16(p + 30)
            let commentLen = u16(p + 32)
            let offset = u32(p + 42)
            guard p + 46 + nameLen <= n else { throw ZipError.notAZip }
            let nameData = data.subdata(in: (data.startIndex + p + 46)..<(data.startIndex + p + 46 + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(name: name, method: method, compressedSize: csize,
                                  uncompressedSize: usize, localHeaderOffset: offset)
            names.append(name)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    public func contains(_ name: String) -> Bool { entries[name] != nil }

    public func extract(_ name: String) throws -> Data {
        guard let e = entries[name] else { throw ZipError.missingEntry(name) }
        let h = e.localHeaderOffset
        guard h + 30 <= data.count, u32(h) == 0x04034B50 else { throw ZipError.corrupt(name) }
        let start = h + 30 + u16(h + 26) + u16(h + 28)
        guard start + e.compressedSize <= data.count else { throw ZipError.corrupt(name) }
        let src = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))
        switch e.method {
        case 0:
            return src
        case 8:
            if e.uncompressedSize == 0 { return Data() }
            // The size comes from the file: don't reserve blindly (ZIP bomb). Deflate achieves at
            // most ≈ 1032:1.
            guard e.compressedSize > 0, e.uncompressedSize <= Self.maxEntrySize,
                  e.uncompressedSize <= e.compressedSize * 1032 + 1024 else { throw ZipError.corrupt(name) }
            var out = Data(count: e.uncompressedSize)
            let written = out.withUnsafeMutableBytes { dst in
                src.withUnsafeBytes { s in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, e.uncompressedSize,
                        s.bindMemory(to: UInt8.self).baseAddress!, e.compressedSize,
                        nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.uncompressedSize else { throw ZipError.corrupt(name) }
            return out
        default:
            throw ZipError.unsupportedMethod(e.method)
        }
    }
}

/// Writes ZIP archives directly into a file; entries are compressed while streaming, sizes/CRC are
/// filled into the local header afterwards.
public final class ZipWriter {
    private let handle: FileHandle
    private var central = Data()
    private var count = 0
    private var offset = 0

    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
    }

    /// Uncompressed (for `mimetype` in ODS).
    public func addStored(_ name: String, _ data: Data) throws {
        let crc = data.withUnsafeBytes { b in
            UInt32(crc32(0, b.bindMemory(to: UInt8.self).baseAddress, uInt(data.count)))
        }
        let headerOffset = offset
        try writeLocalHeader(name: name, method: 0, crc: crc, csize: data.count, usize: data.count)
        try write(data)
        addCentral(name: name, method: 0, crc: crc, csize: data.count, usize: data.count, headerOffset: headerOffset)
    }

    public func addDeflated(_ name: String, _ data: Data) throws {
        let e = try beginDeflated(name)
        try e.write(data)
        try e.finish()
    }

    public func beginDeflated(_ name: String) throws -> DeflateEntry {
        let headerOffset = offset
        try writeLocalHeader(name: name, method: 8, crc: 0, csize: 0, usize: 0)
        return try DeflateEntry(zip: self, name: name, headerOffset: headerOffset)
    }

    public func close() throws {
        let cdOffset = offset
        try write(central)
        var eocd = Data()
        eocd.le32(0x06054B50)
        eocd.le16(0); eocd.le16(0)
        eocd.le16(count); eocd.le16(count)
        eocd.le32(central.count)
        eocd.le32(cdOffset)
        eocd.le16(0)
        try write(eocd)
        try handle.close()
    }

    fileprivate func write(_ d: Data) throws {
        try handle.write(contentsOf: d)
        offset += d.count
    }

    private static let dosTime = 0
    private static let dosDate = (2024 - 1980) << 9 | 1 << 5 | 1

    private func writeLocalHeader(name: String, method: Int, crc: UInt32, csize: Int, usize: Int) throws {
        let n = Data(name.utf8)
        var h = Data()
        h.le32(0x04034B50)
        h.le16(20)
        h.le16(0x0800) // UTF-8-Namen
        h.le16(method)
        h.le16(Self.dosTime); h.le16(Self.dosDate)
        h.le32(Int(crc)); h.le32(csize); h.le32(usize)
        h.le16(n.count); h.le16(0)
        h.append(n)
        try write(h)
    }

    fileprivate func patchLocalHeader(at headerOffset: Int, crc: UInt32, csize: Int, usize: Int) throws {
        guard csize <= 0xFFFF_FFFF && usize <= 0xFFFF_FFFF else { throw ZipError.corrupt("> 4 GB") }
        var d = Data()
        d.le32(Int(crc)); d.le32(csize); d.le32(usize)
        try handle.seek(toOffset: UInt64(headerOffset + 14))
        try handle.write(contentsOf: d)
        try handle.seekToEnd()
    }

    fileprivate func addCentral(name: String, method: Int, crc: UInt32, csize: Int, usize: Int, headerOffset: Int) {
        let n = Data(name.utf8)
        var c = Data()
        c.le32(0x02014B50)
        c.le16(20); c.le16(20)
        c.le16(0x0800)
        c.le16(method)
        c.le16(Self.dosTime); c.le16(Self.dosDate)
        c.le32(Int(crc)); c.le32(csize); c.le32(usize)
        c.le16(n.count); c.le16(0); c.le16(0)
        c.le16(0); c.le16(0); c.le32(0)
        c.le32(headerOffset)
        c.append(n)
        central.append(c)
        count += 1
    }

    /// An entry that is compressed in chunks.
    public final class DeflateEntry {
        private unowned let zip: ZipWriter
        private let name: String
        private let headerOffset: Int
        private let stream: UnsafeMutablePointer<compression_stream>
        private let outBuf: UnsafeMutablePointer<UInt8>
        private let outSize = 1 << 18
        private var crc: uLong = 0
        private var usize = 0
        private var csize = 0

        init(zip: ZipWriter, name: String, headerOffset: Int) throws {
            self.zip = zip
            self.name = name
            self.headerOffset = headerOffset
            stream = .allocate(capacity: 1)
            outBuf = .allocate(capacity: outSize)
            guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                throw ZipError.corrupt(name)
            }
        }

        deinit {
            compression_stream_destroy(stream)
            stream.deallocate()
            outBuf.deallocate()
        }

        public func write(_ data: Data) throws {
            guard !data.isEmpty else { return }
            try data.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self).baseAddress!
                crc = crc32(crc, p, uInt(data.count))
                usize += data.count
                try process(p, data.count, finalize: false)
            }
        }

        public func write(_ bytes: [UInt8]) throws {
            guard !bytes.isEmpty else { return }
            try bytes.withUnsafeBufferPointer { b in
                crc = crc32(crc, b.baseAddress, uInt(b.count))
                usize += b.count
                try process(b.baseAddress!, b.count, finalize: false)
            }
        }

        private func process(_ src: UnsafePointer<UInt8>, _ n: Int, finalize: Bool) throws {
            stream.pointee.src_ptr = src
            stream.pointee.src_size = n
            repeat {
                stream.pointee.dst_ptr = outBuf
                stream.pointee.dst_size = outSize
                let status = compression_stream_process(stream, finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                guard status != COMPRESSION_STATUS_ERROR else { throw ZipError.corrupt(name) }
                let produced = outSize - stream.pointee.dst_size
                if produced > 0 {
                    try zip.write(Data(bytes: outBuf, count: produced))
                    csize += produced
                }
                if finalize && status == COMPRESSION_STATUS_END { break }
                if !finalize && stream.pointee.src_size == 0 && stream.pointee.dst_size > 0 { break }
            } while true
        }

        public func finish() throws {
            var dummy: UInt8 = 0
            try process(&dummy, 0, finalize: true)
            try zip.patchLocalHeader(at: headerOffset, crc: UInt32(crc), csize: csize, usize: usize)
            zip.addCentral(name: name, method: 8, crc: UInt32(crc), csize: csize, usize: usize, headerOffset: headerOffset)
        }
    }
}

extension Data {
    mutating func le16(_ v: Int) {
        append(UInt8(v & 0xFF)); append(UInt8((v >> 8) & 0xFF))
    }

    mutating func le32(_ v: Int) {
        le16(v & 0xFFFF); le16((v >> 16) & 0xFFFF)
    }
}
