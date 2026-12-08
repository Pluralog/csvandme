import AppKit

/// NSTableView ohne eigene Zeilenauswahl: Maus und Tastatur gehen an den
/// Controller, der eine zellbasierte Auswahl führt.
final class GridTableView: NSTableView {
    weak var controller: GridViewController?

    override var acceptsFirstResponder: Bool { true }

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
        controller.mouseSelect(pos, extend: shift, add: cmd)

        // Ziehen erweitert die Auswahl (mit Autoscroll).
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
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

    // NSTableView sperrt „Alles auswählen“ ohne allowsMultipleSelection —
    // die Auswahl führt hier aber der Controller.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(selectAll(_:)) { return controller != nil && numberOfColumns > 0 }
        return super.validateUserInterfaceItem(item)
    }

    // Keine eingebaute Typeahead-Suche (würde Zeilen „auswählen“).
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
}
