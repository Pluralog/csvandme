import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Status bar statistics and the Data menu tools: AI instruction, GREL, duplicates, split/merge, pseudonyms, profile, compare.
extension GridViewController {
    // MARK: Statistik

    /// Debounced; large selections in the background, cancellable.
    func updateStats() {
        // split view: only the focused pane writes the status bar
        guard document.grid === self else { return }
        statsWork?.cancel()
        statsToken?.cancel()
        let count = selection.cellCount
        guard count > 1 else {
            state.stats = nil
            state.statsPending = false
            return
        }
        let reader = model.reader()
        let dataRows = model.rowCount
        let ranges = selection.ranges.compactMap { rr -> CellRect? in
            guard rr.rows.lowerBound < dataRows else { return nil }
            return CellRect(rows: rr.rows.lowerBound...min(rr.rows.upperBound, dataRows - 1), cols: rr.cols)
        }
        let parser = NumberParser(dialect: model.dialect)
        let token = CancelToken()
        statsToken = token
        let compute: () -> SelectionStats? = {
            var seen: [CellRect] = []
            let seq = ranges.lazy.flatMap { rr -> [(String, Double?)] in
                defer { seen.append(rr) }
                var out: [(String, Double?)] = []
                out.reserveCapacity(min(rr.count, 1 << 20))
                for r in rr.rows {
                    if token.isCancelled { return [] }
                    for c in rr.cols where !seen.contains(where: { $0.contains(r, c) }) {
                        out.append(reader.cell(r, c, parser: parser))
                    }
                }
                return out
            }
            return SelectionStats.compute(seq, cancel: token)
        }
        if count <= 20_000 {
            state.stats = compute()
            state.statsPending = false
            return
        }
        state.statsPending = true
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let s = compute()
                DispatchQueue.main.async {
                    guard let self, self.statsToken === token, !token.isCancelled else { return }
                    self.state.stats = s
                    self.state.statsPending = false
                }
            }
        }
        statsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    // MARK: KI-Anweisung

    /// Apply Apple Intelligence to exactly the selected cells — one cell, a range, whole
    /// rows/columns or several ⌘ ranges.
    @objc func csvAITransform(_ sender: Any?) {
        endEditing(commit: true)
        guard let targets = selectionTargets() else { NSSound.beep(); return }
        let vm = AITransformModel(targets: targets, columns: allAIColumns(), reader: model.reader())
        let host = NSHostingController(rootView: AITransformView(model: vm))
        host.sizingOptions = [.preferredContentSize]
        let scope = repeatableScope(targets)
        // Only the expression plans are repeatable; per-cell answers of the model are not.
        vm.onApply = columnApplier(targetCol: targets[0].viewCol) { [weak vm] newTitle in
            guard let scope, case .expression(let p)? = vm?.operation else { return nil }
            return .transform(.init(columns: targets.map(\.title), expression: p.source, rows: scope.rows, newColumn: newTitle,
                                    uses: p.referencedColumns))
        }
        vm.onClose = { [weak self, weak host] in
            guard let host else { return }
            self?.dismiss(host)
        }
        // Continue editing the AI-generated GREL expression in the editor
        vm.onOpenGREL = { [weak self, weak host] expr in
            guard let self, let host else { return }
            self.dismiss(host)
            DispatchQueue.main.async { self.presentGREL(targets: targets, expression: expr) }
        }
        presentAsSheet(host)
    }

    // MARK: GREL

    @objc func csvGRELTransform(_ sender: Any?) {
        endEditing(commit: true)
        guard let targets = selectionTargets() else { NSSound.beep(); return }
        presentGREL(targets: targets, expression: "")
    }

    func presentGREL(targets: [AITarget], expression: String) {
        let vm = GRELTransformModel(targets: targets, columns: allAIColumns(), reader: model.reader(), expression: expression)
        let host = NSHostingController(rootView: GRELTransformView(model: vm))
        host.sizingOptions = [.preferredContentSize]
        let scope = repeatableScope(targets)
        vm.onApply = columnApplier(targetCol: targets[0].viewCol) { [weak vm] newTitle in
            guard let vm, let scope else { return nil }
            let onError: Step.Transform.OnError = switch vm.onError {
            case .keep: .keep
            case .blank: .blank
            case .message: .message
            }
            let expr = vm.expression.trimmingCharacters(in: .whitespacesAndNewlines)
            let uses = (try? GREL.parse(expr, columns: vm.columnTitles))?.referencedColumns
            return .transform(.init(columns: targets.map(\.title), expression: expr,
                                    onError: onError, rows: scope.rows, newColumn: newTitle, uses: uses))
        }
        vm.onHelp = { AppHelpWindow.show(.grelBasics) }
        vm.onClose = { [weak self, weak host] in
            guard let host else { return }
            self?.dismiss(host)
        }
        presentAsSheet(host)
    }

    /// Exactly the selected cells, one target per column (without the “＋” row).
    func selectionTargets() -> [AITarget]? {
        let n = model.rowCount
        guard n > 0 else { return nil }
        var targets: [AITarget] = []
        let rows = selection.rowSet.filter { $0 < n }
        for c in selection.columnSet where c < model.columnCount {
            let r = rows.filter { selection.contains($0, c) }
            if !r.isEmpty { targets.append(aiTarget(viewCol: c, rows: r)) }
        }
        return targets.isEmpty ? nil : targets
    }

    func allAIColumns() -> [AIColumn] {
        (0..<model.columnCount).map { AIColumn(title: model.header($0), viewCol: $0) }
    }

    /// Applies the results of a column dialog: into the target cells or — with a title — into a new
    /// column right of `targetCol` (one undo step).
    func columnApplier(targetCol: Int, step: @escaping (String?) -> Step? = { _ in nil })
        -> ([(row: Int, col: Int, value: String?)], String, String?) -> Void {
        let model = self.model
        return { [weak self] changes, name, newTitle in
            guard let self, self.model === model else { return }
            self.document.recordStep(step(newTitle))
            guard let newTitle else {
                self.document.setCells(changes, actionName: name)
                self.refreshVisibleCells()
                return
            }
            let um = self.document.undoManager
            um?.beginUndoGrouping()
            let c = self.document.insertColumn(after: targetCol, title: newTitle)
            self.document.setCells(changes.map { ($0.row, c, $0.value) }, actionName: name)
            um?.endUndoGrouping()
            if let vc = model.viewColumn(forSource: c) {
                self.setSelection { $0.selectColumns(vc...vc, rowCount: model.rowCount) }
                self.table.scrollColumnToVisible(vc)
            }
        }
    }

    /// Targets that cover whole columns of the current view can be repeated: all rows, or the rows
    /// of the current filter. nil = an arbitrary cell selection (not repeatable).
    func repeatableScope(_ targets: [AITarget]) -> (rows: RowFilterSpec?, Void)? {
        guard targets.allSatisfy({ $0.viewRows.count == model.rowCount }) else { return nil }
        let (spec, ok) = RowFilterSpec.current(of: model)
        return ok ? (spec, ()) : nil
    }

    func aiTarget(viewCol c: Int, rows: [Int]) -> AITarget {
        AITarget(title: model.header(c), viewCol: c, sourceCol: model.sourceColumn(c),
                 viewRows: rows, sourceRows: rows.map(model.sourceRow))
    }

    // MARK: Duplikate

    /// Find, delete or export duplicates over selectable columns. Preselection: selected whole
    /// columns, otherwise all.
    @objc func csvFindDuplicates(_ sender: Any?) {
        endEditing(commit: true)
        let fullCols = selection.coversFullColumns(rowCount: model.rowCount) && selection.columnSet.count < model.columnCount
        let columns = (0..<model.columnCount).map { vc in
            DuplicatesModel.Column(id: model.sourceColumn(vc), title: model.header(vc),
                                   selected: !fullCols || selection.columnSet.contains(vc))
        }
        let vm = DuplicatesModel(columns: columns, input: model.pipelineInput(),
                                 allRows: model.allRowsInOrder, visibleRows: model.visibleRows)
        let host = NSHostingController(rootView: DuplicatesView(model: vm))
        host.sizingOptions = [.preferredContentSize]
        let model = self.model
        vm.onDelete = { [weak self, weak vm] rows in
            guard let self, self.model === model else { return }
            if let vm {
                let (spec, ok) = RowFilterSpec.current(of: model)
                if !vm.onlyVisible || ok {
                    let titles = vm.columns.filter(\.selected).map(\.title)
                    self.document.recordStep(.removeDuplicates(.init(columns: titles, options: vm.options,
                                                                     rows: vm.onlyVisible ? spec : nil)))
                }
            }
            self.document.deleteSourceRows(rows, actionName: String(localized: "Delete Duplicates"))
        }
        vm.onExport = { [weak self, weak host, weak vm] rows in
            guard let self, let window = host?.view.window else { return }
            self.exportRows(rows, suffix: String(localized: "Duplicates"), window: window) { vm?.note = $0 }
        }
        vm.onClose = { [weak self, weak host] in
            guard let host else { return }
            self?.dismiss(host)
        }
        presentAsSheet(host)
    }

    /// Write certain source rows (in this order) with all visible columns into a new file; format
    /// by file extension.
    func exportRows(_ rows: [Int32], suffix: String, window: NSWindow, done: @escaping (String) -> Void) {
        // only visible columns, titles to match (headerTitles includes hidden ones too)
        let snap = TableSnapshot(source: model.source, dialect: model.dialect, columns: model.columns,
                                 headers: model.hasHeaderRow ? (0..<model.columnCount).map(model.header) : nil,
                                 edits: model.edits, rows: rows)
        exportSnapshot(snap, suffix: suffix, window: window, done: done)
    }

    /// Write any table into a new file; format by file extension.
    func exportSnapshot(_ snap: TableSnapshot, suffix: String, window: NSWindow, done: @escaping (String) -> Void) {
        let panel = NSSavePanel()
        let formats: [OutputFormat] = [.csv, .tsv, .xlsx, .ods]
        panel.allowedContentTypes = formats.compactMap { UTType($0.typeIdentifier) }
        panel.showsContentTypes = true
        let base = (document.displayName as NSString).deletingPathExtension
        panel.nameFieldStringValue = String(localized: "\(base) – \(suffix).csv")
        let rows = (0..<snap.rowCount)
        let dialect = model.dialect
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            let fmt = OutputFormat.from(extension: url.pathExtension) ?? .csv
            DispatchQueue.global(qos: .userInitiated).async {
                let msg: String
                do {
                    try TableWriter.write(snap, format: fmt, dialect: fmt.dialect(basedOn: dialect), to: url)
                    msg = String(localized: "\(rows.count.formatted()) rows exported to “\(url.lastPathComponent)”.")
                } catch {
                    msg = String(localized: "Export failed: \(error.localizedDescription)")
                }
                DispatchQueue.main.async { done(msg) }
            }
        }
    }

    // MARK: Split / merge columns

    @objc func csvSplitColumn(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col, vc < model.columnCount else { return }
        let vm = SplitModel(title: model.header(vc), viewCol: vc, sourceCol: model.sourceColumn(vc),
                            snapshot: model.snapshot(), rows: model.allRowsInOrder)
        let host = NSHostingController(rootView: SplitColumnView(model: vm))
        vm.onApply = { [weak self] b in self?.applyColumnBuild(b) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    @objc func csvMergeColumns(_ sender: Any?) {
        endEditing(commit: true)
        let marked = selection.columnSet
        let cols = (0..<model.columnCount).map { vc in
            MergeModel.Column(id: model.sourceColumn(vc), viewCol: vc, title: model.header(vc),
                              selected: marked.count > 1 && marked.contains(vc))
        }
        let vm = MergeModel(columns: cols, snapshot: model.snapshot(), rows: model.allRowsInOrder)
        let host = NSHostingController(rootView: MergeColumnsView(model: vm))
        vm.onApply = { [weak self] b in self?.applyColumnBuild(b) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    func presentSheet<V: View>(_ host: NSHostingController<V>) {
        host.sizingOptions = [.preferredContentSize]
        presentAsSheet(host)
    }

    /// Create new columns, fill them and remove source columns if needed — one undo step.
    func applyColumnBuild(_ b: ColumnBuild) {
        let um = document.undoManager
        um?.beginUndoGrouping()
        document.recordStep(b.step)
        let newCols = document.insertColumns(at: b.afterViewCol + 1, titles: b.titles.map(uniqueColumnTitle))
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, r) in b.rows.enumerated() {
            for (j, c) in newCols.enumerated() where !b.values[i][j].isEmpty {
                changes.append((Int(r), c, b.values[i][j]))
            }
        }
        document.setCells(changes, actionName: b.actionName)
        if !b.removeSourceColumns.isEmpty {
            let remove = Set(b.removeSourceColumns)
            document.setColumns(model.columns.filter { !remove.contains($0) }, actionName: b.actionName)
        }
        um?.endUndoGrouping()
        um?.setActionName(b.actionName)
        let views = newCols.compactMap(model.viewColumn(forSource:))
        if let lo = views.min(), let hi = views.max() {
            setSelection { $0.selectColumns(lo...hi, rowCount: model.rowCount) }
            table.scrollColumnToVisible(hi)
        }
    }

    // MARK: Replace with IDs / resolve IDs

    /// Replace the selected columns with an ID column. The table is only changed once the key file
    /// has been saved — otherwise the mapping would be lost.
    @objc func csvPseudonymize(_ sender: Any?) {
        endEditing(commit: true)
        let marked = selection.columnSet
        let cols = (0..<model.columnCount).map { vc in
            PseudonymModel.Column(id: model.sourceColumn(vc), viewCol: vc, title: model.header(vc),
                                  selected: marked.contains(vc) && marked.count < model.columnCount)
        }
        let vm = PseudonymModel(columns: cols)
        let host = NSHostingController(rootView: PseudonymView(model: vm))
        vm.onApply = { [weak self, weak host] req in
            guard let self, let host else { return }
            self.dismiss(host)
            self.pseudonymize(req)
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    func pseudonymize(_ req: PseudonymModel.Request) {
        guard let window = view.window else { return }
        let model = self.model
        let views = req.columns.compactMap(model.viewColumn(forSource:))
        guard let firstView = views.min() else { return }
        // fix the title now (like applyColumnBuild) so key file and table carry the same one
        let idTitle = uniqueColumnTitle(req.idTitle)
        let input = model.pipelineInput()
        let rows = model.allRowsInOrder
        state.busy = String(localized: "Assigning IDs…")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try Pseudonyms.pseudonymize(input, rows: rows, columns: req.columns, titles: req.titles,
                                            idTitle: idTitle, extending: req.existing)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.state.busy = nil
                guard self.model === model else { return }
                switch result {
                case .failure(let e): NSAlert(error: e).beginSheetModal(for: window)
                case .success(nil): break
                case .success(let p?):
                    self.saveKey(p.key, suggested: req.existingURL, window: window) { [weak self] in
                        guard let self, self.model === model else { return }
                        // remove the replaced columns; the ID column takes the place of the first
                        // one
                        self.applyColumnBuild(ColumnBuild(afterViewCol: firstView - 1, titles: [idTitle], rows: rows,
                                                          values: p.ids.map { [$0] }, removeSourceColumns: req.columns,
                                                          actionName: String(localized: "Replace with IDs")))
                    }
                }
            }
        }
    }

    func saveKey(_ key: PseudonymKey, suggested: URL?, window: NSWindow, then apply: @escaping () -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.message = String(localized: "Save the key file – it maps the IDs back to the original values and must not be passed on.")
        panel.prompt = String(localized: "Save and Replace")
        if let suggested {
            panel.directoryURL = suggested.deletingLastPathComponent()
            panel.nameFieldStringValue = suggested.lastPathComponent
        } else {
            if let dir = (document.fileURL ?? document.originalURL)?.deletingLastPathComponent() { panel.directoryURL = dir }
            let base = (document.displayName as NSString).deletingPathExtension
            panel.nameFieldStringValue = String(localized: "\(base) – Key.csv")
        }
        // separator like the table, but always UTF-8 (BOM for Excel) with a header row: every value
        // must come back exactly
        var dialect = OutputFormat.csv.dialect(basedOn: model.dialect)
        dialect.encoding = .utf8
        dialect.hasBOM = true
        dialect.hasHeader = true
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            self?.state.busy = String(localized: "Saving key file…")
            DispatchQueue.global(qos: .userInitiated).async {
                let written = Result { try TableWriter.write(key.snapshot(dialect: dialect), format: .csv, dialect: dialect, to: url) }
                DispatchQueue.main.async {
                    self?.state.busy = nil
                    switch written {
                    case .success: apply()
                    case .failure(let e): NSAlert(error: e).beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    /// Read the key file and replace the ID column with the original columns again.
    @objc func csvResolveIDs(_ sender: Any?) {
        endEditing(commit: true)
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.message = String(localized: "Choose the key file to resolve the IDs with")
        panel.prompt = String(localized: "Resolve")
        if let dir = (document.fileURL ?? document.originalURL)?.deletingLastPathComponent() { panel.directoryURL = dir }
        let model = self.model
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            self.state.busy = String(localized: "Loading “\(url.lastPathComponent)”…")
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = Result { try PseudonymKey.read(Converter.load(url).0) }
                DispatchQueue.main.async {
                    self.state.busy = nil
                    guard self.model === model else { return }
                    switch loaded {
                    case .success(let key): self.resolve(key, window: window)
                    case .failure(let e): NSAlert(error: e).beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    func resolve(_ key: PseudonymKey, window: NSWindow) {
        let model = self.model
        let input = model.pipelineInput()
        let rows = model.allRowsInOrder
        // find the ID column by title, otherwise the column with the most known IDs
        let norm = { (s: String) in s.trimmingCharacters(in: .whitespaces).lowercased() }
        var idView = (0..<model.columnCount).first { norm(model.header($0)) == norm(key.idTitle) }
        if idView.map({ Pseudonyms.matchCount(input, rows: rows, column: model.sourceColumn($0), key: key) }) == 0 { idView = nil }
        if idView == nil {
            let best = (0..<model.columnCount)
                .map { ($0, Pseudonyms.matchCount(input, rows: rows, column: model.sourceColumn($0), key: key)) }
                .max { $0.1 < $1.1 }
            if let best, best.1 > 0 { idView = best.0 }
        }
        guard let idView else {
            let a = NSAlert()
            a.messageText = String(localized: "No matching ID column found")
            a.informativeText = String(localized: "No column of this table contains IDs from the key file (expected: column “\(key.idTitle)”).")
            a.beginSheetModal(for: window)
            return
        }
        let idCol = model.sourceColumn(idView)
        state.busy = String(localized: "Resolving IDs…")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Pseudonyms.resolve(input, rows: rows, idColumn: idCol, key: key)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.state.busy = nil
                guard let result, self.model === model, let idView = model.viewColumn(forSource: idCol) else { return }
                // unknown IDs (e.g. new rows from the recipient): keep the ID column
                let keepID = !result.unknown.isEmpty
                self.applyColumnBuild(ColumnBuild(afterViewCol: idView - 1, titles: key.titles, rows: rows,
                                                  values: result.values, removeSourceColumns: keepID ? [] : [idCol],
                                                  actionName: String(localized: "Resolve IDs")))
                guard keepID else { return }
                let a = NSAlert()
                a.messageText = String(localized: "\(result.unknown.count.formatted()) rows with unknown ID")
                a.informativeText = String(localized: "\(result.resolved.formatted()) rows were resolved. The other IDs are not in the key file (e.g. newly added rows); therefore the column “\(model.header(idView + key.titles.count))” is kept.")
                a.addButton(withTitle: String(localized: "Show Rows"))
                a.addButton(withTitle: "OK")
                let unknown = Set(result.unknown)
                a.beginSheetModal(for: window) { [weak self] resp in
                    if resp == .alertFirstButtonReturn { self?.showOnlyRows(unknown, title: String(localized: "Unknown IDs")) }
                }
            }
        }
    }

    // MARK: Spaltenprofil

    @objc func csvShowProfile(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col, vc < model.columnCount else { return }
        let cols = (0..<model.columnCount).map { ProfileModel.Column(id: model.sourceColumn($0), viewCol: $0, title: model.header($0)) }
        let vm = ProfileModel(columns: cols, selected: model.sourceColumn(vc), input: model.pipelineInput(),
                              rows: model.visibleRows ?? model.allRowsInOrder, isFiltered: model.isFiltered)
        let host = NSHostingController(rootView: ProfileView(model: vm))
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        vm.onShowRows = { [weak self, weak host] rows, title in
            guard let self, let host else { return }
            self.dismiss(host)
            self.showOnlyRows(rows, title: title)
        }
        vm.onFilterValue = { [weak self, weak host] sc, v in
            guard let self, let host else { return }
            self.dismiss(host)
            self.setFilter(ColumnFilter(condition: v.isEmpty ? .empty : .equals(v)), sourceColumn: sc)
        }
        vm.onFix = { [weak self, weak host] vc, expr in
            guard let self, let host else { return }
            self.dismiss(host)
            let rows = Array(0..<self.model.rowCount)
            DispatchQueue.main.async {
                self.presentGREL(targets: [self.aiTarget(viewCol: vc, rows: rows)], expression: expr)
            }
        }
        presentSheet(host)
    }

    // MARK: Compare with file

    @objc func csvCompareWithFile(_ sender: Any?) {
        endEditing(commit: true)
        chooseOtherTable(message: String(localized: "Compare this table with:"), prompt: String(localized: "Compare")) { [weak self] other in
            self?.presentCompare(other)
        }
    }

    func presentCompare(_ other: OtherTable) {
        let aSnap = model.snapshot()
        let aTitles = model.columnOrder.map(model.title(forSource:))
        let bSnap = other.snapshot, name = other.name
        let vm = CompareModel(otherName: name, a: aSnap, aTitles: aTitles, aRows: model.allRowsInOrder, b: bSnap,
                              bTitles: other.titles, bRows: other.rows)
        let host = NSHostingController(rootView: CompareView(model: vm))
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        vm.onMark = { [weak self] r, cols in
            guard let self else { return }
            var marks: [CellKey: String] = [:]
            for c in r.changed {
                for j in c.columns { marks[CellKey(Int(c.a), cols[j].a)] = bSnap.value(Int(c.b), cols[j].b) }
            }
            self.diffMarks = marks
            let title = String(localized: "Differences to “\(name)”")
            self.showOnlyRows(Set(r.changed.map(\.a) + r.removed), title: title)
            self.diffSubsetTitle = title
            self.table.reloadData()
        }
        vm.onExport = { [weak self, weak host, weak vm] rows, suffix in
            guard let self, let window = host?.view.window else { return }
            let snap = TableSnapshot.from(rows: rows, hasHeader: true, dialect: self.model.dialect)
            self.exportSnapshot(snap, suffix: suffix, window: window) { vm?.note = $0 }
        }
        vm.onExportOther = { [weak self, weak host, weak vm] rows in
            guard let self, let window = host?.view.window else { return }
            let snap = TableSnapshot(source: bSnap.source, dialect: bSnap.dialect, columns: bSnap.columns, headers: bSnap.headers,
                                     edits: bSnap.edits, rows: rows)
            self.exportSnapshot(snap, suffix: String(localized: "new in \((name as NSString).deletingPathExtension)"), window: window) { vm?.note = $0 }
        }
        presentSheet(host)
    }

    @objc func csvClearDiffMarks(_ sender: Any?) {
        diffMarks = [:]
        issueMarks = [:]
        if let t = issueSubsetTitle, model.rowSubsetTitle == t {
            issueSubsetTitle = nil
            model.rowSubset = nil
            model.rowSubsetTitle = nil
            document.runPipeline()
        }
        if let t = diffSubsetTitle, model.rowSubsetTitle == t {
            diffSubsetTitle = nil
            model.rowSubset = nil
            model.rowSubsetTitle = nil
            document.runPipeline()
        }
        table.reloadData()
    }
}

// MARK: Structure check

extension GridViewController {
    /// Data rows (source indices) named in the structure report.
    /// Structure repair: extra fields back into one column; columns beyond the header that are empty
    /// afterwards are removed — one undo step.
    func mergeExtraFields(rows: [Int32], expected: Int, column: Int) {
        let sep = String(UnicodeScalar(model.dialect.primarySeparator))
        let changes = StructureRepair.mergeExtraFields(model.source, rows: rows, expected: expected, column: column, separator: sep)
        guard !changes.isEmpty else { return }
        let name = String(localized: "Merge Extra Fields")
        document.undoGroup(name) {
            document.setCells(changes, actionName: name)
            let extra = model.columns.filter { $0 >= expected }
            let empty = extra.filter { c in (0..<model.dataRowCount).allSatisfy { model.sourceValue($0, c).isEmpty } }
            if !empty.isEmpty {
                let remove = Set(empty)
                document.setColumns(model.columns.filter { !remove.contains($0) }, actionName: name)
            }
        }
        document.updateStructureAfterRepair()
    }

    func structureRows(_ r: StructureReport) -> Set<Int32> {
        let start = model.source.dataStart
        var rows = Set<Int32>()
        for rec in r.deviatingRecords where rec >= start { rows.insert(Int32(rec - start)) }
        if let q = r.unclosedQuoteRecord, q >= start { rows.insert(Int32(q - start)) }
        return rows
    }

    @objc func csvShowStructure(_ sender: Any?) {
        endEditing(commit: true)
        guard let report = document.structureReport else { NSSound.beep(); return }
        let rows = structureRows(report)
        var view = StructureView(report: report, affectedRows: rows.count)
        // rows with more fields than the header (merge only for plain separated files)
        let expected = report.expectedFields
        let tooMany = report.checksFields && expected > 0
            ? rows.filter { Int($0) < model.source.rowCount && model.source.row(Int($0)).count > expected }.sorted() : []
        view.tooManyRows = tooMany.count
        view.columnTitles = (0..<expected).map { model.title(forSource: $0) }
        let host = NSHostingController(rootView: view)
        if !tooMany.isEmpty {
            view.onMerge = { [weak self, weak host] col in
                guard let self, let host else { return }
                self.dismiss(host)
                self.mergeExtraFields(rows: tooMany, expected: expected, column: col)
            }
        }
        view.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        view.onShowRows = { [weak self, weak host] in
            guard let self, let host else { return }
            self.dismiss(host)
            self.showOnlyRows(rows, title: String(localized: "Rows with structure problems"))
        }
        host.rootView = view
        presentSheet(host)
    }
}
