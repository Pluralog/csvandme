import Foundation

/// OpenDocument spreadsheet (.ods). `content.xml` contains all sheets; it is read once and cached
/// per sheet.
public final class ODSWorkbook: Workbook {
    private let content: Data
    public private(set) var sheetNames: [String] = []
    private var loaded: [[[String]]]?
    private var loadedWith: UInt8?

    public init(url: URL) throws {
        let zip = try ZipReader(url: url)
        content = try zip.extract("content.xml")
        let names = NamesHandler()
        try names.run(content)
        sheetNames = names.names
        if sheetNames.isEmpty {
            throw WorkbookError.unreadable(String(localized: "The file contains no sheets."))
        }
    }

    public func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]] {
        if loaded == nil || loadedWith != numbers.decimal {
            let h = ContentHandler(numbers: numbers)
            try h.run(content)
            loaded = h.sheets
            loadedWith = numbers.decimal
        }
        guard let loaded, index < loaded.count else { return [] }
        return loaded[index].trimmedGrid()
    }

    final class NamesHandler: SAXHandler {
        var names: [String] = []
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if e == "table", namespaceURI?.contains("table") ?? true {
                names.append(Self.attr(a, "name") ?? String(localized: "Sheet \(names.count + 1)"))
            }
        }
    }

    final class ContentHandler: SAXHandler {
        var sheets: [[[String]]] = []
        private var merged: [MergedRange] = []
        private let numbers: NumberParser
        private var rows: [[String]] = []
        private var pendingEmptyRows = 0
        private var row: [String] = []
        private var pendingEmptyCells = 0
        private var rowRepeat = 1
        private var cellRepeat = 1
        private var typedValue: String?
        private var text = ""
        private var paragraphs = 0
        private var inCell = false
        private var annotationDepth = 0
        // Limit repetitions (LibreOffice pads up to row 1,048,576).
        private let maxRepeat = 10_000

        init(numbers: NumberParser) { self.numbers = numbers }

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if annotationDepth > 0 { annotationDepth += 1; return }
            switch e {
            case "table" where namespaceURI?.contains("table") ?? true:
                rows = []
                merged = []
                pendingEmptyRows = 0
            case "table-row":
                row = []
                pendingEmptyCells = 0
                rowRepeat = Self.attr(a, "number-rows-repeated").flatMap(Int.init) ?? 1
            case "table-cell", "covered-table-cell":
                inCell = true
                text = ""
                paragraphs = 0
                cellRepeat = Self.attr(a, "number-columns-repeated").flatMap(Int.init) ?? 1
                typedValue = nil
                let cs = Self.attr(a, "number-columns-spanned").flatMap(Int.init) ?? 1
                let rs = Self.attr(a, "number-rows-spanned").flatMap(Int.init) ?? 1
                if e == "table-cell" && (cs > 1 || rs > 1) {
                    let r = rows.count + pendingEmptyRows, c = row.count + pendingEmptyCells
                    merged.append(MergedRange(r0: r, c0: c, r1: r + rs - 1, c1: c + cs - 1))
                }
                switch Self.attr(a, "value-type") ?? "" {
                case "float":
                    if let v = Self.attr(a, "value").flatMap(Double.init) { typedValue = numbers.format(v) }
                case "date":
                    if var d = Self.attr(a, "date-value") {
                        if d.hasSuffix("T00:00:00") { d.removeLast(9) }
                        typedValue = d.replacingOccurrences(of: "T", with: " ")
                    }
                case "boolean":
                    if let b = Self.attr(a, "boolean-value") { typedValue = b == "true" ? "WAHR" : "FALSCH" }
                default: break
                }
            case "p", "h":
                if inCell {
                    if paragraphs > 0 { text += "\n" }
                    paragraphs += 1
                }
            case "s":
                if inCell { text += String(repeating: " ", count: Self.attr(a, "c").flatMap(Int.init) ?? 1) }
            case "tab":
                if inCell { text += "\t" }
            case "line-break":
                if inCell { text += "\n" }
            case "annotation":
                annotationDepth = 1
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if annotationDepth > 0 { annotationDepth -= 1; return }
            switch e {
            case "table-cell", "covered-table-cell":
                inCell = false
                let v = typedValue ?? text
                if v.isEmpty {
                    pendingEmptyCells += cellRepeat
                } else {
                    if pendingEmptyCells > 0 {
                        row.append(contentsOf: repeatElement("", count: min(pendingEmptyCells, maxRepeat)))
                        pendingEmptyCells = 0
                    }
                    row.append(contentsOf: repeatElement(v, count: min(cellRepeat, maxRepeat)))
                }
            case "table-row":
                if row.isEmpty {
                    pendingEmptyRows += rowRepeat
                } else {
                    if pendingEmptyRows > 0 {
                        rows.append(contentsOf: repeatElement([], count: min(pendingEmptyRows, maxRepeat)))
                        pendingEmptyRows = 0
                    }
                    rows.append(contentsOf: repeatElement(row, count: min(rowRepeat, maxRepeat)))
                }
            case "table" where namespaceURI?.contains("table") ?? true:
                rows.fillMerged(merged)
                sheets.append(rows)
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) {
            if inCell && annotationDepth == 0 && paragraphs > 0 { text += s }
        }
    }
}
