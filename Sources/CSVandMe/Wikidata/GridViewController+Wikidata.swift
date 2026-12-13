import AppKit
import CMCore
import CMWikidata
import SwiftUI

/// Wikidata: reconciliation, add values, candidates, QuickStatements.
extension GridViewController {
    // MARK: Hilfen

    /// View column from the menu item or the cursor.
    private func targetViewColumn(_ sender: Any?) -> Int? {
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col
        guard let vc, vc < model.columnCount else { return nil }
        return vc
    }

    func isWikidataColumn(viewCol vc: Int) -> Bool {
        let sc = model.sourceColumn(vc)
        if let known = wdStats[sc] { return known.total > 0 }
        return Pipeline.isWikidataColumn(model.pipelineInput(), column: sc)
    }

    /// Parsed cell with a small cache (the grid draws the same cells often).
    func parsedWikidataCell(_ raw: String) -> WDCell? {
        guard WDCell.isCell(raw) else { return nil }
        if let c = wdParseCache[raw] { return c }
        guard let c = WDCell.parse(raw) else { return nil }
        if wdParseCache.count > 4000 { wdParseCache.removeAll(keepingCapacity: true) }
        wdParseCache[raw] = c
        return c
    }

    private var otherColumns: [ReconcileModel.Column] {
        (0..<model.columnCount).map { ReconcileModel.Column(id: model.sourceColumn($0), title: model.header($0)) }
    }

    private func blockedWhileIndexing() -> Bool {
        if document.isIndexing { NSSound.beep(); return true }
        return false
    }

    // MARK: Abgleichen

