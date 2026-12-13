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

    /// Any document that opens (panel, Finder, Dock, restoration) replaces the welcome window.
    override func addDocument(_ document: NSDocument) {
        super.addDocument(document)
        WelcomeWindow.close()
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

    /// New untitled document holding a result table (marked as edited: it exists only in memory).
    @discardableResult
    func openNewTable(rows: [[String]], name: String, localeIdentifier: String) -> NSDocument? {
        do {
            let doc = try openNew(true) { $0.setUp(rows: rows, name: name, localeIdentifier: localeIdentifier) }
            doc.updateChangeCount(.changeDone)
            return doc
        } catch {
            presentError(error)
            return nil
        }
    }

    /// New untitled document from a CSV file written by the app (the file may be deleted afterwards:
    /// the document maps a clone).
    @discardableResult
    func openNewTable(textFile url: URL, name: String, edited: Bool = true) -> NSDocument? {
        do {
            var failure: Error?
            let doc = try openNew(true) { d in
                do { try d.setUp(textFile: url, name: name) } catch { failure = error; d.setUpBlank() }
            }
            if let failure {
                doc.close()
                throw failure
            }
            if edited { doc.updateChangeCount(.changeDone) }
            return doc
        } catch {
            presentError(error)
            return nil
        }
    }

    // MARK: Append files (2.2)

    /// Stacks several files (or the files of folders) into a new table; columns are matched by title.
    @objc func csvAppendFiles(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = GridViewController.tableContentTypes
        panel.message = String(localized: "Choose the files to append (or folders with such files).")
        panel.prompt = String(localized: "Append")
        guard panel.runModal() == .OK else { return }
        let files = TableAppend.expand(panel.urls)
        guard files.count > 1 else {
            let a = NSAlert()
            a.messageText = String(localized: "Choose at least two files.")
            a.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Append \(files.count) files?")
        alert.informativeText = String(localized: "Columns are matched by their title; columns missing in a file stay empty.")
        let check = NSButton(checkboxWithTitle: String(localized: "Add a column with the file name"), target: nil, action: nil)
        check.state = .on
        alert.accessoryView = check
        alert.addButton(withTitle: String(localized: "Append"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let sourceColumn = check.state == .on ? String(localized: "Source file") : nil
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try TableAppend.run(files: files, to: out, sourceColumn: sourceColumn) }
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: out) }
                switch r {
                case .success(let res):
                    self.openNewTable(textFile: out, name: String(localized: "Appended (\(res.parts.count) files)"))
                case .failure(let e):
                    self.presentError(e)
                }
            }
        }
    }

    // MARK: Services menu (5.3)

    /// Table text from a pasteboard (services hand over their own pasteboard).
    static func table(from pb: NSPasteboard) -> String? {
        PastedTable.text(tsv: pb.string(forType: tsvType), html: pb.string(forType: .html), plain: pb.string(forType: .string))
    }

    /// Services → “Open as Table in CSVandMe”: the selected text of any app as a new table.
    @objc func openSelectionAsTable(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = Self.table(from: pboard) else {
            error.pointee = String(localized: "The selection contains no text.") as NSString
            return
        }
        NSApp.activate()
        do {
            let doc = try openNew(true) { $0.setUp(pastedText: text) }
            doc.updateChangeCount(.changeDone)
        } catch {
            presentError(error)
        }
    }

    // MARK: New from Clipboard

    private static let tsvType = NSPasteboard.PasteboardType("public.utf8-tab-separated-values-text")

    /// Table text from the general pasteboard (see `PastedTable.text`).
    static func clipboardTable() -> String? {
        table(from: NSPasteboard.general)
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
