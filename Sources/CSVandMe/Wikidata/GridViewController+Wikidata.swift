import AppKit
import CMCore
import CMWikidata
import SwiftUI

/// Wikidata: Abgleich, Werte hinzufügen, Kandidaten, QuickStatements.
extension GridViewController {
    // MARK: Hilfen

    /// Ansichtsspalte aus Menüeintrag oder Cursor.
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

    /// Geparste Zelle mit kleinem Cache (das Raster zeichnet dieselben Zellen oft).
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

    /// Spalte mit QIDs/URLs → neue Wikidata-Spalte (Labels von wikidata.org).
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
            alert.messageText = "Keine QIDs gefunden"
            alert.informativeText = "Die Spalte „\(title)“ enthält keine Wikidata-IDs wie „Q64“ oder „https://www.wikidata.org/wiki/Q64“."
            if let w = view.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
            return
        }
        state.busy = "Lade Labels von Wikidata …"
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
                                                  removeSourceColumns: [], actionName: "QIDs als Wikidata-Spalte"))
            } catch {
                self?.state.busy = nil
                self?.state.progress = nil
                self?.presentError(error)
            }
        }
    }

    /// Abgleich über eindeutige Identifier (Domain, Registernummer …).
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

    // MARK: Klicks in Wikidata-Zellen (QID, ✓, ✓✓, Suchen)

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

    /// Neue Zelle setzen — bei `all` in allen byte-gleichen Zellen der Spalte (ein Widerrufen-Schritt).
    func commitWikidataCell(_ cell: WDCell, replacing raw: String, at p: CellPos, all: Bool) {
        let sc = model.sourceColumn(p.col)
        let value = cell.encoded()
        var targets: [Int] = [model.sourceRow(p.row)]
        if all {
            targets = model.allRowsInOrder.compactMap { r in model.sourceValue(Int(r), sc) == raw ? Int(r) : nil }
        }
        let changes = targets.map { (row: $0, col: sc, value: Optional(value)) }
        let name = cell.status == .new ? "Als neues Item markieren" : "Wikidata-Treffer bestätigen"
        document.setCells(changes, actionName: changes.count > 1 ? "\(name) (\(changes.count.formatted()) Zellen)" : name)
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
            return
        }
        wikidataPanel.cursorColumnTitle = model.header(c)
    }

    // MARK: Hohe Zeilen (Kandidaten untereinander)

    /// Höchstens so viele Zeilen: variable Zeilenhöhen fragt NSTableView für jede Zeile ab.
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
            // NSTableView merkt sich, ob der Delegate heightOfRow kann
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

    // MARK: Werte hinzufügen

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
        alert.messageText = "„\(model.header(vc))“ ist keine Wikidata-Spalte"
        alert.informativeText = "Gleiche die Spalte zuerst mit Wikidata ab (Wikidata ▸ Spalte abgleichen …) oder übernimm eine Spalte mit QIDs."
        if let w = view.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
    }

    // MARK: Zellen bearbeiten (Auswahl)

    /// Wendet `f` auf alle markierten Wikidata-Zellen an — ein Widerrufen-Schritt.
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
        transformSelectedCells("Besten Kandidaten bestätigen") { c in
            guard c.status == .candidates, let best = c.candidates.first, let id = best.id else { return false }
            if !c.values.contains(where: { $0.id == id }) { c.values.append(.item(id, best.label)) }
            c.status = .matched
            return true
        }
    }

    @objc func csvWikidataMarkNew(_ sender: Any?) {
        transformSelectedCells("Als neues Item markieren") { c in
            guard c.property == nil, c.status != .new else { return false }
            c.status = .new
            c.values = []
            return true
        }
    }

    /// Alle unbestätigten Zellen der Spalte (Kandidaten, kein Treffer) als neues Item — ein Widerrufen-Schritt.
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
        document.setCells(changes, actionName: "\(changes.count.formatted()) unbestätigte als neues Item markieren")
        scheduleWikidataStats(delay: 0.05)
    }

    @objc func csvWikidataReset(_ sender: Any?) {
        transformSelectedCells("Abgleich zurücksetzen") { c in
            guard c.property == nil else { return false }
            c.status = c.candidates.isEmpty ? .none : .candidates
            c.values = []
            return true
        }
    }

    @objc func csvWikidataRemoveCandidates(_ sender: Any?) {
        transformSelectedCells("Kandidaten entfernen") { c in
            guard !c.candidates.isEmpty, c.status != .candidates else { return false }
            c.candidates = []
            return true
        }
    }

    /// Zeilen mit unbestätigten Zellen (Kandidaten, kein Treffer, nicht abgefragt) der Cursorspalte zeigen.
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
        showOnlyRows(rows, title: "Unbestätigt: \(model.header(vc))")
    }

    /// Wikidata-Spalte als Text: neue Spalten „QID“ und „Label“.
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
                                     removeSourceColumns: [], actionName: "Wikidata-Spalte als Text"))
    }

    // MARK: Kandidaten-Popover

    func showCandidatePopover(at p: CellPos) {
        guard p.row < model.rowCount, p.col < model.columnCount else { return }
        let raw = model.value(p.row, p.col)
        guard let cell = WDCell.parse(raw) else { return }
        let sc = model.sourceColumn(p.col)
        let srcRow = model.sourceRow(p.row)
        // gleiche Zellen (byte-gleich) in der Spalte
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
            self.document.setCells(changes, actionName: changes.count > 1 ? "Wikidata-Zellen bestätigen" : "Wikidata-Zelle bestätigen")
            // weitere Änderungen im Popover beziehen sich auf die neue Zelle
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
        let rect = table.frameOfCell(atColumn: p.col, row: p.row)
        pop.show(relativeTo: rect, of: table, preferredEdge: .maxY)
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

    /// Markierung als angezeigter Text kopieren (Labels statt JSON).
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

    /// Kontextmenü-Einträge für eine Wikidata-Zelle.
    func wikidataCellMenuItems(_ raw: String, at p: CellPos) -> [NSMenuItem] {
        guard let cell = WDCell.parse(raw) else { return [] }
        var out: [NSMenuItem] = []
        let linked = cell.values.filter { $0.id != nil } + (cell.status == .candidates ? cell.candidates.prefix(1).filter { $0.id != nil } : [])
        if linked.count == 1, let id = linked[0].id {
            out.append(menuItem("In Wikidata öffnen (\(id))", #selector(csvWikidataOpen(_:)), id))
        } else if linked.count > 1 {
            let sub = NSMenu()
            for v in linked.prefix(30) {
                sub.addItem(menuItem("\(v.displayText) (\(v.id!))", #selector(csvWikidataOpen(_:)), v.id!))
            }
            let i = NSMenuItem(title: "In Wikidata öffnen", action: nil, keyEquivalent: "")
            i.submenu = sub
            out.append(i)
        }
        let ids = cell.ids
        if !ids.isEmpty {
            out.append(menuItem(ids.count == 1 ? "QID kopieren" : "QIDs kopieren", #selector(csvWikidataCopyID(_:)), ids.joined(separator: "; ")))
        }
        out.append(menuItem("Als Text kopieren", #selector(csvCopyAsText(_:)), nil))
        if cell.property == nil {
            out.append(menuItem("Kandidaten …", #selector(csvWikidataShowCandidates(_:)), [p.row, p.col]))
            if cell.status == .candidates {
                out.append(menuItem("Besten Kandidaten bestätigen", #selector(csvWikidataConfirmBest(_:)), nil))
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

    /// Untermenü „Wikidata“ für Spaltenkopf und Kontextmenüs.
    func wikidataSubmenu(viewColumn vc: Int) -> NSMenuItem {
        let m = NSMenu()
        let wd = isWikidataColumn(viewCol: vc)
        m.addItem(menuItem(wd ? "Abgleich fortsetzen …" : "Mit Wikidata abgleichen …", #selector(csvWikidataReconcile(_:)), vc))
        if wd {
            m.addItem(menuItem("Werte hinzufügen …", #selector(csvWikidataExtend(_:)), vc))
            m.addItem(menuItem("Unbestätigte zeigen", #selector(csvWikidataShowUnconfirmed(_:)), vc))
            m.addItem(menuItem("Alle unbestätigten als neues Item", #selector(csvWikidataMarkUnconfirmedNew(_:)), vc))
            m.addItem(menuItem("Als Text (QID, Label) …", #selector(csvWikidataAsText(_:)), vc))
        } else {
            m.addItem(menuItem("Über Identifier abgleichen …", #selector(csvWikidataQuickReconcile(_:)), vc))
            m.addItem(menuItem("Spalte mit QIDs übernehmen", #selector(csvWikidataFromIDs(_:)), vc))
        }
        m.addItem(.separator())
        m.addItem(menuItem("QuickStatements-Schema …", #selector(csvQuickStatementsSchema(_:)), nil))
        m.addItem(menuItem("QuickStatements exportieren …", #selector(csvQuickStatementsExport(_:)), nil))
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

    /// Sheets nie breiter als das Fenster (sonst schneidet AppKit sie ab).
    func sheetWidth(preferred: CGFloat) -> CGFloat {
        guard let w = view.window?.frame.width else { return preferred }
        return max(640, min(preferred, w - 60))
    }

    /// Spaltentitel → erster nicht leerer Wert (als Text, gekürzt) — Beispiele im Schema.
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
        // Titel → Quellspalte (auch ausgeblendete); erster gewinnt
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

    // MARK: Status je Spalte (Balken im Kopf)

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
            ? "Bei mehr als \(Self.inlineRowLimit.formatted()) Zeilen nur per Doppelklick." : nil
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
                var parts = ["\(s.matched.formatted()) bestätigt", "\(s.candidates.formatted()) Kandidaten",
                             "\(s.none.formatted()) ohne Treffer"]
                if s.new > 0 { parts.append("\(s.new.formatted()) neu") }
                if s.pending > 0 { parts.append("\(s.pending.formatted()) nicht abgefragt") }
                return "Wikidata: " + parts.joined(separator: " · ")
            }
        }
        table.headerView?.needsDisplay = true
    }

    /// Tooltip einer Wikidata-Zelle: Werte mit Beschreibung und Qualifikatoren.
    func wikidataTooltip(_ c: WDCell) -> String {
        var lines: [String] = []
        if let q = c.query { lines.append("Anfrage: \(q)") }
        lines.append("Status: \(c.status.title)" + (c.property.map { " · \($0)" } ?? ""))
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
        if c.status == .candidates, !c.candidates.isEmpty {
            lines.append("Kandidaten:")
            for k in c.candidates {
                var l = "  ? \(k.label ?? "") (\(k.id ?? ""))"
                if let s = k.score { l += " · \(Int(s))" }
                if let d = k.desc { l += " – \(d)" }
                lines.append(l)
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Menüvalidierung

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
