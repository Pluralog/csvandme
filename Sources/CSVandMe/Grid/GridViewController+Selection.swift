import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Cell selection and keyboard navigation.
extension GridViewController {
    // MARK: Auswahl

    func setSelection(_ change: (inout GridSelection) -> Void) {
        let old = selection
        change(&selection)
        guard selection != old else { return }
        if let c = selection.cursor, old.cursor != c {
            scrollToVisible(c)
            announceCursor(c)
        }
        #if WIKIDATA
        if selection.cursor?.col != old.cursor?.col { updateWikidataCursorColumn() }
        #endif
        updateSelectionDisplay()
        updateHeaderIndicators()
        updateStats()
    }

    func mouseSelect(_ p: CellPos, extend: Bool, add: Bool) {
        entryStartCol = nil
        endEditing(commit: true)
        setSelection { s in
            if extend { s.extend(to: p) } else { s.select(p, adding: add) }
        }
    }

    func dragSelect(to p: CellPos) {
        setSelection { $0.extend(to: p) }
    }

    func selectRows(_ rows: ClosedRange<Int>, adding: Bool, replacingLast: Bool = false, anchorRow: Int) {
        endEditing(commit: true)
        setSelection {
            $0.selectRows(rows, columnCount: model.columnCount, adding: adding, replacingLast: replacingLast, anchorRow: anchorRow)
        }
        ruler.needsDisplay = true
    }

    /// ⌘-click on a row number: toggles the row — removes it if it is selected completely and other
    /// cells stay selected, otherwise adds it. Returns true if the row was removed.
    func toggleRow(_ r: Int) -> Bool {
        endEditing(commit: true)
        if selection.isWholeRowSelected(r, columnCount: model.columnCount) {
            var removed = false
            setSelection { removed = $0.deselectRow(r) }
            ruler.needsDisplay = true
            return removed   // the only selected row stays selected
        }
        selectRows(r...r, adding: true, anchorRow: r)
        return false
    }

    @objc func selectAllCells(_ sender: Any?) {
        setSelection { $0.selectAll(rowCount: model.rowCount, columnCount: model.columnCount) }
    }

    /// VoiceOver: the custom grid has no row selection, so announce column, row and value.
    func announceCursor(_ p: CellPos) {
        guard NSWorkspace.shared.isVoiceOverEnabled, p.col < model.columnCount else { return }
        let raw = cellValue(p.row, p.col)
        let value = raw.isEmpty ? String(localized: "empty") : (WDCell.isCell(raw) ? CellDisplay.text(raw) : raw)
        let text = isNewRow(p.row)
            ? String(localized: "\(model.header(p.col)), new row")
            : String(localized: "\(model.header(p.col)), row \(p.row + 1): \(value)")
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func scrollToVisible(_ p: CellPos) {
        guard p.row < table.numberOfRows, p.col < table.numberOfColumns else { return }
        table.scrollRowToVisible(p.row)
        if !isFrozen(p.col) { scrollColumnToVisible(p.col) }
    }

    /// Like `NSTableView.scrollColumnToVisible`, but keeps the column out from under the row ruler.
    func scrollColumnToVisible(_ col: Int) {
        guard col >= 0, col < table.numberOfColumns, !isFrozen(col) else { return }
        scrollView.scrollHorizontallyToVisible(table.rect(ofColumn: col))
    }

    func updateSelectionDisplay() {
        let rows = table.rows(in: table.visibleRect)
        let cols = table.columnIndexes(in: table.visibleRect)
        guard rows.length > 0 else { ruler.needsDisplay = true; return }
        for r in rows.location..<(rows.location + rows.length) {
            for c in cols {
                guard let v = table.view(atColumn: c, row: r, makeIfNecessary: false) as? GridCellView else { continue }
                v.isSelected = selection.contains(r, c)
                v.isCursor = selection.cursor == CellPos(row: r, col: c) && editing == nil
            }
        }
        ruler.needsDisplay = true
    }

    // MARK: Tastatur

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shift = flags.contains(.shift)
        let cmd = flags.contains(.command)
        let opt = flags.contains(.option)
        guard let cur = selection.cursor ?? (model.columnCount > 0 ? CellPos(row: 0, col: 0) : nil) else { return false }
        // last row = the empty new row
        let maxRow = model.rowCount, maxCol = model.columnCount - 1
        let page = max(1, Int(table.visibleRect.height / table.rowHeight) - 1)

        func move(_ dr: Int, _ dc: Int, jump: Bool = false) {
            var p = cur
            if jump {
                if dr < 0 { p.row = 0 } else if dr > 0 { p.row = maxRow }
                if dc < 0 { p.col = 0 } else if dc > 0 { p.col = maxCol }
            } else {
                p.row = min(max(0, p.row + dr), maxRow)
                p.col = min(max(0, p.col + dc), maxCol)
            }
            setSelection { s in if shift { s.extend(to: p) } else { s.select(p) } }
        }

        // ⇥ (and typing/↩) keep the start column, everything else forgets it.
        switch event.specialKey {
        case .tab?, .backTab?:
            if entryStartCol == nil { entryStartCol = cur.col }
        case .carriageReturn?, .enter?, nil:
            break
        default:
            entryStartCol = nil
        }

        switch event.specialKey {
        case .upArrow?: move(-1, 0, jump: cmd); return true
        case .downArrow?: move(1, 0, jump: cmd); return true
        case .leftArrow?: move(0, -1, jump: cmd); return true
        case .rightArrow?: move(0, 1, jump: cmd); return true
        case .pageUp?: move(-page, 0); return true
        case .pageDown?: move(page, 0); return true
        case .home?: move(-1, 0, jump: true); return true
        case .end?: move(1, 0, jump: true); return true
        case .tab?: move(0, 1); return true
        case .backTab?: move(0, -1); return true
        case .carriageReturn?, .enter?:
            if shift { move(-1, 0) } else { beginEditing(at: cur) }
            return true
        case .delete?, .deleteForward?:
            if cmd || opt { return false } // ⌘⌫/⌥⌘⌫ → menu
            clearSelectedCells()
            return true
        default: break
        }
        if event.keyCode == 53 { // Esc
            if !findHost.isHidden { hideFindBar() }
            return true
        }
        // typing starts editing
        if !cmd && !flags.contains(.control), let chars = event.characters, !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
            beginEditing(at: cur, initial: chars)
            return true
        }
        return false
    }
}
