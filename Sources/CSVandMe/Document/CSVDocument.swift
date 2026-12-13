import AppKit
import CMCore
import UniformTypeIdentifiers

/// An open document. CSV/TSV/TXT are overwritten when saving; XLSX/ODS/XML count as imported
/// (fileURL = nil), so ⌘S leads to “Save As…” and the original file stays untouched.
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

    /// Dialect for the next overwrite (may differ after “Save As”).
    private var saveDialect: Dialect?
    private var saveFormat: OutputFormat = .csv
    /// For imported files: name/location of the original.
    private(set) var importedName: String?
    private(set) var originalURL: URL?
    /// QuickStatements schema — stored as `‹file›.wikidata.json` next to the table.
    private(set) var qsSchema: QSSchema?
    /// Table schema of “Check Against Schema” (kept while the document is open; exported on request).
    var tableSchema: TableSchema?
    /// Last query of the SQL console.
    var lastSQL: String?
    /// Watches the file for changes by other programs (`FileWatcher.swift`).
    var fileWatcher: FileWatcher?
    /// View → “Follow End of File”: after reloading, scroll to the last row (growing logs).
    var followsFile = false

    var state: DocumentState!
    /// Grids showing this document — two when the window is split (View → Split View).
    private var gridBoxes: [WeakGrid] = []
    var grids: [GridViewController] { gridBoxes.compactMap(\.grid) }
    /// The pane that last had the keyboard focus: dialogs, statistics and scrolling use it.
    weak var activeGrid: GridViewController?
    var grid: GridViewController? {
        if let a = activeGrid, grids.contains(where: { $0 === a }) { return a }
        return grids.first
    }
    /// Bookmarked rows (source rows; view-only, not saved — View → Bookmarks).
    var bookmarks = Set<Int>()
    /// Conditional formatting (view-only, shared by the panes of the window).
    var formatRules: [FormatRule] = [] { didSet { formatRulesChanged() } }
    var formatEvaluator: FormatEvaluator?
    var formatStats: [UUID: FormatRuleStats] = [:]
    var formatStatsSignature = ""
    var formatStatsToken: CancelToken?
    var formatStatsWork: DispatchWorkItem?

    func addGrid(_ g: GridViewController) {
        gridBoxes.removeAll { $0.grid == nil }
        gridBoxes.append(WeakGrid(grid: g))
    }

    func removeGrid(_ g: GridViewController) {
        gridBoxes.removeAll { $0.grid == nil || $0.grid === g }
        if activeGrid === g { activeGrid = nil }
    }
    private var indexToken: CancelToken?
    fileprivate var saveAccessory: SaveAccessory?

    /// History of the changes (inspector → History); see `History.swift`.
    let history = HistoryModel()
    var historyGroupMarked = false
    var historyObservers: [NSObjectProtocol] = []

    static let csvType = "public.comma-separated-values-text"

    override init() {
        super.init()
        hasUndoManager = true
    }

    override class var autosavesInPlace: Bool { true }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }

    /// Called by DocumentController right after opening (the initializer cannot be overridden in
    /// Swift).
    func didOpen(from url: URL) {
        if !inputKind.isOverwritable || openedCompressed {
            var name = url.deletingPathExtension()
            if openedCompressed && !name.pathExtension.isEmpty { name = name.deletingPathExtension() }
            importedName = name.lastPathComponent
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

    /// Opened from a .gz/.zip: read like an import (never written back into the archive).
    private(set) var openedCompressed = false

    override func read(from url: URL, ofType typeName: String) throws {
        if CompressedFile.isCompressed(url) {
            let inner = try CompressedFile.extract(url)
            // the document maps a clone (text) or has read everything (workbooks): delete right away
            defer { try? FileManager.default.removeItem(at: inner) }
            openedCompressed = true
            try readContents(inner)
            return
        }
        try readContents(url)
    }

    private func readContents(_ url: URL) throws {
        let kind = InputKind.detect(url)
        inputKind = kind
        // The sandbox only grants access to the chosen file, not to the sidecar next to it.
        if !Sandbox.isActive {
            qsSchema = (try? Data(contentsOf: QSSchema.sidecarURL(for: url))).flatMap { try? QSSchema.decode($0) }
        }
        if kind == .text {
            adopt(try TextSource(url: url, fallback: Self.fallbackEncoding),
                  format: url.pathExtension.lowercased() == "tsv" ? .tsv : .csv)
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

    private func adopt(_ ts: TextSource, format: OutputFormat, forceHeader: Bool = false) {
        source = .text(ts)
        inputKind = .text
        var d = ts.sniffed
        if forceHeader { d.hasHeader = true }
        d.localeIdentifier = d.localeIdentifier.isEmpty ? Dialect.systemLocale : d.localeIdentifier
        dialect = d
        saveDialect = nil
        saveFormat = format
        let p = ts.provider(for: d, quickLimit: 5000)
        model = TableModel(source: SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader, headerRows: d.headerRows), dialect: d)
    }

    // MARK: New documents

    /// Default column count of a new, empty document.
    static let blankColumns = 3

    /// A new, empty table (⌘N): columns “A”, “B”, “C”, no rows — the “＋” row adds rows, pasting
    /// past the edges adds rows and columns. There is no source, hence no import options.
    func setUpBlank() {
        var d = Dialect()
        d.localeIdentifier = Self.systemLocale
        d.hasHeader = true
        dialect = d
        source = nil
        inputKind = .text
        saveDialect = nil
        saveFormat = .csv
        let titles = (0..<Self.blankColumns).map(ColumnLetters.name)
        model = TableModel(source: SourceTable(provider: ArrayRowProvider(rows: [titles]), fromRow: 1, hasHeader: true),
                           dialect: d)
    }

    /// A table from pasted text (“New from Clipboard”). It goes through the regular CSV pipeline,
    /// so separator, header row and number format are detected and can be corrected in the
    /// inspector.
    /// `firstRowIsTitles`: whole columns were copied in csv|and|me, the first row are their titles.
    func setUp(pastedText text: String, firstRowIsTitles: Bool = false) {
        adopt(TextSource(data: Data(text.utf8), fallback: Self.fallbackEncoding), format: .csv,
              forceHeader: firstRowIsTitles)
    }

    /// A result table (group & aggregate): first row = titles; no source, so no import options.
    func setUp(rows: [[String]], name: String, localeIdentifier: String) {
        setUpBlank()
        dialect.localeIdentifier = localeIdentifier
        model = TableModel(source: SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: 1, hasHeader: true),
                           dialect: dialect)
        importedName = name
    }

    /// A table from a CSV file the app wrote itself (appended files): read like any text file, so
    /// the import options work, but the document is untitled — saving asks where.
    func setUp(textFile url: URL, name: String) throws {
        adopt(try TextSource(url: url, fallback: Self.fallbackEncoding), format: .csv)
        importedName = name
    }

    private func makeWorkbookModel(_ wb: WorkbookSource, sheet: Int, dialect d: Dialect) throws -> TableModel {
        let rows = try wb.rows(sheet: sheet, numbers: NumberParser(dialect: d))
        let src = SourceTable(provider: ArrayRowProvider(rows: rows), fromRow: d.fromRow, hasHeader: d.hasHeader, headerRows: d.headerRows)
        return TableModel(source: src, dialect: d)
    }

    static var systemLocale: String { Dialect.systemLocale }

    static var fallbackEncoding: TextEncoding {
        UserDefaults.standard.string(forKey: "fallbackEncoding").flatMap(TextEncoding.init(rawValue:)) ?? .windows1252
    }

    // MARK: Fensterwiederherstellung

    private static let restoredOriginalKey = "csvOriginalURL"
    private static let restoredBookmarkKey = "csvOriginalBookmark"
    /// Original re-opened from a bookmark during window restoration — its security scope stays
    /// open until the document closes (re-reading with other import options needs it).
    private var restoredScope: URL?

    /// Imported files have no fileURL; without changes there is no autosave copy either. After a
    /// relaunch AppKit restores such windows as an empty untitled document (`init()`, no `model`) —
    /// that crashed in `numberOfRows`. Hence we remember the original.
    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        if fileURL == nil, let url = originalURL {
            coder.encode(url as NSURL, forKey: Self.restoredOriginalKey)
            // In the sandbox the URL alone grants no access after a relaunch.
            if let bookmark = Sandbox.bookmark(for: url) {
                coder.encode(bookmark as NSData, forKey: Self.restoredBookmarkKey)
            }
        }
    }

    override func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
                                        completionHandler: @escaping (NSWindow?, Error?) -> Void) {
        if model == nil {
            // Re-import the original, otherwise don't restore the window.
            let bookmarked = (state.decodeObject(of: NSData.self, forKey: Self.restoredBookmarkKey) as Data?)
                .flatMap(Sandbox.resolve)
            restoredScope = bookmarked
            if let url = bookmarked ?? state.decodeObject(of: NSURL.self, forKey: Self.restoredOriginalKey) as URL?,
               let type = try? NSDocumentController.shared.typeForContents(of: url),
               (try? read(from: url, ofType: type)) != nil {
                didOpen(from: url)
            } else {
                completionHandler(nil, NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                close()
                return
            }
        }
        super.restoreWindow(withIdentifier: identifier, state: state, completionHandler: completionHandler)
    }

    override func close() {
        fileWatcher?.stop()
        fileWatcher = nil
        historyObservers.forEach(NotificationCenter.default.removeObserver)
        historyObservers = []
        restoredScope?.stopAccessingSecurityScopedResource()
        restoredScope = nil
        super.close()
    }

    override func makeWindowControllers() {
        state = DocumentState()
        state.isText = inputKind == .text
        state.hasImportOptions = source != nil
        if case .workbook(let wb) = source { state.sheetNames = wb.sheetNames }
        state.setApplied(dialect, sheet: sheetIndex)
        state.apply = { [weak self] d, s in self?.reinterpret(dialect: d, sheet: s) }
        let wc = DocumentWindowController(document: self)
        addWindowController(wc)
        observeUndoGroups()
        startWatching()
        startFullIndexIfNeeded()
        updateStructure()
    }

    /// Structure report of the complete index (text files only).
    var structureReport: StructureReport? {
        guard let p = model.source.provider as? CSVRowProvider, p.isComplete else { return nil }
        return p.index.structure
    }

    private func updateStructure() {
        state.structure = structureReport
    }

    /// The report describes the file; after repairing the rows the banner would mislead.
    func updateStructureAfterRepair() {
        state.structure = nil
    }

    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        indexToken?.cancel()
        try super.revert(toContentsOf: url, ofType: typeName)
        clearHistory()
        state.setApplied(dialect, sheet: sheetIndex)
        grids.forEach { $0.modelDidChange(resetColumns: true) }
        startFullIndexIfNeeded()
    }

    // MARK: Hintergrund-Indizierung

    var isIndexing: Bool { indexToken != nil }

    private func startFullIndexIfNeeded() {
        guard let p = model.source.provider as? CSVRowProvider, !p.isComplete else { return }
        indexToken?.cancel()
        let token = CancelToken()
        indexToken = token
        state.busy = String(localized: "Indexing…")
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
                self.updateStructure()
                for g in self.grids { g.modelDidChange(resetColumns: self.model.columnCount != g.tableColumnCount) }
            }
        }
    }

    // MARK: Importoptionen live

    /// New dialect/sheet from the inspector. Edits are lost — after asking.
    func reinterpret(dialect d: Dialect, sheet s: Int) {
        // New, empty documents have nothing to read again.
        guard source != nil else { return }
        let hasEdits = !model.edits.isEmpty || model.hasStructuralChanges || !model.headerEdits.isEmpty
        if hasEdits, let window = windowControllers.first?.window {
            let alert = NSAlert()
            alert.messageText = String(localized: "Change import options?")
            alert.informativeText = String(localized: "The file will be read again. Your changes to cells, rows and columns will be lost.")
            alert.addButton(withTitle: String(localized: "Read Again"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.beginSheetModal(for: window) { [weak self] resp in
                guard let self else { return }
                if resp == .alertFirstButtonReturn {
                    self.applyInterpretation(d, sheet: s)
                    self.undoManager?.removeAllActions()
                    self.clearHistory()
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
                model = TableModel(source: SourceTable(provider: p, fromRow: d.fromRow, hasHeader: d.hasHeader, headerRows: d.headerRows), dialect: d)
                // saving follows the new interpretation (separator/encoding)
                saveDialect = nil
            case .workbook(let wb):
                if s != sheetIndex && d == dialect {
                    // sheet change: detect the header row again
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
        grids.forEach { $0.forgetColumnWidths() }
        grids.forEach { $0.modelDidChange(resetColumns: true) }
        startFullIndexIfNeeded()
        updateStructure()
    }

    @objc func toggleHeaderRow(_ sender: Any?) {
        var d = dialect
        d.hasHeader.toggle()
        reinterpret(dialect: d, sheet: sheetIndex)
    }

    // MARK: Editing with undo

    /// Sets cells (source coordinates); nil = original value.
    func setCells(_ changes: [(row: Int, col: Int, value: String?)], actionName: String) {
        guard !changes.isEmpty else { return }
        if changes.count >= CellEdits.overlayThreshold {
            // Whole columns: dense column overlays; undo restores the previous edit state instead
            // of remembering millions of single values (overlays are immutable and shared).
            let old = model.edits
            model.applyBulk(changes)
            registerEditsUndo(old, actionName: actionName)
            noteHistory(actionName)
            grids.forEach { $0.cellsDidChange([]) }
            return
        }
        var undo: [(row: Int, col: Int, value: String?)] = []
        for ch in changes {
            undo.append((ch.row, ch.col, model.setSourceValue(ch.row, ch.col, ch.value)))
        }
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setCells(undo.reversed(), actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        noteHistory(actionName)
        let cells = changes.map { ($0.row, $0.col) }
        grids.forEach { $0.cellsDidChange(cells) }
    }

    /// Column title edited by the user. In a table without header row this adds one (undoable).
    /// Undo/redo of a bulk change: swap the whole edit state.
    private func registerEditsUndo(_ previous: CellEdits, actionName: String) {
        undoManager?.registerUndo(withTarget: self) { doc in
            let current = doc.model.edits
            doc.model.restoreEdits(previous)
            doc.registerEditsUndo(current, actionName: actionName)
            doc.grids.forEach { $0.cellsDidChange([]) }
        }
        undoManager?.setActionName(actionName)
    }

    /// Column title edited by the user. In a table without header row this adds one (undoable).
    func setHeader(sourceColumn c: Int, to value: String?) {
        let addedRow = !model.hasHeaderRow
        model.addsHeaderRow = model.addsHeaderRow || addedRow
        let old = model.setHeader(c, value)
        undoManager?.registerUndo(withTarget: self) { doc in
            doc.setHeader(sourceColumn: c, to: old)
            if addedRow { doc.model.addsHeaderRow = false }
        }
        undoManager?.setActionName(String(localized: "Change Column Title"))
        noteHistory(String(localized: "Change Column Title"))
        grids.forEach { $0.headersDidChange() }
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
        noteHistory(actionName)
        grids.forEach { $0.modelDidChange(resetColumns: false) }
    }

    /// Appends empty rows (undoable); returns their source indices.
    @discardableResult
    func appendRows(_ n: Int) -> [Int] {
        guard n > 0 else { return [] }
        let old = model.rows
        let added = (0..<n).map { _ in model.appendRow() }
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: n == 1 ? String(localized: "Add Row") : String(localized: "Add Rows"))
        return added
    }

    /// Inserts empty rows above/below a view row (undoable); returns their source indices.
    @discardableResult
    func insertRows(_ n: Int, at viewRow: Int, below: Bool, actionName: String? = nil) -> [Int] {
        guard n > 0 else { return [] }
        let old = model.rows
        let added = model.insertRows(n, at: viewRow, below: below)
        let new = model.rows
        model.restoreRows(old)
        setRowState(new, actionName: actionName ?? (n == 1 ? String(localized: "Insert Row") : String(localized: "Insert Rows")))
        return added
    }

    /// Several changes as one undo step.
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
        setRowState(new, actionName: viewRows.count == 1 ? String(localized: "Delete Row") : String(localized: "Delete Rows"))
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
        noteHistory(actionName)
        grids.forEach { $0.modelDidChange(resetColumns: true) }
    }

    /// Empty column right of `viewCol`; returns its source index.
    @discardableResult
    func insertColumn(after viewCol: Int, title: String) -> Int {
        insertColumns(at: viewCol + 1, titles: [title])[0]
    }

    /// Empty columns from view position `index`; returns their source indices.
    @discardableResult
    func insertColumns(at index: Int, titles: [String]) -> [Int] {
        let new = titles.map { t -> Int in
            let c = model.reserveColumn()
            model.setHeader(c, t)
            return c
        }
        var cols = model.columns
        cols.insert(contentsOf: new, at: max(0, min(index, cols.count)))
        setColumns(cols, actionName: titles.count == 1 ? String(localized: "Insert Column") : String(localized: "Insert Columns"))
        return new
    }

    func deleteColumns(_ viewCols: IndexSet) {
        guard !viewCols.isEmpty, viewCols.count < model.columnCount else {
            NSSound.beep()
            return
        }
        let cols = model.columns.enumerated().filter { !viewCols.contains($0.offset) }.map(\.element)
        recordStep(.removeColumns(.init(columns: viewCols.map(model.header))))
        setColumns(cols, actionName: viewCols.count == 1 ? String(localized: "Delete Column") : String(localized: "Delete Columns"))
    }

    /// Change the schema (undoable, marks the document as edited).
    func setQSSchema(_ s: QSSchema?) {
        guard s != qsSchema else { return }
        let old = qsSchema
        qsSchema = s
        undoManager?.registerUndo(withTarget: self) { $0.setQSSchema(old) }
        undoManager?.setActionName(String(localized: "Change QuickStatements Schema"))
        noteHistory(String(localized: "Change QuickStatements Schema"))
    }

    /// Write the schema next to the saved file (also on “Save As” in another format).
    private func writeSidecar(next url: URL) {
        guard !Sandbox.isActive, let s = qsSchema, let data = try? s.encoded() else { return }
        do {
            try data.write(to: QSSchema.sidecarURL(for: url), options: .atomic)
        } catch {
            NSLog("QuickStatements schema not saved: \(error.localizedDescription)")
        }
    }

    // MARK: Sortieren & Filtern (Hintergrund)

    private var pipelineToken: CancelToken?

    /// Sorting is a data change (it defines the order when saving) and therefore undoable; filters
    /// and search are view-only.
    func applySort(_ keys: [SortKey]) {
        let oldRows = model.rows
        let oldKeys = model.sortKeys
        model.sortKeys = keys
        runPipeline { [weak self] in
            guard let self else { return }
            let newRows = self.model.rows
            self.model.restoreRows(oldRows)
            self.model.sortKeys = oldKeys
            self.recordStep(.sort(.init(keys: keys.map { .init(column: self.model.title(forSource: $0.column), ascending: $0.ascending) })))
            self.setRowState(newRows, sortKeys: keys, actionName: keys.isEmpty ? String(localized: "Clear Sort") : String(localized: "Sort"))
        }
    }

    func runPipeline(completion: (() -> Void)? = nil) {
        pipelineToken?.cancel()
        let token = CancelToken()
        pipelineToken = token
        let input = model.pipelineInput()
        let model = self.model!
        state.busy = model.sortKeys.isEmpty ? String(localized: "Filtering…") : String(localized: "Sorting…")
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
                    self.grids.forEach { $0.modelDidChange(resetColumns: false) }
                }
            }
        }
    }

    // MARK: Sichern

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        var types = [Self.csvType, "public.tab-separated-values-text",
                     "org.openxmlformats.spreadsheetml.sheet", "org.oasis-open.opendocument.spreadsheet"]
        if saveOperation == .saveToOperation {
            for f in OutputFormat.allCases where !types.contains(f.typeIdentifier) { types.append(f.typeIdentifier) }
        }
        if let t = fileType, !types.contains(t), inputKind == .text { types.append(t) }
        return types
    }

    override var shouldRunSavePanelWithAccessoryView: Bool { false }

    /// Operation of the save panel being prepared (“Export” offers more formats than “Save As”).
    private var panelOperation: NSDocument.SaveOperationType = .saveAsOperation

    override func runModalSavePanel(for saveOperation: NSDocument.SaveOperationType, delegate: Any?,
                                    didSave didSaveSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        panelOperation = saveOperation
        super.runModalSavePanel(for: saveOperation, delegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        let initial: OutputFormat
        if fileURL == nil && importedName != nil {
            initial = .csv
        } else {
            initial = saveFormat
        }
        let acc = SaveAccessory(panel: savePanel, format: initial, sourceDialect: saveDialect ?? dialect,
                                isFiltered: model.isFiltered, hasHiddenColumns: !model.hiddenColumns.isEmpty,
                                exporting: panelOperation == .saveToOperation)
        saveAccessory = acc
        savePanel.isExtensionHidden = false
        savePanel.canSelectHiddenExtension = true
        if fileURL == nil, let n = importedName {
            savePanel.nameFieldStringValue = n + "." + initial.fileExtension
            // Suggest next to the original, not in “Documents”.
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

    /// Determine format + dialect for a save.
    private func target(for op: NSDocument.SaveOperationType, typeName: String) -> (OutputFormat, Dialect, Bool) {
        if (op == .saveAsOperation || op == .saveToOperation), let acc = saveAccessory {
            return (acc.format, acc.dialect, acc.onlyFiltered)
        }
        if op == .autosaveElsewhereOperation || op == .autosaveAsOperation {
            // Autosave copies (e.g. of imported files) always as CSV.
            return (.csv, OutputFormat.csv.dialect(basedOn: saveDialect ?? dialect), false)
        }
        let fmt: OutputFormat
        switch typeName {
        case "org.openxmlformats.spreadsheetml.sheet": fmt = .xlsx
        case "org.oasis-open.opendocument.spreadsheet": fmt = .ods
        case "public.tab-separated-values-text": fmt = .tsv
        default: fmt = saveFormat.isText ? saveFormat : .csv
        }
        // Overwriting a text file keeps its dialect. Documents without a file (new, pasted — the
        // pasted text may be tab-separated) get the format's default dialect, also when saved via
        // the title bar popover, which runs no save panel.
        let keepsDialect = fmt == .csv && inputKind == .text && fileURL != nil
        let d = saveDialect ?? (keepsDialect ? dialect : fmt.dialect(basedOn: dialect))
        return (fmt, d, false)
    }

    override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                        originalContentsURL absoluteOriginalContentsURL: URL?) throws {
        // The main thread is still blocked here → reading the model is safe.
        let (fmt, d, onlyFiltered) = target(for: saveOperation, typeName: typeName)
        let exporting = saveOperation == .saveToOperation || saveOperation == .saveAsOperation
        let acc = exporting ? saveAccessory : nil
        var snap = model.snapshot(onlyVisible: onlyFiltered)
        if acc?.onlyVisibleColumns == true {
            snap = TableSnapshot(source: snap.source, dialect: snap.dialect, columns: model.columns,
                                 headers: snap.headers == nil ? nil : (0..<model.columnCount).map(model.header),
                                 edits: snap.edits, rows: snap.rows)
        }
        let options = acc?.options ?? CSVOptions()
        unblockUserInteraction()
        try TableWriter.write(snap, format: fmt, dialect: d, to: url, options: options)
    }

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        let acc = saveAccessory
        if saveOperation == .saveAsOperation || saveOperation == .saveToOperation,
           acc?.format == .xlsx, model.totalRowCount >= XLSXWriter.maxRows {
            let alert = NSAlert()
            alert.messageText = String(localized: "Too many rows for Excel")
            alert.informativeText = String(localized: "Excel can display at most \(XLSXWriter.maxRows.formatted()) rows. The remaining rows will not be exported.")
            alert.runModal()
        }
        let used = target(for: saveOperation, typeName: typeName)
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            defer { completionHandler(error) }
            guard let self, error == nil else { return }
            if saveOperation != .autosaveElsewhereOperation && saveOperation != .autosaveAsOperation {
                self.writeSidecar(next: url)
            }
            if saveOperation == .saveAsOperation {
                self.startWatching()
                // After “Save As” (panel or title bar popover) the new file is the source for ⌘S,
                // in the format it was written in.
                self.saveFormat = acc?.format ?? used.0
                self.saveDialect = acc?.dialect ?? used.1
                self.importedName = nil
            }
            if saveOperation == .saveAsOperation || saveOperation == .saveToOperation {
                self.saveAccessory = nil
            }
        }
    }

    // MARK: Open in other apps

    @objc func openInLibreOffice(_ sender: Any?) { openIn(ExternalApp.libreOffice) }
    @objc func openInExcel(_ sender: Any?) { openIn(ExternalApp.excel) }

    private func openIn(_ app: ExternalApp) {
        guard let appURL = app.url else { NSSound.beep(); return }
        // Open an unchanged spreadsheet document directly; otherwise export a copy in a suitable
        // format (Excel/LibreOffice often read CSV incorrectly).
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
        state.busy = String(localized: "Exporting for \(app.name)…")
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
        case #selector(saveRecipe(_:)): return history.hasRepeatableSteps
        case #selector(csvReloadFromDisk(_:)): return fileURL != nil
        case #selector(csvFollowFile(_:)):
            (item as? NSMenuItem)?.state = followsFile ? .on : .off
            return fileURL != nil
        case #selector(csvApplyRecipe(_:)): return !isIndexing
        case #selector(toggleHeaderRow(_:)):
            (item as? NSMenuItem)?.state = dialect.hasHeader ? .on : .off
            return source != nil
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

    /// Copies for “Open in Excel/LibreOffice” — contain the whole table, so possibly personal data.
    static var exportsDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("de.pluralog.csvandme", isDirectory: true)
    }

    /// Deletes copies older than `age`. Younger ones stay because Excel or LibreOffice may still
    /// have them open.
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

/// Weak reference to a pane (the document must not keep closed windows alive).
struct WeakGrid {
    weak var grid: GridViewController?
}
