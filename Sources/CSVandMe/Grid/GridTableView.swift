import AppKit

/// NSTableView without its own row selection: mouse and keyboard go to the controller, which keeps
/// a cell-based selection.
final class GridTableView: NSTableView {
    weak var controller: GridViewController?

    override var acceptsFirstResponder: Bool { true }

    /// Split view: the focused pane drives the status bar and the dialogs.
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        // While quitting, a closing popover (AutoFilter) hands the focus back to the table after
        // the document is gone — the controller's unowned `document` would crash.
        if ok, !AppDelegate.isTerminating { controller?.becameActive() }
        return ok
    }

    private func cell(at event: NSEvent, clamp: Bool) -> CellPos? {
        let p = convert(event.locationInWindow, from: nil)
        var r = row(at: p)
        var c = column(at: p)
        if clamp {
            if r < 0 { r = p.y < 0 ? 0 : numberOfRows - 1 }
            if c < 0 { c = p.x < 0 ? 0 : numberOfColumns - 1 }
        }
        guard r >= 0, c >= 0 else { return nil }
        return CellPos(row: r, col: c)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let controller, let pos = cell(at: event, clamp: false) else { return }
        if event.clickCount == 2 {
            controller.beginEditing(at: pos)
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        let cmd = event.modifierFlags.contains(.command)
        #if WIKIDATA
        // Click on a QID, ✓/✓✓ or “Search…” (Wikidata cell) — only without dragging.
        var cellAction: WDCellAction?
        if !shift && !cmd, let v = view(atColumn: pos.col, row: pos.row, makeIfNecessary: false) as? GridCellView {
            cellAction = v.action(at: v.convert(event.locationInWindow, from: nil))
        }
        #endif
        controller.mouseSelect(pos, extend: shift, add: cmd)

        // Dragging extends the selection (with autoscroll).
        let start = event.locationInWindow
        var dragged = false
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp {
                #if WIKIDATA
                if !dragged, let cellAction { controller.performWikidataAction(cellAction, at: pos) }
                #endif
                break
            }
            if !dragged && hypot(e.locationInWindow.x - start.x, e.locationInWindow.y - start.y) < 4 { continue }
            dragged = true
            autoscroll(with: e)
            if let p = cell(at: e, clamp: true) { controller.dragSelect(to: p) }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller, let pos = cell(at: event, clamp: false) else { return nil }
        return controller.cellContextMenu(at: pos)
    }

    override func keyDown(with event: NSEvent) {
        if controller?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func selectAll(_ sender: Any?) { controller?.selectAllCells(sender) }

    // NSTableView disables “Select All” without allowsMultipleSelection — but here the controller
    // owns the selection.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(selectAll(_:)) { return controller != nil && numberOfColumns > 0 }
        return super.validateUserInterfaceItem(item)
    }

    // No built-in typeahead search (it would “select” rows).
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
}

