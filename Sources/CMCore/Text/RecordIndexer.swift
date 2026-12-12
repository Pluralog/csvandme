import Foundation

/// Byte offsets of all records of a text file. `starts` has one entry more than there are records
/// (the end of the last one); line endings belong to the record.
public struct RecordIndex: Sendable {
    public var starts: [Int]
    /// Largest field count seen (an upper bound with “Merge delimiters”).
    public var maxFields: Int
    /// false as long as only the beginning of the file is indexed.
    public var isComplete: Bool

    public var count: Int { max(0, starts.count - 1) }

    public static let empty = RecordIndex(starts: [0], maxFields: 0, isComplete: true)
}

/// Cooperative cancellation for background work.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

public enum RecordIndexer {
    /// One pass over the bytes. Quotes open only at the start of a field (like Excel/LibreOffice) —
    /// a `5"` inch value in the middle of a field breaks nothing. `limit` caps the number of
    /// records (for the immediate first display).
    public static func index(
        _ buffer: TextBuffer,
        dialect: Dialect,
        limit: Int? = nil,
        cancel: CancelToken? = nil,
        progress: ((Double) -> Void)? = nil
    ) -> RecordIndex {
        let p = buffer.base
        let end = buffer.end
        var starts: [Int] = []
        starts.reserveCapacity(limit.map { $0 + 1 } ?? max(1024, buffer.count / 64))
        starts.append(buffer.start)
        let fixed = dialect.mode == .fixedWidth
        let q: Int = fixed ? -1 : dialect.quote.byte.map(Int.init) ?? -1
        let sep = dialect.separatorTable
        let maxRecords = limit ?? Int.max
        var maxFields = fixed ? dialect.fixedBreaks.count + 1 : 1
        var fields = 1
        var atFieldStart = true
        var inQuotes = false
        var i = buffer.start
        var nextReport = i + (16 << 20)

        sep.withUnsafeBufferPointer { sep in
            while i < end {
                let b = p[i]
                if inQuotes {
                    if Int(b) == q {
                        if i + 1 < end && Int(p[i + 1]) == q {
                            i += 2
                            continue
                        }
                        inQuotes = false
                    }
                    i += 1
                    continue
                }
                if b == 0x0A || b == 0x0D {
                    if b == 0x0D && i + 1 < end && p[i + 1] == 0x0A { i += 1 }
                    i += 1
                    starts.append(i)
                    if fields > maxFields { maxFields = fields }
                    fields = 1
                    atFieldStart = true
                    if starts.count > maxRecords { break }
                    if i >= nextReport {
                        nextReport = i + (16 << 20)
                        if cancel?.isCancelled == true { break }
                        progress?(Double(i - buffer.start) / Double(max(1, buffer.count)))
                    }
                    continue
                }
                if !fixed && sep[Int(b)] {
                    fields += 1
                    atFieldStart = true
                } else if atFieldStart && Int(b) == q {
                    inQuotes = true
                    atFieldStart = false
                } else if b != 0x20 {
                    atFieldStart = false
                }
                i += 1
            }
        }
        let complete = i >= end
        if complete, starts.last! < end {
            starts.append(end)
            if fields > maxFields { maxFields = fields }
        }
        if buffer.count == 0 { maxFields = 0 }
        return RecordIndex(starts: starts, maxFields: maxFields, isComplete: complete)
    }
}
