import Foundation

/// Writes CSV rows (comma, `"` quoting where needed, LF, UTF-8) into a file in 1 MB blocks — for
/// results that may be larger than memory (appending files, SQL results).
public final class CSVStreamWriter {
    private let handle: FileHandle
    private var buf = Data()
    public private(set) var rows = 0

    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        buf.reserveCapacity(1 << 20)
    }

    public func write(_ fields: [String]) throws {
        for (i, f) in fields.enumerated() {
            if i > 0 { buf.append(UInt8(ascii: ",")) }
            if f.utf8.contains(where: { $0 == 0x2C || $0 == 0x22 || $0 == 0x0A || $0 == 0x0D }) {
                buf.append(UInt8(ascii: "\""))
                buf.append(contentsOf: f.replacingOccurrences(of: "\"", with: "\"\"").utf8)
                buf.append(UInt8(ascii: "\""))
            } else {
                buf.append(contentsOf: f.utf8)
            }
        }
        buf.append(0x0A)
        rows += 1
        if buf.count >= 1 << 20 { try flush() }
    }

    private func flush() throws {
        try handle.write(contentsOf: buf)
        buf.removeAll(keepingCapacity: true)
    }

    public func close() throws {
        try flush()
        try handle.close()
    }
}
