import Foundation

/// Output formats. `csv`/`tsv` use the given dialect (encoding, separator, BOM, line ending);
/// XLSX/ODS are always UTF-8 XML.
public enum OutputFormat: String, CaseIterable, Sendable {
    case csv, csvExcel, tsv, xlsx, ods
    // export only (“Save As” stays with the table formats above)
    case json, jsonLines, markdown, html, sql, fixedWidth

    /// Formats a document can be saved in; the others are offered for export only.
    public static let documentFormats: [OutputFormat] = [.csv, .csvExcel, .tsv, .xlsx, .ods]

    public var isExportOnly: Bool { !Self.documentFormats.contains(self) }

    /// Encoder of the export-only text formats.
    public var textFormat: TextTableFormat? {
        switch self {
        case .json: .json
        case .jsonLines: .jsonLines
        case .markdown: .markdown
        case .html: .html
        case .sql: .sql
        case .fixedWidth: .fixedWidth
        default: nil
        }
    }

    public var displayName: String {
        switch self {
        case .csv: "CSV"
        case .csvExcel:
            Dialect.excel().semicolon ? String(localized: "CSV for Excel (semicolon)") : String(localized: "CSV for Excel (comma)")
        case .tsv: String(localized: "TSV (tab-separated)")
        case .xlsx: String(localized: "Excel workbook (.xlsx)")
        case .ods: String(localized: "OpenDocument spreadsheet (.ods)")
        default: textFormat!.title
        }
    }

    public var fileExtension: String {
        switch self {
        case .csv, .csvExcel: "csv"
        case .tsv: "tsv"
        case .xlsx: "xlsx"
        case .ods: "ods"
        case .json: "json"
        case .jsonLines: "jsonl"
        case .markdown: "md"
        case .html: "html"
        case .sql: "sql"
        case .fixedWidth: "txt"
        }
    }

    public var typeIdentifier: String {
        switch self {
        case .csv, .csvExcel: "public.comma-separated-values-text"
        case .tsv: "public.tab-separated-values-text"
        case .xlsx: "org.openxmlformats.spreadsheetml.sheet"
        case .ods: "org.oasis-open.opendocument.spreadsheet"
        case .json: "public.json"
        case .jsonLines: "public.data"
        case .markdown: "net.daringfireball.markdown"
        case .html: "public.html"
        case .sql: "public.plain-text"
        case .fixedWidth: "public.plain-text"
        }
    }

    public var isText: Bool { self == .csv || self == .csvExcel || self == .tsv }

    /// Name in `CSVANDME_CONVERT_FORMAT`; “csvExcelGerman” is the pre-1.0 name of `csvExcel`.
    public init?(name: String) {
        if name == "csvExcelGerman" { self = .csvExcel; return }
        self.init(rawValue: name)
    }

    public static func from(extension ext: String) -> OutputFormat? {
        switch ext.lowercased() {
        case "csv", "txt": .csv
        case "tsv", "tab": .tsv
        case "xlsx": .xlsx
        case "ods": .ods
        case "json": .json
        case "jsonl", "ndjson": .jsonLines
        case "md", "markdown": .markdown
        case "html", "htm": .html
        case "sql": .sql
        default: nil
        }
    }

    /// Default dialect, based on the source's dialect.
    public func dialect(basedOn source: Dialect) -> Dialect {
        switch self {
        case .csv:
            var d = source
            if d.mode == .fixedWidth || d.separatorBytes.isEmpty || d.separatorBytes == [0x09] {
                d.mode = .separated
                d.tab = false; d.space = false; d.other = ""; d.semicolon = false; d.comma = true
            }
            if d.quote == .none { d.quote = .double }
            return d
        case .csvExcel:
            var d = Dialect.excel()
            d.hasHeader = source.hasHeader
            return d
        case .tsv:
            var d = Dialect.tsv
            d.encoding = source.encoding
            d.hasBOM = source.hasBOM
            d.lineEnding = source.lineEnding
            d.hasHeader = source.hasHeader
            d.localeIdentifier = source.localeIdentifier
            return d
        default:
            return source
        }
    }
}

public enum TableWriter {
    public static func write(_ t: TableSnapshot, format: OutputFormat, dialect: Dialect, to url: URL,
                             options: CSVOptions = CSVOptions(),
                             cancel: CancelToken? = nil, progress: ((Double) -> Void)? = nil) throws {
        switch format {
        case .csv, .csvExcel, .tsv:
            try CSVWriter.write(t, dialect: dialect, options: options, to: url, progress: progress)
        case .json, .jsonLines, .markdown, .html, .sql, .fixedWidth:
            let name = url.deletingPathExtension().lastPathComponent
            try TextFormatWriter.write(t, format: format.textFormat!, numbers: NumberParser(dialect: dialect),
                                       tableName: format == .sql ? SQLDatabase.tableName(name) : name, to: url, progress: progress)
        case .xlsx:
            try XLSXWriter.write(t, numbers: NumberParser(dialect: dialect), to: url, progress: progress)
        case .ods:
            try ODSWriter.write(t, numbers: NumberParser(dialect: dialect), to: url, progress: progress)
        }
    }
}

/// Buffered output into a file, transcoding from UTF-8.
final class OutputSink {
    private let handle: FileHandle
    private let encoding: TextEncoding
    private var buf: [UInt8] = []
    private let limit = 1 << 20

    init(url: URL, encoding: TextEncoding, bom: Bool) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        self.encoding = encoding
        buf.reserveCapacity(limit + 4096)
        if bom { try handle.write(contentsOf: Data(encoding.bom)) }
    }

    @inline(__always) func append(_ b: UInt8) { buf.append(b) }
    @inline(__always) func append(_ bytes: [UInt8]) { buf.append(contentsOf: bytes) }
    @inline(__always) func append(_ bytes: UnsafeBufferPointer<UInt8>) { buf.append(contentsOf: bytes) }
    func append(_ s: String) { buf.append(contentsOf: s.utf8) }

    /// Nur an Zeilengrenzen aufrufen (Mehrbytezeichen bleiben ganz).
    func flushIfNeeded() throws {
        if buf.count >= limit { try flush() }
    }

    func flush() throws {
        guard !buf.isEmpty else { return }
        if encoding == .utf8 {
            try handle.write(contentsOf: buf)
        } else {
            let s = String(decoding: buf, as: UTF8.self)
            let d = s.data(using: encoding.stringEncoding, allowLossyConversion: true) ?? Data()
            try handle.write(contentsOf: d)
        }
        buf.removeAll(keepingCapacity: true)
    }

    func close() throws {
        try flush()
        try handle.close()
    }
}
