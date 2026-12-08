import Foundation

public enum InputKind: Sendable {
    case text, xlsx, ods, xml, json

    /// Nach Endung, bei Unklarheit nach Inhalt (ZIP-Signatur, XML-Prolog, JSON-Klammer).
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

    /// Wird beim Sichern überschrieben (sonst nur „Sichern unter…“).
    public var isOverwritable: Bool { self == .text }
}

/// Eine geöffnete Textdatei: Rohdaten (mmap) + UTF-8-Puffer je Kodierung.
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

    /// Provider für einen Dialekt; `quickLimit` indiziert nur den Anfang
    /// (sofortige Anzeige), der Rest folgt über `completeIndex`.
    public func provider(for dialect: Dialect, quickLimit: Int? = nil) -> CSVRowProvider {
        if dialect.encoding != bufferEncoding {
            buffer = TextBuffer.make(raw: raw, encoding: dialect.encoding)
            bufferEncoding = dialect.encoding
        }
        let idx = RecordIndexer.index(buffer, dialect: dialect, limit: quickLimit)
        return CSVRowProvider(buffer: buffer, dialect: dialect, index: idx)
    }

    /// Vollständiger Index (Hintergrund).
    public static func completeIndex(_ p: CSVRowProvider, cancel: CancelToken?, progress: ((Double) -> Void)?) -> RecordIndex? {
        let idx = RecordIndexer.index(p.buffer, dialect: p.dialect, cancel: cancel, progress: progress)
        return cancel?.isCancelled == true ? nil : idx
    }
}

/// Eine geöffnete Arbeitsmappe (XLSX/ODS/XML/JSON).
public final class WorkbookSource {
    public let workbook: Workbook
    public let kind: InputKind
    private var cache: [Int: [[String]]] = [:]
    private var cacheDecimal: UInt8?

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

    public func rows(sheet: Int, numbers: NumberParser) throws -> [[String]] {
        if cacheDecimal != numbers.decimal { cache = [:]; cacheDecimal = numbers.decimal }
        if let c = cache[sheet] { return c }
        let r = try workbook.loadSheet(sheet, numbers: numbers)
        cache[sheet] = r
        return r
    }

    /// Erstes nicht leeres Blatt.
    public func firstNonEmptySheet(numbers: NumberParser) -> Int {
        for i in 0..<sheetNames.count {
            if let r = try? rows(sheet: i, numbers: numbers), !r.isEmpty { return i }
        }
        return 0
    }

    /// Dialekt-Vorgabe für ein Blatt (Kopfzeile, Locale).
    public func dialect(sheet: Int, base: Dialect) -> Dialect {
        var d = base
        if let rows = try? rows(sheet: sheet, numbers: NumberParser(dialect: d)) {
            // Generisches XML/JSON liefert die Spaltennamen immer als erste Zeile.
            let fixedHeader = (workbook as? XMLWorkbook)?.isGeneric
                ?? (workbook as? JSONWorkbook)?.hasFixedHeader(sheet: sheet) ?? false
            d.hasHeader = fixedHeader || DialectSniffer.detectHeader(Array(rows.prefix(50)), dialect: d)
        }
        return d
    }
}

/// Synchrones Laden + Konvertieren — für Tests und die Headless-Konvertierung.
public enum Converter {
    public static func load(_ url: URL, sheet: Int? = nil) throws -> (SourceTable, Dialect) {
        let kind = InputKind.detect(url)
        if kind == .text {
            let src = try TextSource(url: url)
            let d = src.sniffed
            let p = src.provider(for: d)
            return (SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader), d)
        }
        let wb = try WorkbookSource(url: url, kind: kind)
        var base = Dialect()
        base.localeIdentifier = DialectSniffer.normalizedLocale(Locale.current.identifier)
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
