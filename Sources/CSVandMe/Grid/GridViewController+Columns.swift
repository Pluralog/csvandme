import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Column titles, insert/hide/show columns, widths, font size.
extension GridViewController {
    // MARK: Rows/columns

    @objc func deleteSelectedRows(_ sender: Any?) {
        let rows = selection.rowSet.filteredIndexSet { $0 < model.rowCount }
        guard !rows.isEmpty else { return }
        let first = rows.first!
        document.deleteRows(rows)
        setSelection { $0.select(CellPos(row: min(first, max(0, model.rowCount - 1)), col: $0.cursor?.col ?? 0)) }
    }

    @objc func deleteSelectedColumns(_ sender: Any?) {
        let cols = selection.columnSet
        guard !cols.isEmpty else { return }
        let first = cols.first!
        document.deleteColumns(cols)
        setSelection { $0.select(CellPos(row: $0.cursor?.row ?? 0, col: min(first, max(0, model.columnCount - 1)))) }
    }

    @objc func renameColumn(_ sender: Any?) {
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col
        if let vc { renameColumn(viewColumn: vc) }
    }

    func renameColumn(viewColumn vc: Int) {
        guard vc < model.columnCount, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Edit Column Title")
        let field = NSTextField(string: model.header(vc))
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Apply"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn, vc < self.model.columnCount else { return }
            let old = self.model.header(vc)
            guard field.stringValue != old else { return }
            self.document.recordStep(.rename(.init(column: old, to: field.stringValue)))
            self.document.setHeader(sourceColumn: self.model.sourceColumn(vc), to: field.stringValue)
        }
    }

    @objc func autosizeColumns(_ sender: Any?) {
        let rows = table.rows(in: table.visibleRect)
        for (vc, col) in table.tableColumns.enumerated() {
            let values = (rows.location..<(rows.location + rows.length)).map { cellValue($0, vc) }
            col.width = estimateWidth(header: model.header(vc), values: values)
            widths[sourceColumn(of: col)] = col.width
        }
    }

    // MARK: Insert, hide, show columns

    @objc func csvInsertColumnLeft(_ sender: Any?) { insertEmptyColumn(left: true, sender) }
    @objc func csvInsertColumnRight(_ sender: Any?) { insertEmptyColumn(left: false, sender) }

    func insertEmptyColumn(left: Bool, _ sender: Any?) {
        endEditing(commit: true)
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col ?? (model.columnCount - 1)
        let title = uniqueColumnTitle(String(localized: "New Column"))
        let after = left ? (vc > 0 ? model.header(vc - 1) : nil) : (vc < model.columnCount ? model.header(vc) : nil)
        document.recordStep(.addColumn(.init(title: title, after: after)))
        let c = document.insertColumns(at: left ? vc : vc + 1, titles: [title])[0]
        guard let nv = model.viewColumn(forSource: c) else { return }
        setSelection { $0.selectColumns(nv...nv, rowCount: model.rowCount) }
        table.scrollColumnToVisible(nv)
        // Titel gleich vergeben lassen
        if model.hasHeaderRow { renameColumn(viewColumn: nv) }
    }

    /// “Title”, “Title 2”, … — not yet taken (also not by hidden ones).
    func uniqueColumnTitle(_ base: String) -> String { model.uniqueTitle(base) }

    /// Hide the selected columns (or the one from the context menu) — view only, they are kept when
    /// saving.
    @objc func csvHideColumns(_ sender: Any?) {
        endEditing(commit: true)
        var cols = selection.columnSet
        if let vc = (sender as? NSMenuItem)?.representedObject as? Int, !cols.contains(vc) { cols = IndexSet(integer: vc) }
        let src = Set(cols.compactMap { $0 < model.columnCount ? model.sourceColumn($0) : nil })
        guard !src.isEmpty, src.count < model.columnCount else { NSSound.beep(); return }
        model.hideColumns(src)
        columnsVisibilityChanged()
    }

    @objc func csvShowColumn(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? Int else { return }
        model.showColumns([c])
        columnsVisibilityChanged()
    }

    @objc func csvShowAllColumns(_ sender: Any?) {
        model.showColumns(model.hiddenColumns)
        columnsVisibilityChanged()
    }

    func columnsVisibilityChanged() {
        setSelection { $0.clear() }
        modelDidChange(resetColumns: true)
        // filters on hidden columns don't apply → filter again
        if !model.filters.isEmpty { document.runPipeline() }
    }

    /// Submenu “Hidden Columns” (nil if there are none).
    func hiddenColumnsMenuItem() -> NSMenuItem? {
        guard !model.hiddenColumns.isEmpty else { return nil }
        let sub = NSMenu()
        for c in model.columnOrder where model.hiddenColumns.contains(c) {
            sub.addItem(menuItem(model.title(forSource: c), #selector(csvShowColumn(_:)), c))
        }
        sub.addItem(.separator())
        sub.addItem(menuItem(String(localized: "Show All"), #selector(csvShowAllColumns(_:)), nil))
        let item = NSMenuItem(title: String(localized: "Hidden Columns (\(model.hiddenColumns.count))"), action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }


    // MARK: Font size

    @objc func increaseFontSize(_ sender: Any?) { setFontSize(Theme.gridFontSize + 1) }
    @objc func decreaseFontSize(_ sender: Any?) { setFontSize(Theme.gridFontSize - 1) }
    @objc func resetFontSize(_ sender: Any?) { setFontSize(12) }

    func setFontSize(_ s: CGFloat) {
        UserDefaults.standard.set(Double(min(max(s, 9), 24)), forKey: "gridFontSize")
    }


    // MARK: Doppelklick im Spaltenkopf

    /// Sorts by the column: text A–Z, numbers/dates descending (largest first). Another
    /// double-click reverses the direction.
    func headerDoubleClicked(viewColumn vc: Int) {
        guard vc < model.columnCount, !document.isIndexing else { NSSound.beep(); return }
        let sc = model.sourceColumn(vc)
        if model.sortKeys.count == 1, let cur = model.sortKeys.first, cur.column == sc {
            sort(sourceColumn: sc, ascending: !cur.ascending)
            return
        }
        let kind = ColumnTyper.kind(model.pipelineInput(), column: sc)
        sort(sourceColumn: sc, ascending: kind == .text)
    }

    /// Double-click on the column divider: left column as wide as its longest text. Up to 100,000
    /// rows immediately, otherwise in the background.
    func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard column < model.columnCount else { return tableView.tableColumns[column].width }
        let vc = column
        let n = model.rowCount
        let reader = model.reader()
        let headerWidth = headerFitWidth(vc)
        if n <= 100_000 {
            let w = max(headerWidth, measure(Self.longestValues(reader, column: vc, rows: n, token: nil) ?? []))
            widths[model.sourceColumn(vc)] = w
            return w
        }
        fitToken?.cancel()
        let token = CancelToken()
        fitToken = token
        let col = tableView.tableColumns[column]
        let sc = model.sourceColumn(vc)
        state.busy = String(localized: "Measuring column width…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let longest = Self.longestValues(reader, column: vc, rows: n, token: token)
            DispatchQueue.main.async {
                guard let self, self.fitToken === token, let longest else { return }
                self.state.busy = nil
                let w = max(headerWidth, self.measure(longest))
                col.width = w
                self.widths[sc] = w
            }
        }
        return col.width
    }

    /// The longest values (by characters) as candidates — only this handful is measured, not every
    /// row.
    nonisolated private static func longestValues(_ reader: CellReader, column: Int, rows: Int, token: CancelToken?) -> [String]? {
        let k = 30
        var top: [(Int, String)] = []
        var minLen = 0
        for r in 0..<rows {
            if r & 0xFFF == 0, token?.isCancelled == true { return nil }
            let v = reader.value(r, column)
            // Wikidata cells by the displayed text, not by the JSON
            let len = WDCell.isCell(v) ? CellDisplay.text(v).utf16.count + 8 : v.utf16.count
            if len == 0 || (top.count >= k && len <= minLen) { continue }
            if top.count >= k, let i = top.indices.min(by: { top[$0].0 < top[$1].0 }) { top.remove(at: i) }
            top.append((len, v))
            minLen = top.map(\.0).min() ?? 0
        }
        return top.map(\.1)
    }

    func measure(_ values: [String]) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.gridFont]
        var w: CGFloat = 0
        for v in values {
            #if WIKIDATA
            if let c = WDCell.parse(v) {
                w = max(w, GridCellView.wikidataFitWidth(c) - 14)
                continue
            }
            #else
            let v = WDCell.isCell(v) ? CellDisplay.text(v) : v
            #endif
            // the way the cell draws it (line breaks as ⏎)
            let display = v.replacingOccurrences(of: "\r\n", with: " ⏎ ").replacingOccurrences(of: "\n", with: " ⏎ ")
            w = max(w, (display as NSString).size(withAttributes: attrs).width)
        }
        return min(ceil(w) + 14, 1500)
    }

    func headerFitWidth(_ vc: Int) -> CGFloat {
        let font = NSFont.systemFont(ofSize: max(11, Theme.gridFontSize - 0.5), weight: .semibold)
        let title = (model.header(vc) as NSString).size(withAttributes: [.font: font]).width
        let sorted = model.sortKeys.contains { $0.column == model.sourceColumn(vc) } ? 13.0 : 0
        return ceil(title) + GridHeaderCell.buttonWidth + 18 + sorted
    }
}
