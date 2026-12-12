import Foundation

/// Byte offsets of all records of a text file. `starts` has one entry more than there are records
/// (the end of the last one); line endings belong to the record.
public struct RecordIndex: Sendable {
    public var starts: [Int]
    /// Largest field count seen (an upper bound with “Merge delimiters”).
    public var maxFields: Int
    /// false as long as only the beginning of the file is indexed.
    public var isComplete: Bool
    /// What the indexer noticed about the file's structure (collected in the same pass).
    public var structure = StructureReport()

    public init(starts: [Int], maxFields: Int, isComplete: Bool, structure: StructureReport = StructureReport()) {
        self.starts = starts
        self.maxFields = maxFields
        self.isComplete = isComplete
        self.structure = structure
    }

    public var count: Int { max(0, starts.count - 1) }

    public static let empty = RecordIndex(starts: [0], maxFields: 0, isComplete: true)
}

/// Structural problems of a delimited text file, found while indexing: records whose field count
/// differs from the header (or first) record, an unclosed quote at the end, mixed line endings,
/// NUL bytes. Professionals need to know *whether* a file is broken before trusting it.
public struct StructureReport: Sendable, Equatable {
    /// Field count of the reference record (the record at “From row”, i.e. the header).
    public var expectedFields = 0
    /// Field count → number of records (excluding blank lines and records before “From row”).
    public var fieldCounts: [Int: Int] = [:]
    /// Record indices whose field count differs from `expectedFields` (capped at `maxListed`).
    public var deviatingRecords: [Int] = []
    public var deviatingCount = 0
    /// Lines without any content.
    public var blankLines = 0
    public var lf = 0, crlf = 0, cr = 0
    public var nulBytes = 0
    /// Record in which a quote was opened and never closed (it swallows the rest of the file).
    public var unclosedQuoteRecord: Int?
    /// Field counts are meaningless with “Merge delimiters” or fixed width.
    public var checksFields = true

    public static let maxListed = 1_000_000

    public init() {}

    public var mixedLineEndings: Bool { [lf, crlf, cr].filter { $0 > 0 }.count > 1 }

    public var hasIssues: Bool {
        deviatingCount > 0 || unclosedQuoteRecord != nil || mixedLineEndings || nulBytes > 0
    }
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
        // structure check
        // Plain local counters (not fields of the report struct): the loop stays as fast as before.
        let checksFields = !fixed && !dialect.mergeDelimiters
        let firstChecked = max(0, dialect.fromRow - 1)
        var histogram = [Int](repeating: 0, count: 258)  // field count → records (257 = more)
        var quoteRecord = 0
        var nul = 0, lf = 0, crlf = 0, cr = 0, blankLines = 0
        var expectedFields = 0, deviatingCount = 0
        var deviating: [Int] = []
        var atFieldStart = true
        var inQuotes = false
        var i = buffer.start
        var nextReport = i + (16 << 20)
        var recordStart = i

        /// Called once per record (outside the hot byte loop's common path).
        func countRecord(_ record: Int, _ fields: Int, _ blank: Bool) {
            guard record >= firstChecked else { return }
            if blank {
                blankLines += 1
                return
            }
            histogram[min(fields, 257)] += 1
            guard checksFields else { return }
            if expectedFields == 0 {
                // first non-blank record from “From row” on: the reference (header)
                expectedFields = fields
            } else if fields != expectedFields {
                deviatingCount += 1
                if deviating.count < StructureReport.maxListed { deviating.append(record) }
            }
        }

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
                    let blank = i == recordStart
                    if b == 0x0D && i + 1 < end && p[i + 1] == 0x0A {
                        i += 1
                        crlf += 1
                    } else if b == 0x0D {
                        cr += 1
                    } else {
                        lf += 1
                    }
                    i += 1
                    countRecord(starts.count - 1, fields, blank)
                    starts.append(i)
                    recordStart = i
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
                    quoteRecord = starts.count - 1
                    atFieldStart = false
                } else if b != 0x20 {
                    atFieldStart = false
                    if b == 0 { nul += 1 }
                }
                i += 1
            }
        }
        let complete = i >= end
        if complete, starts.last! < end {
            countRecord(starts.count - 1, fields, false)
            starts.append(end)
            if fields > maxFields { maxFields = fields }
        }
        if buffer.count == 0 { maxFields = 0 }
        var report = StructureReport()
        report.checksFields = checksFields
        report.expectedFields = expectedFields
        report.deviatingCount = deviatingCount
        report.deviatingRecords = deviating
        report.blankLines = blankLines
        (report.lf, report.crlf, report.cr) = (lf, crlf, cr)
        if complete && inQuotes { report.unclosedQuoteRecord = quoteRecord }
        report.nulBytes = nul
        for (n, c) in histogram.enumerated() where c > 0 { report.fieldCounts[n] = c }
        return RecordIndex(starts: starts, maxFields: maxFields, isComplete: complete, structure: report)
    }
}
