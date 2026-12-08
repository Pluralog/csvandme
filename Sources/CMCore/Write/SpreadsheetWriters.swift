import Foundation

/// Gemeinsames: Zahlerkennung für den Export und XML-Escaping.
enum CellValue {
    /// Zahl, wenn der Text eindeutig eine ist — führende Nullen („00123“)
    /// bleiben Text, damit PLZ/Kennungen nicht verfälscht werden.
    static func number(_ s: String, _ np: NumberParser) -> Double? {
        guard let first = s.utf8.first, s.utf8.count <= 30 else { return nil }
        if first == 0x20 || s.utf8.last == 0x20 { return nil }
        let digits = s.utf8.drop { $0 == 0x2D || $0 == 0x2B }
        if digits.count > 1, digits.first == 0x30, let second = digits.dropFirst().first,
           second >= 0x30 && second <= 0x39 { return nil }
        if s.contains("%") || s.contains("€") || s.contains("$") { return nil }
        guard let v = np.parse(s), v.isFinite else { return nil }
        return v
    }

    /// Kanonische Zahl für XML-Attribute/-Werte („1234.5“).
    static func xmlNumber(_ v: Double) -> String {
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return "\(v)"
    }

    static func escape(_ s: String, into out: inout [UInt8]) {
        for b in s.utf8 {
            switch b {
            case 0x26: out.append(contentsOf: "&amp;".utf8)
            case 0x3C: out.append(contentsOf: "&lt;".utf8)
            case 0x3E: out.append(contentsOf: "&gt;".utf8)
            case 0x22: out.append(contentsOf: "&quot;".utf8)
            case 0x09, 0x0A, 0x0D: out.append(b)
            case 0..<0x20: break // in XML 1.0 nicht erlaubt
            default: out.append(b)
            }
        }
    }
}

public enum XLSXWriter {
    public static let maxRows = 1_048_576

