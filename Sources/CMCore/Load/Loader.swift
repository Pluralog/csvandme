import Foundation

public enum InputKind: Sendable {
    case text, xlsx, ods, xml, json

    /// By extension, if unclear by content (ZIP signature, XML prolog, JSON bracket).
    public static func detect(_ url: URL) -> InputKind {
        switch url.pathExtension.lowercased() {
        case "xlsx", "xlsm": return .xlsx
        case "ods": return .ods
        case "xml": return .xml
        case "json", "jsonl", "ndjson", "geojson": return .json
        case "csv", "tsv", "tab", "txt": return .text
        default: break
        }
        guard let h = try? FileHandle(forReadingFrom: url) else { return .text }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 4096)) ?? Data()
        if ZipReader.isZip(head) {
            return String(decoding: head, as: UTF8.self).contains("opendocument") ? .ods : .xlsx
        }
        let s = String(decoding: head.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("<?xml") { return .xml }
        if s.hasPrefix("{") { return .json }
        if s.hasPrefix("["), s.dropFirst().drop(while: { $0.isWhitespace }).first == "{" { return .json }
        return .text
    }

    /// Overwritten when saving (otherwise only “Save As…”).
    public var isOverwritable: Bool { self == .text }
}

/// An opened text file: raw data (mmap) + UTF-8 buffer per encoding.
public final class TextSource: @unchecked Sendable {
    public let raw: NSData
    private var buffer: TextBuffer
    private var bufferEncoding: TextEncoding
    public let sniffed: Dialect

    public init(url: URL, fallback: TextEncoding = .windows1252) throws {
        raw = try MappedFile.data(url)
        sniffed = DialectSniffer.sniff(raw: raw, fallbackEncoding: fallback)
        buffer = TextBuffer.make(raw: raw, encoding: sniffed.encoding)
        bufferEncoding = sniffed.encoding
    }

    /// Text that is only in memory (e.g. pasted from the clipboard).
    public init(data: Data, fallback: TextEncoding = .windows1252) {
        raw = data as NSData
        sniffed = DialectSniffer.sniff(raw: raw, fallbackEncoding: fallback)
        buffer = TextBuffer.make(raw: raw, encoding: sniffed.encoding)
        bufferEncoding = sniffed.encoding
    }

    /// Provider for a dialect; `quickLimit` indexes only the beginning (immediate display), the
    /// rest follows via `completeIndex`.
    public func provider(for dialect: Dialect, quickLimit: Int? = nil) -> CSVRowProvider {
        if dialect.encoding != bufferEncoding {
            buffer = TextBuffer.make(raw: raw, encoding: dialect.encoding)
            bufferEncoding = dialect.encoding
        }
        let idx = RecordIndexer.index(buffer, dialect: dialect, limit: quickLimit)
        return CSVRowProvider(buffer: buffer, dialect: dialect, index: idx)
    }

    /// Complete index (background).
    public static func completeIndex(_ p: CSVRowProvider, cancel: CancelToken?, progress: ((Double) -> Void)?) -> RecordIndex? {
        let idx = RecordIndexer.index(p.buffer, dialect: p.dialect, cancel: cancel, progress: progress)
        return cancel?.isCancelled == true ? nil : idx
    }
}

/// An opened workbook (XLSX/ODS/XML/JSON).
public final class WorkbookSource {
    public let workbook: Workbook
    public let kind: InputKind
    private var cache: [Int: [[String]]] = [:]
    private var cacheKey: (decimal: UInt8, listsAsColumns: Bool)?

    public init(url: URL, kind: InputKind) throws {
        self.kind = kind
        switch kind {
        case .xlsx: workbook = try XLSXWorkbook(url: url)
        case .ods: workbook = try ODSWorkbook(url: url)
        case .json: workbook = try JSONWorkbook(url: url)
        default: workbook = try XMLWorkbook(url: url)
        }
    }

    public var sheetNames: [String] { workbook.sheetNames }

    /// JSON whose records contain lists — only then “Lists in records” matters.
    public var hasNestedLists: Bool { (workbook as? JSONWorkbook)?.hasNestedLists ?? false }

    /// `listsAsColumns`: JSON only — see `Dialect.jsonListsAsColumns`.
    public func rows(sheet: Int, numbers: NumberParser, listsAsColumns: Bool = false) throws -> [[String]] {
        if cacheKey?.decimal != numbers.decimal || cacheKey?.listsAsColumns != listsAsColumns {
            cache = [:]
            cacheKey = (numbers.decimal, listsAsColumns)
        }
        if let c = cache[sheet] { return c }
        let r = try (workbook as? JSONWorkbook)?.loadSheet(sheet, numbers: numbers, listsAsColumns: listsAsColumns)
            ?? workbook.loadSheet(sheet, numbers: numbers)
        cache[sheet] = r
        return r
    }

    /// First non-empty sheet.
    public func firstNonEmptySheet(numbers: NumberParser) -> Int {
        for i in 0..<sheetNames.count {
            if let r = try? rows(sheet: i, numbers: numbers), !r.isEmpty { return i }
        }
        return 0
    }

    /// Default dialect for a sheet (header row, locale).
    public func dialect(sheet: Int, base: Dialect) -> Dialect {
        var d = base
        if let rows = try? rows(sheet: sheet, numbers: NumberParser(dialect: d), listsAsColumns: d.jsonListsAsColumns) {
            // Generic XML/JSON always delivers the column names as the first row.
            let fixedHeader = (workbook as? XMLWorkbook)?.isGeneric
                ?? (workbook as? JSONWorkbook)?.hasFixedHeader(sheet: sheet) ?? false
            d.hasHeader = fixedHeader || DialectSniffer.detectHeader(Array(rows.prefix(50)), dialect: d)
        }
        return d
    }
}

/// Synchronous loading + conversion — for tests and the headless conversion.
public enum Converter {
    public static func load(_ url: URL, sheet: Int? = nil) throws -> (SourceTable, Dialect) {
        if CompressedFile.isCompressed(url) {
            let inner = try CompressedFile.extract(url)
            defer { try? FileManager.default.removeItem(at: inner) }
            return try load(inner, sheet: sheet)
        }
        let kind = InputKind.detect(url)
        if kind == .text {
            let src = try TextSource(url: url)
            let d = src.sniffed
            let p = src.provider(for: d)
            return (SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader, headerRows: d.headerRows), d)
        }
        let wb = try WorkbookSource(url: url, kind: kind)
        var base = Dialect()
        base.localeIdentifier = Dialect.systemLocale
        let np = NumberParser(dialect: base)
        let s = sheet ?? wb.firstNonEmptySheet(numbers: np)
        let d = wb.dialect(sheet: s, base: base)
        let rows = try wb.rows(sheet: s, numbers: np)
        return (SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: d.hasHeader), d)
    }

    public static func convert(_ input: URL, to output: URL, format: OutputFormat? = nil) throws {
        let (src, d) = try load(input)
        let model = TableModel(source: src, dialect: d)
        let fmt = format ?? OutputFormat.from(extension: output.pathExtension) ?? .csv
        try TableWriter.write(model.snapshot(), format: fmt, dialect: fmt.dialect(basedOn: d), to: output)
    }
}
