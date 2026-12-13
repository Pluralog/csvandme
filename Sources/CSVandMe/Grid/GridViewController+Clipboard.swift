import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Copy, cut, paste (incl. whole columns with titles).
extension GridViewController {
    // MARK: Zwischenablage

    /// Selected block as rows (several ranges: enclosing rectangle).
    func selectedBlock() -> [[String]] {
        guard !selection.ranges.isEmpty else { return [] }
        let rows = selection.ranges.map(\.rows)
        let cols = selection.ranges.map(\.cols)
        let r0 = rows.map(\.lowerBound).min()!, r1 = rows.map(\.upperBound).max()!
        let c0 = cols.map(\.lowerBound).min()!, c1 = cols.map(\.upperBound).max()!
        return (r0...r1).map { r in
            (c0...c1).map { c in selection.contains(r, c) ? cellValue(r, c) : "" }
        }
    }

    /// Marks clipboard contents whose first row are column titles (whole columns were copied), so
    /// pasting can treat that row as titles instead of data.
    static let titleRowType = NSPasteboard.PasteboardType("de.pluralog.csvandme.title-row")

    /// Whole columns selected in a table with header row — copied with their titles.
    var copiesColumnTitles: Bool {
        model.hasHeaderRow && model.rowCount > 0 && selection.coversFullColumns(rowCount: model.rowCount)
    }

    @objc func copy(_ sender: Any?) {
        var block = selectedBlock()
        guard !block.isEmpty else { return }
        let withTitles = copiesColumnTitles
        if withTitles, let c0 = selection.columnSet.first, let c1 = selection.columnSet.last {
            block.insert((c0...c1).map { selection.columnSet.contains($0) ? model.header($0) : "" }, at: 0)
        }
        let text = block.count == 1 && block[0].count == 1 ? block[0][0] : CSVWriter.string(block, separator: "\t")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        if withTitles { pb.setString("1", forType: Self.titleRowType) }
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        clearSelectedCells()
    }

    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), let cur = selection.cursor else { return }
        var clip: [[String]]
        if text.contains("\t") || text.contains("\n") {
            var d = Dialect()
            d.comma = false
            d.tab = true
            let buf = TextBuffer.make(raw: NSData(data: Data(text.utf8)), encoding: .utf8)
            let idx = RecordIndexer.index(buf, dialect: d)
            let p = CSVRowProvider(buffer: buf, dialect: d, index: idx)
            clip = (0..<p.recordCount).map { p.fields($0) }
        } else {
            clip = [[text]]
        }
        guard !clip.isEmpty else { return }
        // Whole columns copied in csv|and|me: the first row holds their titles. Pasted onto whole
        // columns they become the titles, anywhere else they are dropped.
        if NSPasteboard.general.string(forType: Self.titleRowType) != nil, clip.count > 1 {
            let titles = clip.removeFirst()
            // Onto whole columns, or into a table without data rows (e.g. a new document).
            let intoEmpty = model.hasHeaderRow && model.rowCount == 0
            if copiesColumnTitles || intoEmpty, let first = intoEmpty ? cur.col : selection.columnSet.first {
                let start = CellPos(row: 0, col: first)
                document.undoGroup(String(localized: "Paste")) {
                    pasteRows(clip, at: start)
                    for (j, t) in titles.enumerated() where first + j < model.columnCount && t != model.header(first + j) {
                        document.setHeader(sourceColumn: model.sourceColumn(first + j), to: t)
                    }
                }
                return
            }
        }
        pasteRows(clip, at: cur)
    }

    /// Pastes a block at `cur`; creates missing rows and columns.
    func pasteRows(_ clip: [[String]], at cur: CellPos) {
        var changes: [(row: Int, col: Int, value: String?)] = []
        if clip.count == 1 && clip[0].count == 1 && selection.cellCount > 1 {
            // A single value into a selection: insert everywhere
            for (r, c) in selectedCells() { changes.append((model.sourceRow(r), model.sourceColumn(c), clip[0][0])) }
        } else {
            // Beyond the end of the table: create missing rows and columns
            let missingRows = cur.row + clip.count - model.rowCount
            let missingCols = cur.col + (clip.map(\.count).max() ?? 0) - model.columnCount
            if missingRows > 0 || missingCols > 0 {
                if missingRows > 0 && document.isIndexing { NSSound.beep(); return }
                document.undoGroup(String(localized: "Paste")) {
                    if missingCols > 0 {
                        // Titles continue the spreadsheet letters (D, E, … after A, B, C).
                        var titles: [String] = []
                        for k in 0..<missingCols {
                            var t = uniqueColumnTitle(ColumnLetters.name(model.columnCount + k))
                            while titles.contains(t) { t += "'" }
                            titles.append(t)
                        }
                        document.insertColumns(at: model.columnCount, titles: titles)
                    }
                    if missingRows > 0 { document.appendRows(missingRows) }
                    pasteChanges(clip, at: cur)
                }
                return
            }
            for (i, row) in clip.enumerated() where cur.row + i < model.rowCount {
                for (j, v) in row.enumerated() where cur.col + j < model.columnCount {
                    changes.append((model.sourceRow(cur.row + i), model.sourceColumn(cur.col + j), v))
                }
            }
            if let lastRow = clip.indices.last, let maxCols = clip.map(\.count).max() {
                let end = CellPos(row: min(cur.row + lastRow, model.rowCount - 1),
                                  col: min(cur.col + maxCols - 1, model.columnCount - 1))
                setSelection { $0.select(cur); $0.extend(to: end) }
            }
        }
        document.setCells(changes, actionName: String(localized: "Paste"))
    }

    func pasteChanges(_ clip: [[String]], at cur: CellPos) {
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, row) in clip.enumerated() where cur.row + i < model.rowCount {
            for (j, v) in row.enumerated() where cur.col + j < model.columnCount {
                changes.append((model.sourceRow(cur.row + i), model.sourceColumn(cur.col + j), v))
            }
        }
        document.setCells(changes, actionName: String(localized: "Paste"))
        if let maxCols = clip.map(\.count).max() {
            let end = CellPos(row: min(cur.row + clip.count - 1, model.rowCount - 1),
                              col: min(cur.col + maxCols - 1, model.columnCount - 1))
            setSelection { $0.select(cur); $0.extend(to: end) }
        }
    }
}

