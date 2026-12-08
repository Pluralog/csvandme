import AppKit
import CMCore
import UniformTypeIdentifiers

/// Ein geöffnetes Dokument. CSV/TSV/TXT werden beim Sichern überschrieben;
/// XLSX/ODS/XML gelten als importiert (fileURL = nil), ⌘S führt dort zu
/// „Sichern unter …“ und die Originaldatei bleibt unberührt.
@objc(CSVDocument)
final class CSVDocument: NSDocument {
    enum Source {
        case text(TextSource)
        case workbook(WorkbookSource)
    }

    private(set) var source: Source?
    private(set) var inputKind: InputKind = .text
    private(set) var dialect = Dialect()
    private(set) var sheetIndex = 0
    private(set) var model: TableModel!

    /// Dialekt für das nächste Überschreiben (nach „Sichern unter“ ggf. anders).
    private var saveDialect: Dialect?
    private var saveFormat: OutputFormat = .csv
    /// Bei importierten Dateien: Name/Ort des Originals.
    private(set) var importedName: String?
    private(set) var originalURL: URL?
    /// QuickStatements-Schema — liegt als `‹Datei›.wikidata.json` neben der Tabelle.
    private(set) var qsSchema: QSSchema?

    var state: DocumentState!
    weak var grid: GridViewController?
    private var indexToken: CancelToken?
    fileprivate var saveAccessory: SaveAccessory?

    static let csvType = "public.comma-separated-values-text"

    override init() {
        super.init()
        hasUndoManager = true
    }

