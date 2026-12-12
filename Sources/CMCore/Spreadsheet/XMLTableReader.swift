import Foundation

/// Any XML as a table: the most frequent repeated element with children or attributes becomes the
/// row, child elements and attributes become columns. Excel 2003 XML (SpreadsheetML) is detected
/// and read sheet by sheet.
public final class XMLWorkbook: Workbook {
    private let data: Data
    private let spreadsheetML: Bool
    public private(set) var sheetNames: [String] = []
    public var isGeneric: Bool { !spreadsheetML }

    public init(url: URL) throws {
        data = try MappedFile.data(url) as Data
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        spreadsheetML = head.contains("urn:schemas-microsoft-com:office:spreadsheet")
            || head.contains("progid=\"Excel.Sheet\"")
        if spreadsheetML {
            let h = SpreadsheetMLHandler(onlyNames: true)
            try h.run(data)
            sheetNames = h.names.isEmpty ? [String(localized: "Sheet 1")] : h.names
        } else {
            sheetNames = ["XML"]
        }
    }

    public func loadSheet(_ index: Int, numbers: NumberParser) throws -> [[String]] {
        if spreadsheetML {
            let h = SpreadsheetMLHandler(onlyNames: false, sheet: index, numbers: numbers)
            try h.run(data)
            return h.rows.trimmedGrid()
        }
        let counter = PathCounter()
        try counter.run(data)
        guard let rowPath = counter.rowPath() else {
            throw WorkbookError.unreadable(String(localized: "No repeated records were found in the XML file."))
        }
        let collector = RecordCollector(rowPath: rowPath)
        try collector.run(data)
        return collector.table()
    }

    /// Pass 1: how often does each path occur, and does it have structure?
    final class PathCounter: SAXHandler {
        var counts: [String: Int] = [:]
        var structured: Set<String> = []
        private var stack: [String] = []

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            if let parent = stack.last { structured.insert(parent) }
            let path = (stack.last.map { $0 + "/" } ?? "/") + e
            stack.append(path)
            counts[path, default: 0] += 1
            if !a.isEmpty { structured.insert(path) }
        }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
        }

        func rowPath() -> String? {
            let candidates = counts.filter { $0.value >= 2 }
            let pick = candidates.filter { structured.contains($0.key) }.isEmpty
                ? candidates : candidates.filter { structured.contains($0.key) }
            return pick.max { a, b in
                a.value != b.value ? a.value < b.value : a.key.count > b.key.count
            }?.key ?? counts.keys.filter { $0.split(separator: "/").count == 2 }.first
        }
    }

    /// Pass 2: collect the records.
    final class RecordCollector: SAXHandler {
        let rowPath: String
        var columns: [String] = []
        private var columnIndex: [String: Int] = [:]
        var records: [[Int: String]] = []
        private var stack: [String] = []
        private var rel: [String] = []
        private var record: [Int: String]?
        private var text: [String] = []
        private var hadChild: [Bool] = []

        init(rowPath: String) { self.rowPath = rowPath }

        private func col(_ name: String) -> Int {
            if let i = columnIndex[name] { return i }
            columns.append(name)
            columnIndex[name] = columns.count - 1
            return columns.count - 1
        }

        private func put(_ name: String, _ value: String) {
            let c = col(name)
            if let old = record?[c], !old.isEmpty { record?[c] = old + "; " + value } else { record?[c] = value }
        }

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            let path = (stack.last.map { $0 + "/" } ?? "/") + e
            stack.append(path)
            if record != nil {
                if !hadChild.isEmpty { hadChild[hadChild.count - 1] = true }
                rel.append(e)
                let prefix = rel.joined(separator: "/")
                for (k, v) in a.sorted(by: { $0.key < $1.key }) { put(prefix + "/@" + k, v) }
            } else if path == rowPath {
                record = [:]
                rel = []
                for (k, v) in a.sorted(by: { $0.key < $1.key }) { put("@" + k, v) }
            }
            text.append("")
            hadChild.append(false)
        }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let path = stack.removeLast()
            let t = text.removeLast().trimmingCharacters(in: .whitespacesAndNewlines)
            let child = hadChild.removeLast()
            if record != nil {
                if path == rowPath {
                    if !child && !t.isEmpty { put(e, t) }
                    records.append(record!)
                    record = nil
                } else {
                    if !child && !t.isEmpty { put(rel.joined(separator: "/"), t) }
                    rel.removeLast()
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) {
            if record != nil, !text.isEmpty { text[text.count - 1] += s }
        }

        func parser(_ parser: XMLParser, foundCDATA d: Data) {
            if record != nil, !text.isEmpty { text[text.count - 1] += String(decoding: d, as: UTF8.self) }
        }

        func table() -> [[String]] {
            var rows: [[String]] = [columns]
            for r in records {
                rows.append((0..<columns.count).map { r[$0] ?? "" })
            }
            return rows
        }
    }

    /// Excel 2003 XML: Workbook/Worksheet/Table/Row/Cell/Data.
    final class SpreadsheetMLHandler: SAXHandler {
        let onlyNames: Bool
        let sheet: Int
        let numbers: NumberParser?
        var names: [String] = []
        var rows: [[String]] = []
        private var current = -1
        private var row: [String] = []
        private var col = 0
        private var inData = false
        private var dataType = "String"
        private var text = ""

        init(onlyNames: Bool, sheet: Int = 0, numbers: NumberParser? = nil) {
            self.onlyNames = onlyNames
            self.sheet = sheet
            self.numbers = numbers
        }

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "Worksheet":
                current += 1
                names.append(Self.attr(a, "Name") ?? String(localized: "Sheet \(current + 1)"))
            case "Row" where !onlyNames && current == sheet:
                if let i = Self.attr(a, "Index").flatMap(Int.init) {
                    while rows.count < i - 1 { rows.append([]) }
                }
                row = []
                col = 0
            case "Cell" where !onlyNames && current == sheet:
                if let i = Self.attr(a, "Index").flatMap(Int.init) { col = i - 1 }
                text = ""
            case "Data" where !onlyNames && current == sheet:
                inData = true
                dataType = Self.attr(a, "Type") ?? "String"
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            guard !onlyNames && current == sheet else { return }
            switch e {
            case "Data":
                inData = false
            case "Cell":
                var v = text
                if dataType == "Number", let d = Double(v), let numbers { v = numbers.format(d) }
                if dataType == "DateTime" {
                    if v.hasSuffix("T00:00:00.000") { v.removeLast(13) }
                    v = v.replacingOccurrences(of: "T", with: " ")
                }
                if dataType == "Boolean" { v = v == "1" ? "WAHR" : "FALSCH" }
                while row.count < col { row.append("") }
                if row.count == col { row.append(v) }
                col += 1
            case "Row":
                rows.append(row)
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) {
            if inData { text += s }
        }
    }
}
