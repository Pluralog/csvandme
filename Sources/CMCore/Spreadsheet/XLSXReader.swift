import Foundation

/// Office Open XML (.xlsx). Reads values (no formulas/formats); date cells are output as ISO dates.
public final class XLSXWorkbook: Workbook {
    private let zip: ZipReader
    public private(set) var sheetNames: [String] = []
    private var sheetPaths: [String] = []
    private var sharedStrings: [String]?
    private var dateStyles: Set<Int>?
    private var date1904 = false

    public init(url: URL) throws {
        zip = try ZipReader(url: url)
        try readWorkbook()
    }

    private func readWorkbook() throws {
        let wb = WorkbookHandler()
        try wb.run(zip.extract("xl/workbook.xml"))
        date1904 = wb.date1904
        let rels = RelsHandler()
        if zip.contains("xl/_rels/workbook.xml.rels") {
            try rels.run(zip.extract("xl/_rels/workbook.xml.rels"))
        }
        for (name, rid) in wb.sheets {
            guard let target = rels.targets[rid] else { continue }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            sheetNames.append(name)
            sheetPaths.append(path)
        }
        if sheetNames.isEmpty {
            throw WorkbookError.unreadable(String(localized: "The workbook contains no sheets."))
        }
    }

    public func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]] {
        if sharedStrings == nil {
            let h = SharedStringsHandler()
            if zip.contains("xl/sharedStrings.xml") { try h.run(zip.extract("xl/sharedStrings.xml")) }
            sharedStrings = h.strings
        }
        if dateStyles == nil {
            let h = StylesHandler()
            if zip.contains("xl/styles.xml") { try h.run(zip.extract("xl/styles.xml")) }
            dateStyles = h.dateStyleIndices()
        }
        let h = SheetHandler(shared: sharedStrings ?? [], dateStyles: dateStyles ?? [],
                             date1904: date1904, numbers: numbers)
        try h.run(zip.extract(sheetPaths[index]))
        var rows = h.rows
        rows.fillMerged(h.merged)
        return rows.trimmedGrid()
    }

    // MARK: Handler

    final class WorkbookHandler: SAXHandler {
        var sheets: [(String, String)] = []
        var date1904 = false
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if e == "sheet", let name = Self.attr(a, "name"), let id = Self.attr(a, "id") {
                sheets.append((name, id))
            } else if e == "workbookPr", let d = Self.attr(a, "date1904") {
                date1904 = d == "1" || d == "true"
            }
        }
    }

    final class RelsHandler: SAXHandler {
        var targets: [String: String] = [:]
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if e == "Relationship", let id = a["Id"], let t = a["Target"] { targets[id] = t }
        }
    }

    final class SharedStringsHandler: SAXHandler {
        var strings: [String] = []
        private var current = ""
        private var inT = false
        private var inPhonetic = false
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "si": current = ""
            case "t": inT = !inPhonetic
            case "rPh": inPhonetic = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "si": strings.append(current)
            case "t": inT = false
            case "rPh": inPhonetic = false
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) {
            if inT { current += s }
        }
    }

    final class StylesHandler: SAXHandler {
        var customFormats: [Int: String] = [:]
        var xfFormats: [Int] = []
        private var inCellXfs = false
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if e == "numFmt", let id = Self.attr(a, "numFmtId").flatMap(Int.init), let code = Self.attr(a, "formatCode") {
                customFormats[id] = code
            } else if e == "cellXfs" {
                inCellXfs = true
            } else if e == "xf" && inCellXfs {
                xfFormats.append(Self.attr(a, "numFmtId").flatMap(Int.init) ?? 0)
            }
        }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "cellXfs" { inCellXfs = false }
        }

        func dateStyleIndices() -> Set<Int> {
            var out = Set<Int>()
            for (i, id) in xfFormats.enumerated() {
                if (14...22).contains(id) || (45...47).contains(id) || (27...36).contains(id) || (50...58).contains(id) {
                    out.insert(i)
                } else if let code = customFormats[id], Self.isDateFormat(code) {
                    out.insert(i)
                }
            }
            return out
        }

        static func isDateFormat(_ code: String) -> Bool {
            // Ignore parts in "…" and […], then look for date/time letters.
            var plain = ""
            var inQuote = false, inBracket = false
            for ch in code {
                if ch == "\"" { inQuote.toggle(); continue }
                if ch == "[" { inBracket = true; continue }
                if ch == "]" { inBracket = false; continue }
                if !inQuote && !inBracket { plain.append(ch) }
            }
            let lower = plain.lowercased()
            return lower.contains("y") || lower.contains("d") || (lower.contains("m") && !lower.contains("0"))
                || lower.contains("h") || lower.contains("s") && lower.contains(":")
        }
    }

    final class SheetHandler: SAXHandler {
        var rows: [[String]] = []
        private let shared: [String]
        private let dateStyles: Set<Int>
        private let date1904: Bool
        private let numbers: NumberParser

        private var row: [String] = []
        private var rowIndex = -1
        private var col = -1
        private var type = "n"
        private var style = 0
        private var value = ""
        private var inValue = false
        private var inInlineT = false
        private(set) var merged: [MergedRange] = []

        init(shared: [String], dateStyles: Set<Int>, date1904: Bool, numbers: NumberParser) {
            self.shared = shared
            self.dateStyles = dateStyles
            self.date1904 = date1904
            self.numbers = numbers
        }

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "row":
                let r = Self.attr(a, "r").flatMap(Int.init).map { $0 - 1 } ?? (rowIndex + 1)
                while rows.count < r { rows.append([]) }
                rowIndex = r
                row = []
                col = -1
            case "c":
                col = Self.attr(a, "r").flatMap(columnIndex(fromReference:)) ?? (col + 1)
                type = Self.attr(a, "t") ?? "n"
                style = Self.attr(a, "s").flatMap(Int.init) ?? 0
                value = ""
            case "v":
                inValue = true
            case "t":
                if type == "inlineStr" { inInlineT = true }
            case "mergeCell":
                if let ref = Self.attr(a, "ref"), let m = MergedRange(reference: ref) { merged.append(m) }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "v": inValue = false
            case "t": inInlineT = false
            case "c":
                let v = convert()
                if !v.isEmpty {
                    while row.count < col { row.append("") }
                    if row.count == col { row.append(v) } else if col < row.count { row[col] = v }
                }
            case "row":
                rows.append(row)
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) {
            if inValue || inInlineT { value += s }
        }

        private func convert() -> String {
            switch type {
            case "s":
                guard let i = Int(value), i >= 0, i < shared.count else { return "" }
                return shared[i]
            case "b":
                return value == "1" ? "WAHR" : "FALSCH"
            case "inlineStr", "str", "e":
                return value
            default:
                guard let d = Double(value) else { return value }
                if dateStyles.contains(style) { return Self.formatDate(serial: d, date1904: date1904) }
                return numbers.format(d)
            }
        }

        /// Excel serial number → “2024-03-12” or “2024-03-12 14:30:00”.
        static func formatDate(serial: Double, date1904: Bool) -> String {
            var days = Int(serial.rounded(.down))
            let frac = serial - Double(days)
            var secs = Int((frac * 86400).rounded())
            if secs >= 86400 { secs -= 86400; days += 1 }
            let time = String(format: "%02d:%02d:%02d", secs / 3600, (secs / 60) % 60, secs % 60)
            if serial < 1 && !date1904 { return time }
            // 1900-System: Tag 1 = 1900-01-01, inkl. Excels Phantom-29.02.1900.
            let epochOffset = date1904 ? 24107 : (days < 60 ? 25568 : 25569)
            let unixDays = days - epochOffset
            let (y, m, d) = civil(fromDays: unixDays)
            let date = String(format: "%04d-%02d-%02d", y, m, d)
            return secs == 0 ? date : date + " " + time
        }

        static func civil(fromDays z0: Int) -> (Int, Int, Int) {
            let z = z0 + 719468
            let era = (z >= 0 ? z : z - 146096) / 146097
            let doe = z - era * 146097
            let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
            let y = yoe + era * 400
            let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
            let mp = (5 * doy + 2) / 153
            let d = doy - (153 * mp + 2) / 5 + 1
            let m = mp + (mp < 10 ? 3 : -9)
            return (m <= 2 ? y + 1 : y, m, d)
        }
    }
}