    override class var autosavesInPlace: Bool { true }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }

    /// Vom DocumentController direkt nach dem Öffnen aufgerufen (der
    /// Initializer ist in Swift nicht überschreibbar).
    func didOpen(from url: URL) {
        if !inputKind.isOverwritable {
            importedName = url.deletingPathExtension().lastPathComponent
            originalURL = url
            fileURL = nil
            fileType = Self.csvType
            fileModificationDate = nil
        } else {
            originalURL = url
        }
    }

    override var displayName: String! {
        get { fileURL == nil ? (importedName ?? super.displayName) : super.displayName }
        set { super.displayName = newValue }
    }

    // MARK: Lesen

    override func read(from url: URL, ofType typeName: String) throws {
        let kind = InputKind.detect(url)
        inputKind = kind
        qsSchema = (try? Data(contentsOf: QSSchema.sidecarURL(for: url))).flatMap { try? QSSchema.decode($0) }
        if kind == .text {
            let ts = try TextSource(url: url, fallback: Self.fallbackEncoding)
            source = .text(ts)
            var d = ts.sniffed
            d.localeIdentifier = d.localeIdentifier.isEmpty ? "de_DE" : d.localeIdentifier
            dialect = d
            saveDialect = nil
            saveFormat = url.pathExtension.lowercased() == "tsv" ? .tsv : .csv
            let p = ts.provider(for: d, quickLimit: 5000)
            model = TableModel(source: SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader), dialect: d)
        } else {
            let wb = try WorkbookSource(url: url, kind: kind)
            source = .workbook(wb)
            var base = Dialect()
            base.localeIdentifier = Self.systemLocale
            let s = wb.firstNonEmptySheet(numbers: NumberParser(dialect: base))
            let d = wb.dialect(sheet: s, base: base)
            sheetIndex = s
            dialect = d
            saveFormat = .csv
            model = try makeWorkbookModel(wb, sheet: s, dialect: d)
        }
    }

    private func makeWorkbookModel(_ wb: WorkbookSource, sheet: Int, dialect d: Dialect) throws -> TableModel {
        let rows = try wb.rows(sheet: sheet, numbers: NumberParser(dialect: d))
        let src = SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: d.fromRow, hasHeader: d.hasHeader)
        return TableModel(source: src, dialect: d)
    }

    static var systemLocale: String {
        let l = Locale.current
        if let lang = l.language.languageCode?.identifier, let region = l.region?.identifier {
            return "\(lang)_\(region)"
        }
        return "de_DE"
    }

    static var fallbackEncoding: TextEncoding {
        UserDefaults.standard.string(forKey: "fallbackEncoding").flatMap(TextEncoding.init(rawValue:)) ?? .windows1252
    }

    override func makeWindowControllers() {
        state = DocumentState()
        state.isText = inputKind == .text
        if case .workbook(let wb) = source { state.sheetNames = wb.sheetNames }
        state.setApplied(dialect, sheet: sheetIndex)
        state.apply = { [weak self] d, s in self?.reinterpret(dialect: d, sheet: s) }
        let wc = DocumentWindowController(document: self)
        addWindowController(wc)
        startFullIndexIfNeeded()
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        indexToken?.cancel()
        try super.revert(toContentsOf: url, ofType: typeName)
        state.setApplied(dialect, sheet: sheetIndex)
        grid?.modelDidChange(resetColumns: true)
        startFullIndexIfNeeded()
    }

    // MARK: Hintergrund-Indizierung

    var isIndexing: Bool { indexToken != nil }

    private func startFullIndexIfNeeded() {
        guard let p = model.source.provider as? CSVRowProvider, !p.isComplete else { return }
        indexToken?.cancel()
        let token = CancelToken()
        indexToken = token
        state.busy = "Indiziere …"
        state.progress = 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let idx = TextSource.completeIndex(p, cancel: token) { f in
                DispatchQueue.main.async { if self?.indexToken === token { self?.state.progress = f } }
            }
            DispatchQueue.main.async {
                guard let self, self.indexToken === token, let idx else { return }
                p.replaceIndex(idx)
                self.indexToken = nil
                self.state.busy = nil
                self.state.progress = nil
                self.model.sourceDidGrow()
                self.grid?.modelDidChange(resetColumns: self.model.columnCount != self.grid?.tableColumnCount)
            }
        }
    }

    // MARK: Importoptionen live

    /// Neuer Dialekt/neues Blatt aus dem Inspektor. Bearbeitungen gehen
    /// dabei verloren — nach Rückfrage.
    func reinterpret(dialect d: Dialect, sheet s: Int) {
        let hasEdits = !model.edits.isEmpty || model.hasStructuralChanges || !model.headerEdits.isEmpty
        if hasEdits, let window = windowControllers.first?.window {
            let alert = NSAlert()
            alert.messageText = "Importoptionen ändern?"
            alert.informativeText = "Die Datei wird neu eingelesen. Deine Änderungen an Zellen, Zeilen und Spalten gehen dabei verloren."
            alert.addButton(withTitle: "Neu einlesen")
            alert.addButton(withTitle: "Abbrechen")
            alert.beginSheetModal(for: window) { [weak self] resp in
                guard let self else { return }
                if resp == .alertFirstButtonReturn {
                    self.applyInterpretation(d, sheet: s)
                    self.undoManager?.removeAllActions()
                    self.updateChangeCount(.changeCleared)
                } else {
                    self.state.setApplied(self.dialect, sheet: self.sheetIndex)
                }
            }
        } else {
            applyInterpretation(d, sheet: s)
        }
    }

    private func applyInterpretation(_ newDialect: Dialect, sheet s: Int) {
        indexToken?.cancel()
        indexToken = nil
        state.busy = nil
        state.progress = nil
        var d = newDialect
        d.fromRow = max(1, d.fromRow)
        do {
            switch source {
            case .text(let ts):
                let p = ts.provider(for: d, quickLimit: 5000)
                model = TableModel(source: SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader), dialect: d)
                // Speichern folgt der neuen Interpretation (Trenner/Kodierung).
                saveDialect = nil
            case .workbook(let wb):
                if s != sheetIndex && d == dialect {
                    // Blattwechsel: Kopfzeile neu erkennen
                    d = wb.dialect(sheet: s, base: d)
                }
                model = try makeWorkbookModel(wb, sheet: s, dialect: d)
            case nil:
                return
            }
        } catch {
            presentError(error)
            state.setApplied(dialect, sheet: sheetIndex)
            return
        }
        dialect = d
        sheetIndex = s
        state.setApplied(d, sheet: s)
        grid?.forgetColumnWidths()
        grid?.modelDidChange(resetColumns: true)
        startFullIndexIfNeeded()
    }

    @objc func toggleHeaderRow(_ sender: Any?) {
        var d = dialect
        d.hasHeader.toggle()
        reinterpret(dialect: d, sheet: sheetIndex)
    }

    // MARK: Bearbeiten mit Undo

    /// Setzt Zellen (Quellkoordinaten); nil = Originalwert.
    func setCells(_ changes: [(row: Int, col: Int, value: String?)], actionName: String) {
        guard !changes.isEmpty else { return }
        var undo: [(row: Int, col: Int, value: String?)] = []
        for ch in changes {
            undo.append((ch.row, ch.col, model.setSourceValue(ch.row, ch.col, ch.value)))
        }
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setCells(undo.reversed(), actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        grid?.cellsDidChange(changes.map { ($0.row, $0.col) })
    }

    func setHeader(sourceColumn c: Int, to value: String?) {
        let old = model.setHeader(c, value)
        undoManager?.registerUndo(withTarget: self) { $0.setHeader(sourceColumn: c, to: old) }
        undoManager?.setActionName("Spaltentitel ändern")
        grid?.headersDidChange()
    }

    func setRowState(_ s: RowState, sortKeys: [SortKey]? = nil, actionName: String) {
        let current = model.rows
        let currentKeys = model.sortKeys
        model.restoreRows(s)
        if let sortKeys { model.sortKeys = sortKeys }
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setRowState(current, sortKeys: sortKeys == nil ? nil : currentKeys, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        grid?.modelDidChange(resetColumns: false)
    }

    /// Hängt leere Zeilen an (widerrufbar); liefert ihre Quellindizes.
    @discardableResult
    func appendRows(_ n: Int) -> [Int] {
        guard n > 0 else { return [] }
        let old = model.rows
        let added = (0..<n).map { _ in model.appendRow() }
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: n == 1 ? "Zeile hinzufügen" : "Zeilen hinzufügen")
        return added
    }

    /// Fügt leere Zeilen über/unter einer Ansichtszeile ein (widerrufbar);
    /// liefert ihre Quellindizes.
    @discardableResult
    func insertRows(_ n: Int, at viewRow: Int, below: Bool, actionName: String? = nil) -> [Int] {
        guard n > 0 else { return [] }
        let old = model.rows
        let added = model.insertRows(n, at: viewRow, below: below)
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: actionName ?? (n == 1 ? "Zeile einfügen" : "Zeilen einfügen"))
        return added
    }

    /// Mehrere Änderungen als ein Widerrufen-Schritt.
    func undoGroup(_ name: String, _ body: () -> Void) {
        undoManager?.beginUndoGrouping()
        body()
        undoManager?.setActionName(name)
        undoManager?.endUndoGrouping()
    }

    func deleteRows(_ viewRows: IndexSet) {
        guard !viewRows.isEmpty else { return }
        let old = model.deleteRows(viewRows)
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: viewRows.count == 1 ? "Zeile löschen" : "Zeilen löschen")
    }

    func deleteSourceRows(_ rows: IndexSet, actionName: String) {
        guard !rows.isEmpty else { return }
        let old = model.deleteSourceRows(rows)
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: actionName)
    }

    func setColumns(_ cols: [Int], actionName: String) {
        let current = model.columns
        model.restoreColumns(cols)
        undoManager?.registerUndo(withTarget: self) { $0.setColumns(current, actionName: actionName) }
        undoManager?.setActionName(actionName)
        grid?.modelDidChange(resetColumns: true)
    }

    /// Leere Spalte rechts neben `viewCol`; liefert ihren Quellindex.
    @discardableResult
    func insertColumn(after viewCol: Int, title: String) -> Int {
        insertColumns(at: viewCol + 1, titles: [title])[0]
    }

    /// Leere Spalten ab Ansichtsposition `index`; liefert ihre Quellindizes.
    @discardableResult
    func insertColumns(at index: Int, titles: [String]) -> [Int] {
        let new = titles.map { t -> Int in
            let c = model.reserveColumn()
            model.setHeader(c, t)
            return c
        }
        var cols = model.columns
        cols.insert(contentsOf: new, at: max(0, min(index, cols.count)))
        setColumns(cols, actionName: titles.count == 1 ? "Spalte einfügen" : "Spalten einfügen")
        return new
    }

    func deleteColumns(_ viewCols: IndexSet) {
        guard !viewCols.isEmpty, viewCols.count < model.columnCount else {
            NSSound.beep()
            return
        }
        let cols = model.columns.enumerated().filter { !viewCols.contains($0.offset) }.map(\.element)
        setColumns(cols, actionName: viewCols.count == 1 ? "Spalte löschen" : "Spalten löschen")
    }

    /// Schema ändern (widerrufbar, macht das Dokument „geändert“).
    func setQSSchema(_ s: QSSchema?) {
        guard s != qsSchema else { return }
        let old = qsSchema
        qsSchema = s
        undoManager?.registerUndo(withTarget: self) { $0.setQSSchema(old) }
        undoManager?.setActionName("QuickStatements-Schema ändern")
    }

    /// Schema neben die gesicherte Datei schreiben (auch bei „Sichern unter“ in ein anderes Format).
    private func writeSidecar(next url: URL) {
        guard let s = qsSchema, let data = try? s.encoded() else { return }
        do {
            try data.write(to: QSSchema.sidecarURL(for: url), options: .atomic)
        } catch {
            NSLog("QuickStatements-Schema nicht gesichert: \(error.localizedDescription)")
        }
    }

    // MARK: Sortieren & Filtern (Hintergrund)

    private var pipelineToken: CancelToken?

    /// Sortieren ist eine Datenänderung (bestimmt die Reihenfolge beim
    /// Sichern) und daher widerrufbar; Filter und Suche sind nur Ansicht.
    func applySort(_ keys: [SortKey]) {
        let oldRows = model.rows
        let oldKeys = model.sortKeys
        model.sortKeys = keys
        runPipeline { [weak self] in
            guard let self else { return }
            let newRows = self.model.rows
            self.model.restoreRows(oldRows)
            self.model.sortKeys = oldKeys
            self.setRowState(newRows, sortKeys: keys, actionName: keys.isEmpty ? "Sortierung aufheben" : "Sortieren")
        }
    }

    func runPipeline(completion: (() -> Void)? = nil) {
        pipelineToken?.cancel()
        let token = CancelToken()
        pipelineToken = token
        let input = model.pipelineInput()
        let model = self.model!
        state.busy = model.sortKeys.isEmpty ? "Filtere …" : "Sortiere …"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Pipeline.run(input, cancel: token)
            DispatchQueue.main.async {
                guard let self, self.pipelineToken === token, self.model === model else { return }
                self.pipelineToken = nil
                self.state.busy = nil
                guard let result else { return }
                model.applyPipeline(order: result.order, visible: result.visible)
                if let completion {
                    completion()
                } else {
                    self.grid?.modelDidChange(resetColumns: false)
                }
            }
        }
    }

    // MARK: Sichern

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        var types = [Self.csvType, "public.tab-separated-values-text",
                     "org.openxmlformats.spreadsheetml.sheet", "org.oasis-open.opendocument.spreadsheet"]
        if let t = fileType, !types.contains(t), inputKind == .text { types.append(t) }
        return types
    }

    override var shouldRunSavePanelWithAccessoryView: Bool { false }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        let initial: OutputFormat
        if fileURL == nil && importedName != nil {
            initial = .csv
        } else {
            initial = saveFormat
        }
        let acc = SaveAccessory(panel: savePanel, format: initial, sourceDialect: saveDialect ?? dialect,
                                isFiltered: model.isFiltered)
        saveAccessory = acc
        savePanel.isExtensionHidden = false
        savePanel.canSelectHiddenExtension = true
        if fileURL == nil, let n = importedName {
            savePanel.nameFieldStringValue = n + "." + initial.fileExtension
            // Neben dem Original vorschlagen, nicht in „Dokumente“.
            if let dir = originalURL?.deletingLastPathComponent() { savePanel.directoryURL = dir }
        }
        return true
    }

    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let acc = saveAccessory, saveOperation != .autosaveInPlaceOperation && saveOperation != .saveOperation {
            return acc.format.fileExtension
        }
        return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }

    override var fileTypeFromLastRunSavePanel: String? {
        saveAccessory?.format.typeIdentifier ?? super.fileTypeFromLastRunSavePanel
    }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        true
    }

    /// Format + Dialekt für eine Sicherung bestimmen.
    private func target(for op: NSDocument.SaveOperationType, typeName: String) -> (OutputFormat, Dialect, Bool) {
        if (op == .saveAsOperation || op == .saveToOperation), let acc = saveAccessory {
            return (acc.format, acc.dialect, acc.onlyFiltered)
        }
        if op == .autosaveElsewhereOperation || op == .autosaveAsOperation {
            // Autosave-Kopien (z. B. importierter Dateien) immer als CSV.
            return (.csv, OutputFormat.csv.dialect(basedOn: saveDialect ?? dialect), false)
        }
        let fmt: OutputFormat
        switch typeName {
        case "org.openxmlformats.spreadsheetml.sheet": fmt = .xlsx
        case "org.oasis-open.opendocument.spreadsheet": fmt = .ods
        case "public.tab-separated-values-text": fmt = .tsv
        default: fmt = saveFormat.isText ? saveFormat : .csv
        }
        let d = saveDialect ?? (fmt == .csv && inputKind == .text ? dialect : fmt.dialect(basedOn: dialect))
        return (fmt, d, false)
    }

    override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                        originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        // Hier blockiert der Main-Thread noch → Modell lesen ist sicher.
        let (fmt, d, onlyFiltered) = target(for: saveOperation, typeName: typeName)
        let snap = model.snapshot(onlyVisible: onlyFiltered)
        unblockUserInteraction()
        try TableWriter.write(snap, format: fmt, dialect: d, to: url)
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        let acc = saveAccessory
        if saveOperation == .saveAsOperation || saveOperation == .saveToOperation,
           acc?.format == .xlsx, model.totalRowCount >= XLSXWriter.maxRows {
            let alert = NSAlert()
            alert.messageText = "Zu viele Zeilen für Excel"
            alert.informativeText = "Excel kann höchstens \(XLSXWriter.maxRows.formatted()) Zeilen darstellen. Die übrigen Zeilen werden nicht exportiert."
            alert.runModal()
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            defer { completionHandler(error) }
            guard let self, error == nil else { return }
            if saveOperation != .autosaveElsewhereOperation && saveOperation != .autosaveAsOperation {
                self.writeSidecar(next: url)
            }
            if saveOperation == .saveAsOperation, let acc {
                // Nach „Sichern unter“ ist die neue Datei die Quelle für ⌘S.
                self.saveFormat = acc.format
                self.saveDialect = acc.dialect
                self.importedName = nil
            }
            if saveOperation == .saveAsOperation || saveOperation == .saveToOperation {
                self.saveAccessory = nil
            }
        }
    }

    // MARK: In anderen Apps öffnen

    @objc func openInLibreOffice(_ sender: Any?) { openIn(ExternalApp.libreOffice) }
    @objc func openInExcel(_ sender: Any?) { openIn(ExternalApp.excel) }

    private func openIn(_ app: ExternalApp) {
        guard let appURL = app.url else { NSSound.beep(); return }
        // Unverändertes Tabellendokument direkt öffnen; sonst eine Kopie im
        // passenden Format exportieren (Excel/LibreOffice lesen CSV oft falsch).
        if !isDocumentEdited, let orig = originalURL, inputKind == .xlsx || inputKind == .ods {
            app.open(orig)
            return
        }
        let fmt: OutputFormat = app == .excel ? .xlsx : .ods
        let dir = ExternalApp.exportsDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = (displayName as NSString).deletingPathExtension
        let out = dir.appendingPathComponent(name + "." + fmt.fileExtension)
        let snap = model.snapshot()
        let d = dialect
        state.busy = "Exportiere für \(app.name) …"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try TableWriter.write(snap, format: fmt, dialect: d, to: out)
                DispatchQueue.main.async {
                    self?.state.busy = nil
                    app.open(out)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.state.busy = nil
                    self?.presentError(error)
                }
            }
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(openInExcel(_:)): return ExternalApp.excel.url != nil
        case #selector(openInLibreOffice(_:)): return ExternalApp.libreOffice.url != nil
        case #selector(toggleHeaderRow(_:)):
            (item as? NSMenuItem)?.state = dialect.hasHeader ? .on : .off
            return true
        default: return super.validateUserInterfaceItem(item)
        }
    }
}

enum ExternalApp {
    case excel, libreOffice

    var bundleID: String { self == .excel ? "com.microsoft.Excel" : "org.libreoffice.script" }
    var name: String { self == .excel ? "Excel" : "LibreOffice" }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    func open(_ file: URL) {
        guard let url else { return }
        NSWorkspace.shared.open([file], withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Kopien für „In Excel/LibreOffice öffnen“ — enthalten die ganze Tabelle,
    /// also womöglich Personendaten.
    static var exportsDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("de.pluralog.csvandme", isDirectory: true)
    }

    /// Löscht Kopien, die älter als `age` sind. Jüngere bleiben, weil Excel
    /// bzw. LibreOffice sie vielleicht noch geöffnet haben.
    static func removeOldExports(olderThan age: TimeInterval = 3600) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: exportsDirectory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let limit = Date().addingTimeInterval(-age)
        for item in items {
            let created = (try? item.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if created < limit { try? fm.removeItem(at: item) }
        }
    }
}
