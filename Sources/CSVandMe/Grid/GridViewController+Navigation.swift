import AppKit
import CMCore

/// Navigation in large tables: Go to row/column (⌘J) and frozen columns.
extension GridViewController {
    // MARK: Frozen columns

    func isFrozen(_ vc: Int) -> Bool { vc < frozenColumns }

    /// Hides the frozen columns in the table and lets the ruler draw them.
    func applyFrozenColumns() {
        let n = max(0, min(frozenColumns, model.columnCount - 1))
        frozenColumns = n
        for (i, c) in table.tableColumns.enumerated() { c.isHidden = i < n }
        ruler.frozenWidths = (0..<n).map { table.tableColumns[$0].width }
        ruler.updateThickness(rowCount: model.rowCount)
        frozenHeader.isHidden = n == 0
        scrollView.tile()
        ruler.needsDisplay = true
        frozenHeader.needsDisplay = true
    }

    /// View → “Freeze Columns up to Here”: all columns up to and including the cursor's.
    @objc func csvFreezeColumns(_ sender: Any?) {
        endEditing(commit: true)
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col ?? 0
        guard vc + 1 < model.columnCount else { NSSound.beep(); return }
        frozenColumns = vc + 1
        applyFrozenColumns()
        table.scroll(NSPoint(x: 0, y: table.visibleRect.minY))
    }

    @objc func csvUnfreezeColumns(_ sender: Any?) {
        endEditing(commit: true)
        frozenColumns = 0
        applyFrozenColumns()
    }

    /// Frame of a cell and the view it is drawn in (frozen columns: the ruler).
    func cellFrame(_ p: CellPos) -> (rect: NSRect, view: NSView) {
        if isFrozen(p.col) { return (ruler.frozenCellRect(row: p.row, col: p.col), ruler) }
        return (table.frameOfCell(atColumn: p.col, row: p.row), table)
    }

    /// Anchor for popovers below a column header.
    func columnAnchor(_ vc: Int) -> (rect: NSRect, view: NSView) {
        if isFrozen(vc) {
            let r = ruler.frozenCellRect(row: max(0, table.rows(in: table.visibleRect).location), col: vc)
            return (NSRect(x: r.minX, y: r.minY, width: r.width, height: 1), ruler)
        }
        let col = table.rect(ofColumn: vc)
        // visibleRect.minY is negative (the clip view extends under the header).
        return (NSRect(x: col.minX, y: max(0, table.visibleRect.minY), width: col.width, height: 1), table)
    }

    /// Click on a frozen column header (`FrozenHeaderView`).
    func frozenHeaderClicked(viewColumn vc: Int, event: NSEvent) {
        view.window?.makeFirstResponder(table)
        if event.clickCount == 2 {
            headerDoubleClicked(viewColumn: vc)
            return
        }
        let flags = event.modifierFlags
        if flags.contains(.shift), let a = selection.anchor?.col {
            setSelection { $0.selectColumns(min(a, vc)...max(a, vc), rowCount: model.rowCount) }
        } else {
            setSelection { $0.selectColumns(vc...vc, rowCount: model.rowCount, adding: flags.contains(.command)) }
        }
    }

    // MARK: Go to (⌘J)

    /// One dialog for both: a row number and/or a column (title or letter, with completion — handy
    /// with hundreds of columns).
    @objc func csvGoTo(_ sender: Any?) {
        endEditing(commit: true)
        guard let window = view.window, model.columnCount > 0 else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Go To")
        alert.informativeText = String(localized: "Enter a row number, a column, or both.")
        let rowField = NSTextField(string: "")
        rowField.placeholderString = String(localized: "Row, e.g. 1500")
        let colBox = NSComboBox()
        colBox.completes = true
        colBox.numberOfVisibleItems = 15
        colBox.placeholderString = String(localized: "Column title or letter")
        colBox.addItems(withObjectValues: (0..<model.columnCount).map(model.header))
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "Row:")), rowField],
            [NSTextField(labelWithString: String(localized: "Column:")), colBox],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame = NSRect(x: 0, y: 0, width: 300, height: 56)
        rowField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        colBox.widthAnchor.constraint(equalToConstant: 220).isActive = true
        alert.accessoryView = grid
        alert.addButton(withTitle: String(localized: "Go"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = rowField
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            self.goTo(row: rowField.stringValue, column: colBox.stringValue)
        }
    }

    func goTo(row rowText: String, column colText: String) {
        let cur = selection.cursor ?? CellPos(row: 0, col: 0)
        var target = cur
        let digits = rowText.filter(\.isNumber)
        if !digits.isEmpty, let n = Int(digits) {
            target.row = max(0, min(n - 1, max(0, model.rowCount - 1)))
        }
        let c = colText.trimmingCharacters(in: .whitespaces)
        if !c.isEmpty {
            guard let vc = findColumn(c) else { NSSound.beep(); return }
            target.col = vc
        }
        setSelection { $0.select(target) }
        if isFrozen(target.col) { table.scrollRowToVisible(target.row) } else { scrollToVisible(target) }
    }

    /// Exact title, then letter (A, B, … AA), then prefix, then contained — case-insensitive.
    func findColumn(_ text: String) -> Int? {
        let titles = (0..<model.columnCount).map(model.header)
        let t = text.lowercased()
        if let i = titles.firstIndex(where: { $0.lowercased() == t }) { return i }
        if text.allSatisfy({ $0.isASCII && $0.isLetter }), text.count <= 3,
           let i = (0..<model.columnCount).first(where: { ColumnLetters.name($0) == text.uppercased() }) {
            return i
        }
        if let i = titles.firstIndex(where: { $0.lowercased().hasPrefix(t) }) { return i }
        return titles.firstIndex { $0.lowercased().contains(t) }
    }

    // MARK: End of the table

    /// Last row in view, cursor on it (“Follow End of File”).
    func scrollToEnd() {
        guard model.rowCount > 0 else { return }
        let last = model.rowCount - 1
        setSelection { $0.select(CellPos(row: last, col: $0.cursor?.col ?? 0)) }
        table.scrollRowToVisible(last)
    }
}
