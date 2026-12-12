import AppKit
import CMCore

/// Marks XLSX/ODS/XML/JSON as imported after opening (see CSVDocument) and creates new documents
/// (⌘N, “New from Clipboard”). Must be created before `NSApplication.shared` so it becomes the
/// shared controller.
final class DocumentController: NSDocumentController {
    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        let doc = try super.makeDocument(withContentsOf: url, ofType: typeName)
        (doc as? CSVDocument)?.didOpen(from: url)
        return doc
    }

    /// ⌘N. The model is set up here and not in `CSVDocument.init()`: window restoration also
    /// creates documents via `init()` and relies on `model == nil` to re-import originals.
    override func openUntitledDocumentAndDisplay(_ displayDocument: Bool) throws -> NSDocument {
        try openNew(displayDocument) { $0.setUpBlank() }
    }

    private func openNew(_ display: Bool, _ setUp: (CSVDocument) -> Void) throws -> NSDocument {
        let doc = try makeUntitledDocument(ofType: defaultType ?? CSVDocument.csvType)
        if let csv = doc as? CSVDocument { setUp(csv) }
        addDocument(doc)
        doc.makeWindowControllers()
        if display { doc.showWindows() }
        return doc
    }

    // MARK: New from Clipboard

    private static let tsvType = NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text")

    /// Table text from the general pasteboard (see `PastedTable.text`).
    static func clipboardTable() -> String? {
        let pb = NSPasteboard.general
        return PastedTable.text(tsv: pb.string(forType: tsvType),
                                html: pb.string(forType: .html),
                                plain: pb.string(forType: .string))
    }

    private static var clipboardHasText: Bool {
        NSPasteboard.general.availableType(from: [tsvType, .html, .string]) != nil
    }

    @objc func csvNewFromClipboard(_ sender: Any?) {
        guard let text = Self.clipboardTable() else {
            NSSound.beep()
            return
        }
        let titles = NSPasteboard.general.string(forType: GridViewController.titleRowType) != nil
        do {
            let doc = try openNew(true) { $0.setUp(pastedText: text, firstRowIsTitles: titles) }
            // The content exists only in memory: closing asks to save, autosave keeps it.
            doc.updateChangeCount(.changeDone)
        } catch {
            presentError(error)
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(csvNewFromClipboard(_:)) { return Self.clipboardHasText }
        return super.validateUserInterfaceItem(item)
    }
}