    public static func write(_ t: TableSnapshot, numbers np: NumberParser, to url: URL,
                             progress: ((Double) -> Void)? = nil) throws {
        let zip = try ZipWriter(url: url)
        try zip.addDeflated("[Content_Types].xml", Data("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/>\
            <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
            <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
            <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
            </Types>
            """.utf8))
        try zip.addDeflated("_rels/.rels", Data("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
            </Relationships>
            """.utf8))
        try zip.addDeflated("xl/workbook.xml", Data("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
            <sheets><sheet name="Tabelle1" sheetId="1" r:id="rId1"/></sheets></workbook>
            """.utf8))
        try zip.addDeflated("xl/_rels/workbook.xml.rels", Data("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
            <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
            </Relationships>
            """.utf8))
        // Stil 1 = fett für die Kopfzeile.
        try zip.addDeflated("xl/styles.xml", Data("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
            <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>\
            <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>\
            <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
            <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
            <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
            <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>\
            </styleSheet>
            """.utf8))

        let sheet = try zip.beginDeflated("xl/worksheets/sheet1.xml")
        var out: [UInt8] = []
        out.reserveCapacity(1 << 20)
        out.append(contentsOf: Array("""
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            """.utf8))
        if t.headers != nil {
            out.append(contentsOf: "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>".utf8)
        }
        out.append(contentsOf: "<sheetData>".utf8)
        let letters = (0..<t.columns.count).map { SourceTable.columnLetter($0) }
        var rowNum = 0

        func emitRow(_ values: [String], bold: Bool) throws {
            rowNum += 1
            out.append(contentsOf: "<row r=\"\(rowNum)\">".utf8)
            for (j, v) in values.enumerated() where !v.isEmpty {
                let ref = letters[j] + String(rowNum)
                if !bold, let num = CellValue.number(v, np) {
                    out.append(contentsOf: "<c r=\"\(ref)\"><v>\(CellValue.xmlNumber(num))</v></c>".utf8)
                } else {
                    out.append(contentsOf: Array("<c r=\"\(ref)\" t=\"inlineStr\"\(bold ? " s=\"1\"" : "")><is><t xml:space=\"preserve\">".utf8))
                    CellValue.escape(v, into: &out)
                    out.append(contentsOf: "</t></is></c>".utf8)
                }
            }
            out.append(contentsOf: "</row>".utf8)
            if out.count >= 1 << 20 {
                try sheet.write(out)
                out.removeAll(keepingCapacity: true)
            }
        }

        if let h = t.headers { try emitRow(h, bold: true) }
        let n = min(t.rowCount, maxRows - (t.headers == nil ? 0 : 1))
        let step = max(1, n / 100)
        for i in 0..<n {
            try emitRow(t.rowValues(i), bold: false)
            if i % step == 0 { progress?(Double(i) / Double(max(1, n))) }
        }
        out.append(contentsOf: "</sheetData></worksheet>".utf8)
        try sheet.write(out)
        try sheet.finish()
        try zip.close()
    }
}

public enum ODSWriter {
    public static func write(_ t: TableSnapshot, numbers np: NumberParser, to url: URL,
                             progress: ((Double) -> Void)? = nil) throws {
        let zip = try ZipWriter(url: url)
        // mimetype muss unkomprimiert der erste Eintrag sein.
        try zip.addStored("mimetype", Data("application/vnd.oasis.opendocument.spreadsheet".utf8))
        try zip.addDeflated("META-INF/manifest.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">\
            <manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/>\
            <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>\
            <manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>\
            </manifest:manifest>
            """.utf8))
        try zip.addDeflated("styles.xml", Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" office:version="1.2"/>
            """.utf8))

        let content = try zip.beginDeflated("content.xml")
        var out: [UInt8] = []
        out.reserveCapacity(1 << 20)
        out.append(contentsOf: Array("""
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
            xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
            xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
            xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
            xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2">\
            <office:automatic-styles><style:style style:name="kopf" style:family="table-cell">\
            <style:text-properties fo:font-weight="bold"/></style:style></office:automatic-styles>\
            <office:body><office:spreadsheet><table:table table:name="Tabelle1">\
            <table:table-column table:number-columns-repeated="\(max(1, t.columns.count))"/>
            """.utf8))

        func emitText(_ v: String) {
            // Mehrfach-Leerzeichen → text:s, Tab → text:tab, Umbruch → neuer Absatz
            out.append(contentsOf: "<text:p>".utf8)
            var spaces = 0
            func flushSpaces() {
                if spaces == 0 { return }
                out.append(0x20)
                if spaces > 1 { out.append(contentsOf: "<text:s text:c=\"\(spaces - 1)\"/>".utf8) }
                spaces = 0
            }
            var chunk = ""
            func flushChunk() {
                if !chunk.isEmpty { CellValue.escape(chunk, into: &out); chunk = "" }
            }
            for ch in v {
                if ch == " " { flushChunk(); spaces += 1; continue }
                flushSpaces()
                switch ch {
                case "\t": flushChunk(); out.append(contentsOf: "<text:tab/>".utf8)
                case "\n", "\r\n", "\r": flushChunk(); out.append(contentsOf: "</text:p><text:p>".utf8)
                default: chunk.append(ch)
                }
            }
            flushChunk()
            flushSpaces()
            out.append(contentsOf: "</text:p>".utf8)
        }

        func emitRow(_ values: [String], bold: Bool) throws {
            out.append(contentsOf: "<table:table-row>".utf8)
            var emptyRun = 0
            for v in values {
                if v.isEmpty { emptyRun += 1; continue }
                if emptyRun > 0 {
                    out.append(contentsOf: "<table:table-cell table:number-columns-repeated=\"\(emptyRun)\"/>".utf8)
                    emptyRun = 0
                }
                if !bold, let num = CellValue.number(v, np) {
                    out.append(contentsOf: "<table:table-cell office:value-type=\"float\" office:value=\"\(CellValue.xmlNumber(num))\">".utf8)
                } else {
                    out.append(contentsOf: Array("<table:table-cell office:value-type=\"string\"\(bold ? " table:style-name=\"kopf\"" : "")>".utf8))
                }
                emitText(v)
                out.append(contentsOf: "</table:table-cell>".utf8)
            }
            if values.isEmpty { out.append(contentsOf: "<table:table-cell/>".utf8) }
            out.append(contentsOf: "</table:table-row>".utf8)
            if out.count >= 1 << 20 {
                try content.write(out)
                out.removeAll(keepingCapacity: true)
            }
        }

        if let h = t.headers {
            out.append(contentsOf: "<table:table-header-rows>".utf8)
            try emitRow(h, bold: true)
            out.append(contentsOf: "</table:table-header-rows>".utf8)
        }
        let n = t.rowCount
        let step = max(1, n / 100)
        for i in 0..<n {
            try emitRow(t.rowValues(i), bold: false)
            if i % step == 0 { progress?(Double(i) / Double(max(1, n))) }
        }
        out.append(contentsOf: "</table:table></office:spreadsheet></office:body></office:document-content>".utf8)
        try content.write(out)
        try content.finish()
        try zip.close()
    }
}