// MARK: Copy as … (4.3)

extension GridViewController {
    /// Submenu “Copy As” (Edit menu and cell context menu); `representedObject` = format.
    static func copyAsMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Copy As"))
        let items: [(String, String)] = [
            (String(localized: "CSV"), TextTableFormat.csv.rawValue),
            (String(localized: "TSV with Column Titles"), TextTableFormat.tsv.rawValue),
            (String(localized: "Markdown Table"), TextTableFormat.markdown.rawValue),
            (String(localized: "JSON"), TextTableFormat.json.rawValue),
            (String(localized: "JSON Lines"), TextTableFormat.jsonLines.rawValue),
            (String(localized: "HTML Table"), TextTableFormat.html.rawValue),
            (String(localized: "SQL INSERT"), TextTableFormat.sql.rawValue),
            (String(localized: "SQL IN List"), "sqlIn"),
        ]
        for (title, key) in items {
            let i = NSMenuItem(title: title, action: #selector(csvCopyAs(_:)), keyEquivalent: "")
            i.representedObject = key
            m.addItem(i)
        }
        return m
    }

    @objc func csvCopyAs(_ sender: Any?) {
        endEditing(commit: true)
        guard let key = (sender as? NSMenuItem)?.representedObject as? String else { return }
        let block = selectedBlock()
        guard !block.isEmpty else { NSSound.beep(); return }
        let cols = selection.ranges.map(\.cols)
        let c0 = cols.map(\.lowerBound).min()!, c1 = cols.map(\.upperBound).max()!
        let headers = (c0...c1).map(model.header)
        let np = NumberParser(dialect: model.dialect)
        let pb = NSPasteboard.general
        pb.clearContents()
        if key == "sqlIn" {
            pb.setString(TableEncoder.sqlInList(block.flatMap { $0 }, numbers: np), forType: .string)
            return
        }
        guard let format = TextTableFormat(rawValue: key) else { return }
        let name = SQLDatabase.tableName((document.displayName as NSString).deletingPathExtension)
        let text = TableEncoder.string(format, headers: headers, rows: block, numbers: np, tableName: name)
        pb.setString(text, forType: .string)
        // rich paste into Mail, Pages, Word …
        if format == .html { pb.setString(text, forType: .html) }
    }
}
