import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Cell editing (overlay text field), clearing cells.
extension GridViewController {
    // MARK: Bearbeiten

    func beginEditing(at p: CellPos, initial: String? = nil, raw: Bool = false) {
        guard p.row <= model.rowCount, p.col < model.columnCount else { return }
        #if WIKIDATA
        // Wikidata cell: candidate popover instead of a text field (typing overwrites as usual)
        if !raw, initial == nil, p.row < model.rowCount, WDCell.isCell(model.value(p.row, p.col)) {
            endEditing(commit: true)
            showCandidatePopover(at: p)
            return
        }
        #endif
        if isNewRow(p.row) && document.isIndexing {
            NSSound.beep() // only after indexing — otherwise the row numbers collide
            return
        }
        endEditing(commit: true)
        setSelection { $0.select(p) }
        scrollToVisible(p)
        let (frame, host) = cellFrame(p)
        let f = NSTextField(frame: frame.insetBy(dx: -1, dy: -1))
        f.font = Theme.gridFont
        f.stringValue = initial ?? cellValue(p.row, p.col)
        f.delegate = self
        f.focusRingType = .exterior
        f.isBordered = true
        f.drawsBackground = true
        f.backgroundColor = .textBackgroundColor
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.lineBreakMode = .byClipping
        if rightAligned.contains(model.sourceColumn(p.col)) { f.alignment = .right }
        editing = p
        editor = f
        host.addSubview(f)
        view.window?.makeFirstResponder(f)
        if initial != nil, let ed = f.currentEditor() {
            ed.selectedRange = NSRange(location: (f.stringValue as NSString).length, length: 0)
        }
        updateSelectionDisplay()
    }

    @objc func editCell(_ sender: Any?) {
        if let c = selection.cursor { beginEditing(at: c) }
    }

    func endEditing(commit: Bool) {
        guard let f = editor, let p = editing else { return }
        editor = nil
        editing = nil
        let value = f.stringValue
        f.delegate = nil
        f.removeFromSuperview()
        if commit, isNewRow(p.row), p.col < model.columnCount, !value.isEmpty {
            // entry in the empty row → create a new row (one undo step)
            let sc = model.sourceColumn(p.col)
            document.undoGroup(String(localized: "Add Row")) {
                document.appendRows(1)
                document.setCells([(model.sourceRow(p.row), sc, value)], actionName: String(localized: "Add Row"))
            }
        } else if commit, p.row < model.rowCount, p.col < model.columnCount, value != model.value(p.row, p.col) {
            document.setCells([(model.sourceRow(p.row), model.sourceColumn(p.col), value)], actionName: String(localized: "Edit Cell"))
        }
        view.window?.makeFirstResponder(table)
        updateSelectionDisplay()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard let p = editing else { return false }
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            endEditing(commit: true)
            let col = entryStartCol ?? p.col
            entryStartCol = nil
            setSelection { $0.select(CellPos(row: min(p.row + 1, model.rowCount), col: col)) }
            return true
        case #selector(NSResponder.insertTab(_:)):
            if entryStartCol == nil { entryStartCol = p.col }
            endEditing(commit: true)
            setSelection { $0.select(CellPos(row: p.row, col: min(p.col + 1, max(0, model.columnCount - 1)))) }
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            if entryStartCol == nil { entryStartCol = p.col }
            endEditing(commit: true)
            setSelection { $0.select(CellPos(row: p.row, col: max(p.col - 1, 0))) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            endEditing(commit: false)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // focus moved elsewhere (click outside) → commit
        if editor != nil && (obj.object as? NSTextField) === editor { endEditing(commit: true) }
    }

    /// Selected data cells (without the empty new row).
    func selectedCells() -> [(Int, Int)] {
        var seen = Set<Int64>()
        var out: [(Int, Int)] = []
        for rr in selection.ranges {
            for r in rr.rows where r < model.rowCount {
                for c in rr.cols where seen.insert(Int64(r) << 20 | Int64(c)).inserted {
                    out.append((r, c))
                }
            }
        }
        return out
    }

    func clearSelectedCells() {
        let changes = selectedCells().compactMap { (r, c) -> (row: Int, col: Int, value: String?)? in
            model.value(r, c).isEmpty ? nil : (model.sourceRow(r), model.sourceColumn(c), "")
        }
        document.setCells(changes, actionName: String(localized: "Clear Contents"))
    }

    @objc func delete(_ sender: Any?) { clearSelectedCells() }
}