    @objc func csvWikidataReconcile(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        let sc = model.sourceColumn(vc)
        let resume = isWikidataColumn(viewCol: vc)
        let vm = ReconcileModel(title: model.header(vc), viewCol: vc, sourceCol: sc,
                                columns: otherColumns.filter { $0.id != sc }, snapshot: model.snapshot(),
                                rows: model.allRowsInOrder, resume: resume)
        let host = NSHostingController(rootView: ReconcileView(model: vm))
        vm.onApplyColumn = { [weak self] b in self?.applyColumnBuild(b) }
        vm.onApplyCells = { [weak self] changes, name in self?.document.setCells(changes, actionName: name) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    /// Column with QIDs/URLs → new Wikidata column (labels from wikidata.org).
    @objc func csvWikidataFromIDs(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        let sc = model.sourceColumn(vc)
        let snap = model.snapshot(), rows = model.allRowsInOrder, title = model.header(vc)
        var idsOfRow: [Int32: [String]] = [:]
        var raw: [Int32: String] = [:]
        for r in rows {
            let v = snap.value(Int(r), sc)
            if v.isEmpty || WDCell.isCell(v) { continue }
            idsOfRow[r] = WDIDs.items(in: v)
            raw[r] = v
        }
        let all = Array(Set(idsOfRow.values.flatMap { $0 }))
        guard !all.isEmpty else {
            let alert = NSAlert()
            alert.messageText = String(localized: "No QIDs found")
            alert.informativeText = String(localized: "The column “\(title)” contains no Wikidata IDs like “Q64” or “https://www.wikidata.org/wiki/Q64”.")
            if let w = view.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            return
        }
        state.busy = String(localized: "Loading labels from Wikidata…")
        state.progress = 0
        let langs = WikidataPrefs.languages
        let ui = WeakRef(self)
        Task { [weak self] in
            do {
                let terms = try await WikidataAPI.terms(all, languages: langs) { n in
                    Task { @MainActor in ui.value?.state.progress = Double(n) / Double(all.count) }
                }
                guard let self else { return }
                self.state.busy = nil
                self.state.progress = nil
                let values: [[String]] = rows.map { r in
                    guard let ids = idsOfRow[r], let text = raw[r] else { return [""] }
                    let known = ids.filter { terms[$0] != nil }
                    if known.isEmpty { return [WDCell(query: text, status: .none).encoded()] }
                    return [WDCell(query: text, status: .matched,
                                   values: known.map { WDValue.item($0, terms[$0]?.label) }).encoded()]
                }
                self.applyColumnBuild(ColumnBuild(afterViewCol: vc, titles: ["\(title) (Wikidata)"], rows: rows, values: values,
                                                  removeSourceColumns: [], actionName: String(localized: "QIDs as Wikidata Column")))
            } catch {
                self?.state.busy = nil
                self?.state.progress = nil
                self?.presentError(error)
            }
        }
    }

    /// Reconciliation via unique identifiers (domain, register number …).
    @objc func csvWikidataQuickReconcile(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        let sc = model.sourceColumn(vc)
        let vm = QuickReconModel(title: model.header(vc), viewCol: vc, sourceCol: sc,
                                 snapshot: model.snapshot(), rows: model.allRowsInOrder,
                                 columns: otherColumns.filter { $0.id != sc })
        let host = NSHostingController(rootView: QuickReconView(model: vm))
        vm.onApply = { [weak self] b in self?.applyColumnBuild(b) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: Clicks in Wikidata cells (QID, ✓, ✓✓, Search)

    func performWikidataAction(_ action: WDCellAction, at p: CellPos) {
        guard p.row < model.rowCount, p.col < model.columnCount else { return }
        let raw = model.value(p.row, p.col)
        switch action {
        case .open(let id):
            openWikidata(id)
        case .search:
            showCandidatePopover(at: p)
        case .match(let i, let all):
            guard var c = WDCell.parse(raw), i < c.candidates.count, let id = c.candidates[i].id else { return }
            c.values = [.item(id, c.candidates[i].label)]
            c.status = .matched
            commitWikidataCell(c, replacing: raw, at: p, all: all)
        case .newItem(let all):
            guard var c = WDCell.parse(raw) else { return }
            c.values = []
            c.status = .new
            commitWikidataCell(c, replacing: raw, at: p, all: all)
        }
    }

    /// Set a new cell — with `all` in all byte-identical cells of the column (one undo step).
    func commitWikidataCell(_ cell: WDCell, replacing raw: String, at p: CellPos, all: Bool) {
        let sc = model.sourceColumn(p.col)
        let value = cell.encoded()
        var targets: [Int] = [model.sourceRow(p.row)]
        if all {
            targets = model.allRowsInOrder.compactMap { r in model.sourceValue(Int(r), sc) == raw ? Int(r) : nil }
        }
        let changes = targets.map { (row: $0, col: sc, value: Optional(value)) }
        let name = cell.status == .new ? String(localized: "Mark as New Item") : String(localized: "Confirm Wikidata Match")
        document.setCells(changes, actionName: changes.count > 1 ? String(localized: "\(name) (\(changes.count.formatted()) cells)") : name)
        scheduleWikidataStats(delay: 0.05)
    }

    // MARK: Facetten (Seitenleiste)

    func applyWikidataFacets(_ facets: [Int: WDFacet]) {
        model.wdFacets = facets.filter { $0.value.isActive }
        document.runPipeline()
        scheduleWikidataStats(delay: 0.05)
    }

    func updateWikidataCursorColumn() {
        guard let c = selection.cursor?.col, c < model.columnCount else {
            wikidataPanel.cursorColumnTitle = nil
            wikidataPanel.cursorColumn = nil
            return
        }
        wikidataPanel.cursorColumnTitle = model.header(c)
        let sc = model.sourceColumn(c)
        if wikidataPanel.cursorColumn != sc { wikidataPanel.cursorColumn = sc }
    }

    // MARK: Tall rows (candidates below each other)

    /// At most this many rows: with variable row heights NSTableView queries every row.
    static let inlineRowLimit = 200_000

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row < model.rowCount, let n = inlineLines[Int32(model.sourceRow(row))] else { return tableView.rowHeight }
        return tableView.rowHeight + CGFloat(n + 1) * GridCellView.inlineLineHeight + 3
    }

    private func setInlineLines(_ new: [Int32: Int]) {
        guard new != inlineLines else { return }
        let wasVariable = !inlineLines.isEmpty
        inlineLines = new
        if wasVariable != !new.isEmpty {
            // NSTableView remembers whether the delegate implements heightOfRow
            table.delegate = nil
            table.delegate = self
            table.reloadData()
        } else if table.numberOfRows > 0 {
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
            let rows = table.rows(in: table.visibleRect)
            if rows.length > 0 {
                table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                                 columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
            }
        }
        ruler?.needsDisplay = true
    }

    // MARK: Add values

    @objc func csvWikidataExtend(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        guard isWikidataColumn(viewCol: vc) else {
            notWikidataAlert(vc)
            return
        }
        let vm = ExtendModel(title: model.header(vc), viewCol: vc, sourceCol: model.sourceColumn(vc),
                             snapshot: model.snapshot(), rows: model.allRowsInOrder)
        let host = NSHostingController(rootView: ExtendView(model: vm))
        vm.onApply = { [weak self] b in self?.applyColumnBuild(b) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    private func notWikidataAlert(_ vc: Int) {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(model.header(vc))” is not a Wikidata column")
        alert.informativeText = String(localized: "Reconcile the column with Wikidata first (Wikidata ▸ Reconcile Column…) or use a column with QIDs.")
        if let w = view.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
    }

    // MARK: Edit cells (selection)

    /// Applies `f` to all selected Wikidata cells — one undo step.
    private func transformSelectedCells(_ name: String, _ f: (inout WDCell) -> Bool) {
        endEditing(commit: true)
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (r, c) in selectedCells() {
            let raw = model.value(r, c)
            guard var cell = WDCell.parse(raw), f(&cell) else { continue }
            let new = cell.encoded()
            if new != raw { changes.append((model.sourceRow(r), model.sourceColumn(c), new)) }
        }
        if changes.isEmpty { NSSound.beep(); return }
        document.setCells(changes, actionName: name)
    }

    @objc func csvWikidataConfirmBest(_ sender: Any?) {
        transformSelectedCells(String(localized: "Confirm Best Candidate")) { c in
            guard c.status == .candidates, let best = c.candidates.first, let id = best.id else { return false }
            if !c.values.contains(where: { $0.id == id }) { c.values.append(.item(id, best.label)) }
            c.status = .matched
            return true
        }
    }

    @objc func csvWikidataMarkNew(_ sender: Any?) {
        transformSelectedCells(String(localized: "Mark as New Item")) { c in
            guard c.property == nil, c.status != .new else { return false }
            c.status = .new
            c.values = []
            return true
        }
    }

    /// All unconfirmed cells of the column (candidates, no match) as new item — one undo step.
    @objc func csvWikidataMarkUnconfirmedNew(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        let sc = model.sourceColumn(vc)
        var changes: [(row: Int, col: Int, value: String?)] = []
        for r in model.allRowsInOrder {
            let raw = model.sourceValue(Int(r), sc)
            guard var c = WDCell.parse(raw), c.property == nil, c.status == .candidates || c.status == .none else { continue }
            c.status = .new
            c.values = []
            changes.append((Int(r), sc, c.encoded()))
        }
        guard !changes.isEmpty else { NSSound.beep(); return }
        document.setCells(changes, actionName: String(localized: "Mark \(changes.count.formatted()) Unconfirmed as New Item"))
        scheduleWikidataStats(delay: 0.05)
    }

    @objc func csvWikidataReset(_ sender: Any?) {
        transformSelectedCells(String(localized: "Reset Reconciliation")) { c in
            guard c.property == nil else { return false }
            c.status = c.candidates.isEmpty ? .none : .candidates
            c.values = []
            return true
        }
    }

    @objc func csvWikidataRemoveCandidates(_ sender: Any?) {
        transformSelectedCells(String(localized: "Remove Candidates")) { c in
            guard !c.candidates.isEmpty, c.status != .candidates else { return false }
            c.candidates = []
            return true
        }
    }

    /// Show rows with unconfirmed cells (candidates, no match, not queried) of the cursor column.
    @objc func csvWikidataShowUnconfirmed(_ sender: Any?) {
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        let sc = model.sourceColumn(vc)
        let snap = model.snapshot(), all = model.allRowsInOrder
        var rows = Set<Int32>()
        for r in all {
            if let s = WDCell.quickStatus(snap.value(Int(r), sc)), s == .candidates || s == .none || s == .pending {
                rows.insert(r)
            }
        }
        if rows.isEmpty {
            NSSound.beep()
            return
        }
        showOnlyRows(rows, title: String(localized: "Unconfirmed: \(model.header(vc))"))
    }

    /// Wikidata column as text: new columns “QID” and “Label”.
    @objc func csvWikidataAsText(_ sender: Any?) {
        endEditing(commit: true)
        guard let vc = targetViewColumn(sender), !blockedWhileIndexing() else { return }
        guard isWikidataColumn(viewCol: vc) else { notWikidataAlert(vc); return }
        let sc = model.sourceColumn(vc), title = model.header(vc)
        let snap = model.snapshot(), rows = model.allRowsInOrder
        let values: [[String]] = rows.map { r in
            guard let c = WDCell.parse(snap.value(Int(r), sc)) else { return ["", ""] }
            let ids = c.values.compactMap(\.id).joined(separator: "; ")
            return [ids, c.status == .matched || c.status == .new ? c.values.map(\.displayText).joined(separator: "; ") : ""]
        }
        applyColumnBuild(ColumnBuild(afterViewCol: vc, titles: ["\(title) QID", "\(title) Label"], rows: rows, values: values,
                                     removeSourceColumns: [], actionName: String(localized: "Wikidata Column as Text")))
    }

    // MARK: Kandidaten-Popover

    func showCandidatePopover(at p: CellPos) {
        guard p.row < model.rowCount, p.col < model.columnCount else { return }
        let raw = model.value(p.row, p.col)
        guard let cell = WDCell.parse(raw) else { return }
        let sc = model.sourceColumn(p.col)
        let srcRow = model.sourceRow(p.row)
        // identical cells (byte-identical) in the column
        let all = model.allRowsInOrder
        var identical: [Int] = []
        for r in all where model.sourceValue(Int(r), sc) == raw { identical.append(Int(r)) }

        let vm = CandidateModel(cell: cell, identicalCount: identical.count)
        let pop = NSPopover()
        pop.behavior = .transient
        vm.onCommit = { [weak self] new, all in
            guard let self else { return }
            let value = new?.encoded() ?? ""
            let targets = all ? identical : [srcRow]
            let changes = targets.compactMap { r -> (row: Int, col: Int, value: String?)? in
                self.model.sourceValue(r, sc) == value ? nil : (r, sc, value)
            }
            self.document.setCells(changes, actionName: changes.count > 1 ? String(localized: "Confirm Wikidata Cells") : String(localized: "Confirm Wikidata Cell"))
            // further changes in the popover refer to the new cell
            identical = targets
        }
        vm.onEditRaw = { [weak self, weak pop] in
            pop?.close()
            self?.beginEditing(at: p, raw: true)
        }
        let host = NSHostingController(rootView: CandidateView(model: vm, close: { [weak pop] in pop?.close() }))
        host.sizingOptions = [.preferredContentSize]
        pop.contentViewController = host
        popover = pop
        setSelection { $0.select(p) }
        let anchor = cellFrame(p)
        pop.show(relativeTo: anchor.rect, of: anchor.view, preferredEdge: .maxY)
    }

    // MARK: Links

    func openWikidata(_ id: String) { WikidataPrefs.open(id) }

    @objc func csvWikidataOpen(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { openWikidata(id) }
    }

    @objc func csvWikidataCopyID(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ids, forType: .string)
    }

    /// Copy the selection as displayed text (labels instead of JSON).
    @objc func csvCopyAsText(_ sender: Any?) {
        let cells = selectedCells()
        guard !cells.isEmpty else { return }
        let rows = Dictionary(grouping: cells, by: \.0).sorted { $0.key < $1.key }
        let text = rows.map { _, cs in
            cs.sorted { $0.1 < $1.1 }.map { CellDisplay.text(model.value($0.0, $0.1)) }.joined(separator: "\t")
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Context menu items for a Wikidata cell.
    func wikidataCellMenuItems(_ raw: String, at p: CellPos) -> [NSMenuItem] {
        guard let cell = WDCell.parse(raw) else { return [] }
        var out: [NSMenuItem] = []
        let linked = cell.values.filter { $0.id != nil } + (cell.status == .candidates ? cell.candidates.prefix(1).filter { $0.id != nil } : [])
        if linked.count == 1, let id = linked[0].id {
            out.append(menuItem(String(localized: "Open in Wikidata (\(id))"), #selector(csvWikidataOpen(_:)), id))
        } else if linked.count > 1 {
            let sub = NSMenu()
            for v in linked.prefix(30) {
                sub.addItem(menuItem("\(v.displayText) (\(v.id!))", #selector(csvWikidataOpen(_:)), v.id!))
            }
            let i = NSMenuItem(title: String(localized: "Open in Wikidata"), action: nil, keyEquivalent: "")
            i.submenu = sub
            out.append(i)
        }
        let ids = cell.ids
        if !ids.isEmpty {
            out.append(menuItem(ids.count == 1 ? String(localized: "Copy QID") : String(localized: "Copy QIDs"), #selector(csvWikidataCopyID(_:)), ids.joined(separator: "; ")))
        }
        out.append(menuItem(String(localized: "Copy as Text"), #selector(csvCopyAsText(_:)), nil))
        if cell.property == nil {
            out.append(menuItem(String(localized: "Candidates…"), #selector(csvWikidataShowCandidates(_:)), [p.row, p.col]))
            if cell.status == .candidates {
                out.append(menuItem(String(localized: "Confirm Best Candidate"), #selector(csvWikidataConfirmBest(_:)), nil))
            }
        }
        return out
    }

    @objc func csvWikidataShowCandidates(_ sender: Any?) {
        if let rc = (sender as? NSMenuItem)?.representedObject as? [Int], rc.count == 2 {
            showCandidatePopover(at: CellPos(row: rc[0], col: rc[1]))
        } else if let c = selection.cursor {
            showCandidatePopover(at: c)
        }
    }

    /// Submenu “Wikidata” for the column header and context menus.
    func wikidataSubmenu(viewColumn vc: Int) -> NSMenuItem {
        let m = NSMenu()
        let wd = isWikidataColumn(viewCol: vc)
        m.addItem(menuItem(wd ? String(localized: "Continue Reconciliation…") : String(localized: "Reconcile with Wikidata…"), #selector(csvWikidataReconcile(_:)), vc))
        if wd {
            m.addItem(menuItem(String(localized: "Add Values…"), #selector(csvWikidataExtend(_:)), vc))
            m.addItem(menuItem(String(localized: "Show Unconfirmed"), #selector(csvWikidataShowUnconfirmed(_:)), vc))
            m.addItem(menuItem(String(localized: "All Unconfirmed as New Item"), #selector(csvWikidataMarkUnconfirmedNew(_:)), vc))
            m.addItem(menuItem(String(localized: "As Text (QID, Label)…"), #selector(csvWikidataAsText(_:)), vc))
        } else {
            m.addItem(menuItem(String(localized: "Reconcile via Identifier…"), #selector(csvWikidataQuickReconcile(_:)), vc))
            m.addItem(menuItem(String(localized: "Use Column with QIDs"), #selector(csvWikidataFromIDs(_:)), vc))
        }
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "QuickStatements Schema…"), #selector(csvQuickStatementsSchema(_:)), nil))
        m.addItem(menuItem(String(localized: "Export QuickStatements…"), #selector(csvQuickStatementsExport(_:)), nil))
        let i = NSMenuItem(title: "Wikidata", action: nil, keyEquivalent: "")
        i.submenu = m
        return i
    }

    // MARK: QuickStatements

    private var allColumnTitles: [String] { model.columnOrder.map(model.title(forSource:)) }

    private var wikidataColumnTitles: [String] {
        let input = model.pipelineInput()
        return model.columnOrder.filter { wdStats[$0].map { $0.total > 0 } ?? Pipeline.isWikidataColumn(input, column: $0) }
            .map(model.title(forSource:))
    }

    /// Sheets never wider than the window (otherwise AppKit cuts them off).
    func sheetWidth(preferred: CGFloat) -> CGFloat {
        guard let w = view.window?.frame.width else { return preferred }
        return max(640, min(preferred, w - 60))
    }

    /// Column title → first non-empty value (as text, truncated) — examples in the schema.
    private func columnSamples() -> [String: String] {
        let rows = model.allRowsInOrder.prefix(500)
        var out: [String: String] = [:]
        for c in model.columnOrder {
            let title = model.title(forSource: c)
            guard out[title] == nil else { continue }
            for r in rows {
                let v = CellDisplay.text(model.sourceValue(Int(r), c)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty {
                    out[title] = v.count > 80 ? String(v.prefix(80)) + "…" : v
                    break
                }
            }
        }
        return out
    }

    @objc func csvQuickStatementsSchema(_ sender: Any?) {
        endEditing(commit: true)
        let vm = QSSchemaModel(schema: document.qsSchema, columns: allColumnTitles, wikidataColumns: wikidataColumnTitles,
                               samples: columnSamples())
        vm.width = sheetWidth(preferred: 1000)
        let host = NSHostingController(rootView: QSSchemaView(model: vm))
        vm.onSave = { [weak self] s in self?.document.setQSSchema(s) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        vm.onExport = { [weak self] s in
            DispatchQueue.main.async { self?.presentQSExport(s) }
        }
        presentSheet(host)
    }

    @objc func csvQuickStatementsExport(_ sender: Any?) {
        endEditing(commit: true)
        guard let s = document.qsSchema, !s.statements.isEmpty || !s.terms.isEmpty else {
            csvQuickStatementsSchema(sender)
            return
        }
        presentQSExport(s)
    }

    private func presentQSExport(_ schema: QSSchema) {
        guard !blockedWhileIndexing() else { return }
        // title → source column (also hidden ones); the first wins
        var colOf: [String: Int] = [:]
        for c in model.columnOrder where colOf[model.title(forSource: c)] == nil { colOf[model.title(forSource: c)] = c }
        let snap = model.snapshot()
        let all = model.allRowsInOrder
        let visible = (0..<model.rowCount).map { Int32(model.sourceRow($0)) }
        let make: (Bool) -> (rows: [Int32], value: (Int32, String) -> String?, rowLabel: (Int32) -> Int) = { onlyVisible in
            let rows = onlyVisible ? visible : all
            var pos: [Int32: Int] = [:]
            pos.reserveCapacity(rows.count)
            for (i, r) in rows.enumerated() { pos[r] = i + 1 }
            return (rows, { r, title in colOf[title].map { snap.value(Int(r), $0) } }, { pos[$0] ?? Int($0) + 1 })
        }
        let base = (document.displayName as NSString).deletingPathExtension
        let vm = QSExportModel(schema: schema, baseName: base, numbers: NumberParser(dialect: model.dialect), make: make)
        vm.width = sheetWidth(preferred: 820)
        let host = NSHostingController(rootView: QSExportView(model: vm))
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        vm.onShowRows = { [weak self, weak host] rows, title in
            if let host { self?.dismiss(host) }
            self?.showOnlyRows(rows, title: title)
        }
        presentSheet(host)
        vm.window = host.view.window
    }

    // MARK: Status per column (bar in the header)

    func scheduleWikidataStats(delay: Double = 0.3) {
        wdStatsWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.computeWikidataStats() }
        wdStatsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func computeWikidataStats() {
        wdStatsToken?.cancel()
        let token = CancelToken()
        wdStatsToken = token
        let input = model.pipelineInput()
        let cols = model.columns
        let facets = model.wdFacets
        let rowCount = model.rowCount
        let wantInline = wikidataPanel.inlineCandidates && rowCount <= Self.inlineRowLimit
        wikidataPanel.inlineDisabledReason = wikidataPanel.inlineCandidates && !wantInline
            ? String(localized: "With more than \(Self.inlineRowLimit.formatted()) rows only via double-click.") : nil
        let hadStats = !wdStats.isEmpty
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var out: [Int: WDColumnStats] = [:]
            for c in cols {
                if token.isCancelled { return }
                if let s = Pipeline.wikidataStats(input, column: c, cancel: token), s.total > 0 { out[c] = s }
            }
            let wdCols = cols.filter { out[$0] != nil }
            let counts = wdCols.isEmpty ? [:] : (Pipeline.wikidataFacetCounts(input, columns: wdCols, facets: facets, cancel: token) ?? [:])
            let inline = wantInline && !wdCols.isEmpty
                ? (Pipeline.wikidataCandidateRows(input, columns: wdCols.filter { (out[$0]?.candidates ?? 0) + (out[$0]?.none ?? 0) > 0 },
                                                  cap: GridCellView.maxInlineCandidates, cancel: token) ?? [:])
                : [:]
            if token.isCancelled { return }
            DispatchQueue.main.async {
                guard let self, self.wdStatsToken === token else { return }
                self.wdStatsToken = nil
                if out != self.wdStats {
                    self.wdStats = out
                    self.applyWikidataHeaderStats()
                }
                self.wikidataPanel.update(columns: wdCols.map { .init(id: $0, title: self.model.title(forSource: $0)) },
                                          counts: counts)
                self.setInlineLines(inline)
                if !hadStats && !out.isEmpty { self.state.revealWikidataSidebar?() }
            }
        }
    }

    func applyWikidataHeaderStats() {
        for col in table.tableColumns {
            guard let cell = col.headerCell as? GridHeaderCell, let sc = Int(col.identifier.rawValue.dropFirst()) else { continue }
            let s = wdStats[sc]
            cell.wdStats = s
            col.headerToolTip = s.map { s in
                var parts = [String(localized: "\(s.matched.formatted()) confirmed"), String(localized: "\(s.candidates.formatted()) candidates"),
                             String(localized: "\(s.none.formatted()) without match")]
                if s.new > 0 { parts.append(String(localized: "\(s.new.formatted()) new")) }
                if s.pending > 0 { parts.append(String(localized: "\(s.pending.formatted()) not queried")) }
                return "Wikidata: " + parts.joined(separator: " · ")
            }
        }
        table.headerView?.needsDisplay = true
    }

    /// Tooltip of a Wikidata cell's first line: values with description and qualifiers; the
    /// candidates only when they are not shown below each other (those lines have own tooltips).
    func wikidataTooltip(_ c: WDCell, listsCandidates: Bool = true) -> String {
        var lines: [String] = []
        if let q = c.query { lines.append(String(localized: "Query: \(q)")) }
        lines.append(String(localized: "Status: \(c.status.title)") + (c.property.map { " · \($0)" } ?? ""))
        for v in c.values.prefix(20) {
            var l = "• " + v.displayText
            if let id = v.id { l += " (\(id))" }
            if v.rank == "p" { l += " ★" }
            lines.append(l)
            for q in v.qualifiers {
                lines.append("    \(q.property): " + q.values.map(\.displayText).joined(separator: ", "))
            }
        }
        if c.values.count > 20 || c.more { lines.append("…") }
        if listsCandidates, c.status == .candidates, !c.candidates.isEmpty {
            lines.append(String(localized: "Candidates:"))
            for k in c.candidates {
                var l = "  ? \(k.label ?? "") (\(k.id ?? ""))"
                if let s = k.score { l += " · \(Int(s))" }
                if let d = k.desc { l += " – \(d)" }
                lines.append(l)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Menu validation

    func validateWikidataItem(_ item: NSMenuItem) -> Bool? {
        let busy = document.isIndexing
        let hasTarget = item.representedObject != nil || selection.cursor != nil
        switch item.action {
        case #selector(csvWikidataReconcile(_:)), #selector(csvWikidataFromIDs(_:)), #selector(csvWikidataQuickReconcile(_:)):
            return hasTarget && model.rowCount > 0 && !busy
        case #selector(csvWikidataExtend(_:)), #selector(csvWikidataShowUnconfirmed(_:)), #selector(csvWikidataAsText(_:)),
             #selector(csvWikidataMarkUnconfirmedNew(_:)):
            return hasTarget && model.rowCount > 0 && !busy
        case #selector(csvWikidataConfirmBest(_:)), #selector(csvWikidataMarkNew(_:)), #selector(csvWikidataReset(_:)),
             #selector(csvWikidataRemoveCandidates(_:)), #selector(csvCopyAsText(_:)):
            return !selection.isEmpty && model.rowCount > 0
        case #selector(csvWikidataShowCandidates(_:)):
            guard let c = selection.cursor, c.row < model.rowCount, c.col < model.columnCount else { return false }
            return WDCell.isCell(model.value(c.row, c.col))
        case #selector(csvQuickStatementsSchema(_:)), #selector(csvQuickStatementsExport(_:)):
            return model.columnCount > 0 && !busy
        default:
            return nil
        }
    }
}
