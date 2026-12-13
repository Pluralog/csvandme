import Compression
import Foundation

/// Compressed tables: `.csv.gz` (or any `.gz`) and `.zip` archives containing one table file. The
/// content is unpacked into a temporary file next to the other temporary data (in the sandbox: the
/// app container) and read from there — like an imported file, the original is never written.
public enum CompressedFile {
    public enum Failure: Error, LocalizedError {
        case notGzip
        case corrupt
        case noTable
        public var errorDescription: String? {
            switch self {
            case .notGzip: String(localized: "The file is not a gzip file.")
            case .corrupt: String(localized: "The compressed file is damaged.")
            case .noTable: String(localized: "The archive contains no table file (CSV, TSV, TXT, XLSX, ODS, XML or JSON).")
            }
        }
    }

    static let tableExtensions = ["csv", "tsv", "tab", "txt", "xlsx", "xlsm", "ods", "xml", "json", "jsonl", "ndjson"]

    /// `.gz`, or a `.zip` that is not an XLSX/ODS workbook.
    public static func isCompressed(_ url: URL) -> Bool {
        switch url.pathExtension.lowercased() {
        case "gz", "gzip": return true
        case "zip":
            guard let z = try? ZipReader(url: url) else { return false }
            return !(z.contains("[Content_Types].xml") || z.contains("mimetype"))
        default: return false
        }
    }

    /// Unpacks into a new temporary file (the caller deletes it); its extension is that of the
    /// table inside (`orders.csv.gz` → `….csv`).
    public static func extract(_ url: URL, into dir: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let id = UUID().uuidString
        if url.pathExtension.lowercased() == "zip" {
            let z = try ZipReader(url: url)
            let candidates = z.names.filter { n in
                !n.hasSuffix("/") && !n.hasPrefix("__MACOSX/") && !(n as NSString).lastPathComponent.hasPrefix(".")
                    && tableExtensions.contains((n as NSString).pathExtension.lowercased())
            }
            // prefer CSV/TSV, then the others, in archive order
            guard let name = candidates.first(where: { ["csv", "tsv", "tab", "txt"].contains(($0 as NSString).pathExtension.lowercased()) })
                    ?? candidates.first else { throw Failure.noTable }
            let out = dir.appendingPathComponent(id).appendingPathExtension((name as NSString).pathExtension)
            try z.extract(name).write(to: out)
            return out
        }
        let inner = url.deletingPathExtension().pathExtension
        let out = dir.appendingPathComponent(id).appendingPathExtension(inner.isEmpty ? "csv" : inner)
        try gunzip(url, to: out)
        return out
    }

    /// gzip = header + raw deflate + trailer (RFC 1952); several members are concatenated.
    public static func gunzip(_ url: URL, to out: URL) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            var pos = 0
            var members = 0
            while pos + 18 <= p.count {
                guard p[pos] == 0x1F, p[pos + 1] == 0x8B, p[pos + 2] == 8 else {
                    if members == 0 { throw Failure.notGzip }
                    break // trailing garbage/padding
                }
                let flags = p[pos + 3]
                var i = pos + 10
                if flags & 0x04 != 0 { // FEXTRA
                    guard i + 2 <= p.count else { throw Failure.corrupt }
                    i += 2 + Int(p[i]) + Int(p[i + 1]) << 8
                }
                if flags & 0x08 != 0 { while i < p.count && p[i] != 0 { i += 1 }; i += 1 } // FNAME
                if flags & 0x10 != 0 { while i < p.count && p[i] != 0 { i += 1 }; i += 1 } // FCOMMENT
                if flags & 0x02 != 0 { i += 2 } // FHCRC
                guard i < p.count else { throw Failure.corrupt }
                let used = try inflate(UnsafeBufferPointer(rebasing: p[i...]), into: h)
                pos = i + used + 8 // CRC32 + ISIZE
                members += 1
            }
        }
    }

    /// Raw deflate → file; returns the number of input bytes consumed.
    static func inflate(_ input: UnsafeBufferPointer<UInt8>, into h: FileHandle) throws -> Int {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Failure.corrupt
        }
        defer { compression_stream_destroy(stream) }
        let size = 1 << 20
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buf.deallocate() }
        stream.pointee.src_ptr = input.baseAddress!
        stream.pointee.src_size = input.count
        while true {
            stream.pointee.dst_ptr = buf
            stream.pointee.dst_size = size
            let status = compression_stream_process(stream, 0)
            let produced = size - stream.pointee.dst_size
            if produced > 0 { try h.write(contentsOf: Data(bytes: buf, count: produced)) }
            switch status {
            case COMPRESSION_STATUS_END:
                return input.count - stream.pointee.src_size
            case COMPRESSION_STATUS_OK:
                if produced == 0 && stream.pointee.src_size == 0 { throw Failure.corrupt }
            default:
                throw Failure.corrupt
            }
        }
    }
}
