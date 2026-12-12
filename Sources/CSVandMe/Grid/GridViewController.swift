import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// The table grid of a document.
final class GridViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSTextFieldDelegate, NSMenuItemValidation {
    unowned let document: CSVDocument
    var model: TableModel { document.model }
    var state: DocumentState { document.state }

    let scrollView = NSScrollView()
    let table = GridTableView()
    private let headerView = GridHeaderView()
    private(set) var ruler: RowRulerView!
    private(set) var selection = GridSelection()

    private var editor: NSTextField?
    private var editing: CellPos?
    /// Column in which an entry started via ⇥ — ↩ jumps back there (like Excel/Numbers when
    /// entering row by row).
    private var entryStartCol: Int?
    /// Source column → view column (for fast mapping in viewFor).
    private var viewColumnOf: [Int: Int] = [:]
    private var rightAligned: Set<Int> = []
    /// Column widths per source column survive a rebuild.
    var widths: [Int: CGFloat] = [:]
    private var suppressColumnMove = false
    private var statsToken: CancelToken?
    private var statsWork: DispatchWorkItem?
    var popover: NSPopover?
    /// File comparison: cells with a different value in the compared file (source coordinates →
    /// value there).
    var diffMarks: [CellKey: String] = [:]
    /// Title of the row subset shown by "Mark Differences" (removed again with the marks).
    var diffSubsetTitle: String?
    #if WIKIDATA
    /// Wikidata: status counts per source column (bar in the header) and cell cache for drawing.
    var wdStats: [Int: WDColumnStats] = [:]
    var wdStatsToken: CancelToken?
    var wdStatsWork: DispatchWorkItem?
    var wdParseCache: [String: WDCell] = [:]
    /// Sidebar “Wikidata” (facets, functions).
    let wikidataPanel = WikidataPanelModel()
    /// Tall rows with candidates below each other: source row → number of candidates.
    var inlineLines: [Int32: Int] = [:]
    #endif

    // Suchen & Ersetzen
    let find = FindModel()
    private var findHost: NSHostingView<FindBarView>!
    private var highlight: TextMatcher?
    /// Selection frozen by “Only Selection” (showing matches moves the cursor).
    private var findScope: GridSelection?
    private var findToken: CancelToken?
    private var searchWork: DispatchWorkItem?
    private var countToken: CancelToken?
    private var countWork: DispatchWorkItem?
    private var fitToken: CancelToken?

    init(document: CSVDocument) {
        self.document = document
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    #if WIKIDATA
    /// Variable row heights only when candidates are shown below each other — otherwise NSTableView
    /// queries `heightOfRow` for every one of the millions of rows.
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(NSTableViewDelegate.tableView(_:heightOfRow:)) { return !inlineLines.isEmpty }
        return super.responds(to: aSelector)
    }
    #endif

    var tableColumnCount: Int { table.tableColumns.count }

    var selectedRowSet: IndexSet { selection.rowSet }

    // MARK: Aufbau

    override func loadView() {
        let container = NSView()

        table.controller = self
        #if WIKIDATA
        wikidataPanel.grid = self
        #endif
        table.dataSource = self
        table.delegate = self
        table.headerView = headerView
        headerView.controller = self
        table.style = .plain
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        table.gridColor = Theme.gridLine
        table.usesAlternatingRowBackgroundColors = true
        table.selectionHighlightStyle = .none
        table.allowsColumnSelection = false
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.allowsEmptySelection = true
        table.allowsTypeSelect = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.focusRingType = .none
        table.rowHeight = Theme.rowHeight

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        // The stack already lies below the toolbar — no extra insets.
        scrollView.automaticallyAdjustsContentInsets = false
        // Don't let the ruler (row numbers) draw over the find bar.
        scrollView.clipsToBounds = true
        ruler = RowRulerView(scrollView: scrollView, table: table)
        ruler.controller = self
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        let status = NSHostingView(rootView: StatusBarView(state: document.state))
        status.heightAnchor.constraint(equalToConstant: 26).isActive = true
        findHost = NSHostingView(rootView: FindBarView(model: find))
        findHost.isHidden = true
        setupFind()
        // The stack collapses the hidden find bar without a gap.
        let stack = NSStackView(views: [findHost, scrollView, status])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.distribution = .fill
        for v in [findHost!, scrollView, status] as [NSView] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container

        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        modelDidChange(resetColumns: true)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(table)
        if selection.isEmpty && model.columnCount > 0 {
            setSelection { $0.select(CellPos(row: 0, col: 0)) }
        }
    }

    @objc private func scrolled() { ruler.needsDisplay = true }

    private var lastFontSize = Theme.gridFontSize

    @objc private func defaultsChanged() {
        guard Theme.gridFontSize != lastFontSize else {
            updateStats()
            return
        }
        lastFontSize = Theme.gridFontSize
        GridCellView.refreshFonts()
        table.rowHeight = Theme.rowHeight
        ruler.updateThickness(rowCount: model.rowCount)
        table.reloadData()
        ruler.needsDisplay = true
    }

    // MARK: Modell → Ansicht

    /// After loading, reinterpretation, sorting/filtering, deleting …
    func modelDidChange(resetColumns: Bool) {
        endEditing(commit: false)
        if resetColumns { rebuildColumns() }
        table.reloadData()
        ruler.updateThickness(rowCount: model.rowCount)
        ruler.needsDisplay = true
        selection.clamp(rowCount: model.rowCount + 1, columnCount: model.columnCount)
        if selection.isEmpty && model.columnCount > 0 {
            selection.select(CellPos(row: 0, col: 0))
        }
        updateHeaderIndicators()
        updateSelectionDisplay()
        updateCounts()
        updateStats()
        scheduleMatchCount()
        #if WIKIDATA
        if resetColumns { applyWikidataHeaderStats() }
        scheduleWikidataStats()
        #endif
    }

    func cellsDidChange(_ cells: [(Int, Int)]) {
        let rows = table.rows(in: table.visibleRect)
        if rows.length > 0 {
            table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                             columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
        updateStats()
        scheduleMatchCount()
        #if WIKIDATA
        scheduleWikidataStats()
        #endif
    }

    func headersDidChange() {
        for (i, col) in table.tableColumns.enumerated() where i < model.columnCount {
            col.headerCell.stringValue = model.header(i)
        }
        headerView.needsDisplay = true
    }

    /// After reinterpretation the old widths no longer fit.
    func forgetColumnWidths() {
        widths = [:]
        while let c = table.tableColumns.last { table.removeTableColumn(c) }
    }

    private func updateCounts() {
        state.visibleRows = model.rowCount
        state.totalRows = model.totalRowCount
        state.columns = model.columnCount
        state.hasActiveFilter = model.isFiltered
        state.hiddenColumns = model.hiddenColumns.count
        state.filterNote = model.rowSubset != nil ? model.rowSubsetTitle : nil
    }

    private func rebuildColumns() {
        for c in table.tableColumns { widths[sourceColumn(of: c)] = c.width }
        suppressColumnMove = true
        while let c = table.tableColumns.last { table.removeTableColumn(c) }
        viewColumnOf = [:]
        rightAligned = []
        let sample = min(model.rowCount, 40)
        let np = NumberParser(dialect: model.dialect)
        for vc in 0..<model.columnCount {
            let sc = model.sourceColumn(vc)
            viewColumnOf[sc] = vc
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(sc)"))
            let cell = GridHeaderCell(textCell: model.header(vc))
            col.headerCell = cell
            col.minWidth = 36
            col.maxWidth = 4000
            col.resizingMask = .userResizingMask
            var values: [String] = []
            for r in 0..<sample { values.append(model.value(r, vc)) }
            let nonEmpty = values.filter { !$0.isEmpty }
            if !nonEmpty.isEmpty && nonEmpty.filter({ np.parse($0) != nil }).count * 5 >= nonEmpty.count * 4 {
                rightAligned.insert(sc)
            }
            col.width = widths[sc] ?? estimateWidth(header: model.header(vc), values: values)
            table.addTableColumn(col)
        }
        suppressColumnMove = false
    }

    private func estimateWidth(header: String, values: [String]) -> CGFloat {
        let font = Theme.gridFont
        let hfont = NSFont.systemFont(ofSize: Theme.gridFontSize, weight: .semibold)
        var w = (header as NSString).size(withAttributes: [.font: hfont]).width + GridHeaderCell.buttonWidth + 28
        for v in values.prefix(40) {
            let line = v.split(whereSeparator: \.isNewline).first.map(String.init) ?? v
            w = max(w, (String(line.prefix(80)) as NSString).size(withAttributes: [.font: font]).width + 14)
        }
        return min(max(w, 56), 380)
    }

    private func sourceColumn(of col: NSTableColumn) -> Int {
        Int(col.identifier.rawValue.dropFirst()) ?? 0
    }

    private func updateHeaderIndicators() {
        let selCols = selection.coversFullColumns(rowCount: model.rowCount) ? selection.columnSet : IndexSet()
        for (vc, col) in table.tableColumns.enumerated() {
            guard let cell = col.headerCell as? GridHeaderCell else { continue }
            let sc = sourceColumn(of: col)
            if let i = model.sortKeys.firstIndex(where: { $0.column == sc }) {
                cell.sortAscending = model.sortKeys[i].ascending
                cell.sortRank = i
            } else {
                cell.sortAscending = nil
            }
            cell.isFiltered = model.filters[sc]?.isActive == true
            #if WIKIDATA
            cell.wdStats = wdStats[sc]
            #endif
            cell.isColumnSelected = selCols.contains(vc)
        }
        headerView.needsDisplay = true
    }

    // MARK: Datenquelle

    /// One empty row more than data: typing there creates a new row.
    func numberOfRows(in tableView: NSTableView) -> Int { model.rowCount + 1 }

    /// The empty “new row” at the end?
    func isNewRow(_ row: Int) -> Bool { row >= model.rowCount }

    /// Cell value in view coordinates; the new row is empty.
    func cellValue(_ r: Int, _ c: Int) -> String {
        r < model.rowCount ? model.value(r, c) : ""
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn else { return nil }
        let sc = sourceColumn(of: tableColumn)
        let v = (tableView.makeView(withIdentifier: GridCellView.identifier, owner: nil) as? GridCellView) ?? {
            let c = GridCellView()
            c.identifier = GridCellView.identifier
            return c
        }()
        if isNewRow(row) {
            let vc = viewColumnOf[sc] ?? -1
            v.text = ""
            #if WIKIDATA
            v.wd = nil
            v.showsInlineCandidates = false
            #endif
            v.isEdited = false
            v.isMatch = false
            v.isDiff = false
            v.toolTip = nil
            v.isSelected = selection.contains(row, vc)
            v.isCursor = selection.cursor == CellPos(row: row, col: vc) && editing == nil
            return v
        }
        let srcRow = model.sourceRow(row)
        #if WIKIDATA
        v.text = model.sourceValue(srcRow, sc)
        v.wd = parsedWikidataCell(v.text)
        v.showsInlineCandidates = (v.wd?.status == .candidates || v.wd?.status == .none) && !inlineLines.isEmpty && inlineLines[Int32(srcRow)] != nil
        let cellTip = v.wd.map(wikidataTooltip)
        #else
        // Without the Wikidata features: show Wikidata cells as labels instead of JSON
        let raw = model.sourceValue(srcRow, sc)
        v.text = WDCell.isCell(raw) ? CellDisplay.text(raw) : raw
        let cellTip: String? = nil
        #endif
        v.isEdited = !model.edits.isEmpty && model.edits[CellKey(srcRow, sc)] != nil
        if diffMarks.isEmpty {
            v.isDiff = false
            v.toolTip = cellTip
        } else {
            let other = diffMarks[CellKey(srcRow, sc)]
            v.isDiff = other != nil
            v.toolTip = other.map { String(localized: "In the compared file: ") + ($0.isEmpty ? String(localized: "(empty)") : CellDisplay.text($0)) } ?? cellTip
        }
        v.alignRight = rightAligned.contains(sc)
        let vc = viewColumnOf[sc] ?? -1
        v.isMatch = highlight.map { m in
            !v.text.isEmpty && m.matches(v.text) && (findScope.map { $0.contains(row, vc) } ?? true)
        } ?? false
        v.isSelected = selection.contains(row, vc)
        v.isCursor = selection.cursor == CellPos(row: row, col: vc) && editing == nil
        return v
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard let vc = table.tableColumns.firstIndex(of: tableColumn) else { return }
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        view.window?.makeFirstResponder(table)
        if flags.contains(.shift), let a = selection.anchor?.col {
            setSelection { $0.selectColumns(min(a, vc)...max(a, vc), rowCount: model.rowCount) }
        } else {
            setSelection { $0.selectColumns(vc...vc, rowCount: model.rowCount, adding: flags.contains(.command)) }
        }
    }

    func tableViewColumnDidMove(_ notification: Notification) {
        guard !suppressColumnMove,
              let from = notification.userInfo?["NSOldColumn"] as? Int,
              let to = notification.userInfo?["NSNewColumn"] as? Int, from != to else { return }
        var cols = model.columns
        let c = cols.remove(at: from)
        cols.insert(c, at: to)
        // The table is already reordered — update model + undo, but only after the drag (rebuilding
        // columns during the notification is risky).
        DispatchQueue.main.async { [weak self] in
            self?.document.setColumns(cols, actionName: String(localized: "Move Column"))
        }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        if let col = notification.userInfo?["NSTableColumn"] as? NSTableColumn {
            widths[sourceColumn(of: col)] = col.width
        }
    }

    // MARK: Auswahl

    func setSelection(_ change: (inout GridSelection) -> Void) {
        let old = selection
        change(&selection)
        guard selection != old else { return }
        if let c = selection.cursor, old.cursor != c { scrollToVisible(c) }
        #if WIKIDATA
        if selection.cursor?.col != old.cursor?.col { updateWikidataCursorColumn() }
        #endif
        updateSelectionDisplay()
        updateHeaderIndicators()
        updateStats()
    }

    func mouseSelect(_ p: CellPos, extend: Bool, add: Bool) {
        entryStartCol = nil
        endEditing(commit: true)
        setSelection { s in
            if extend { s.extend(to: p) } else { s.select(p, adding: add) }
        }
    }

    func dragSelect(to p: CellPos) {
        setSelection { $0.extend(to: p) }
    }

    func selectRows(_ rows: ClosedRange<Int>, adding: Bool, anchorRow: Int) {
        endEditing(commit: true)
        setSelection { $0.selectRows(rows, columnCount: model.columnCount, adding: adding, anchorRow: anchorRow) }
        ruler.needsDisplay = true
    }

    @objc func selectAllCells(_ sender: Any?) {
        setSelection { $0.selectAll(rowCount: model.rowCount, columnCount: model.columnCount) }
    }

    private func scrollToVisible(_ p: CellPos) {
        guard p.row < table.numberOfRows, p.col < table.numberOfColumns else { return }
        table.scrollRowToVisible(p.row)
        table.scrollColumnToVisible(p.col)
    }

    private func updateSelectionDisplay() {
        let rows = table.rows(in: table.visibleRect)
        let cols = table.columnIndexes(in: table.visibleRect)
        guard rows.length > 0 else { ruler.needsDisplay = true; return }
        for r in rows.location..<(rows.location + rows.length) {
            for c in cols {
                guard let v = table.view(atColumn: c, row: r, makeIfNecessary: false) as? GridCellView else { continue }
                v.isSelected = selection.contains(r, c)
                v.isCursor = selection.cursor == CellPos(row: r, col: c) && editing == nil
            }
        }
        ruler.needsDisplay = true
    }

    // MARK: Tastatur

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let shift = flags.contains(.shift)
        let cmd = flags.contains(.command)
        let opt = flags.contains(.option)
        guard let cur = selection.cursor ?? (model.columnCount > 0 ? CellPos(row: 0, col: 0) : nil) else { return false }
        // last row = the empty new row
        let maxRow = model.rowCount, maxCol = model.columnCount - 1
        let page = max(1, Int(table.visibleRect.height / table.rowHeight) - 1)

        func move(_ dr: Int, _ dc: Int, jump: Bool = false) {
            var p = cur
            if jump {
                if dr < 0 { p.row = 0 } else if dr > 0 { p.row = maxRow }
                if dc < 0 { p.col = 0 } else if dc > 0 { p.col = maxCol }
            } else {
                p.row = min(max(0, p.row + dr), maxRow)
                p.col = min(max(0, p.col + dc), maxCol)
            }
            setSelection { s in if shift { s.extend(to: p) } else { s.select(p) } }
        }

        // ⇥ (and typing/↩) keep the start column, everything else forgets it.
        switch event.specialKey {
        case .tab?, .backTab?:
            if entryStartCol == nil { entryStartCol = cur.col }
        case .carriageReturn?, .enter?, nil:
            break
        default:
            entryStartCol = nil
        }

        switch event.specialKey {
        case .upArrow?: move(-1, 0, jump: cmd); return true
        case .downArrow?: move(1, 0, jump: cmd); return true
        case .leftArrow?: move(0, -1, jump: cmd); return true
        case .rightArrow?: move(0, 1, jump: cmd); return true
        case .pageUp?: move(-page, 0); return true
        case .pageDown?: move(page, 0); return true
        case .home?: move(-1, 0, jump: true); return true
        case .end?: move(1, 0, jump: true); return true
        case .tab?: move(0, 1); return true
        case .backTab?: move(0, -1); return true
        case .carriageReturn?, .enter?:
            if shift { move(-1, 0) } else { beginEditing(at: cur) }
            return true
        case .delete?, .deleteForward?:
            if cmd || opt { return false } // ⌘⌫/⌥⌘⌫ → menu
            clearSelectedCells()
            return true
        default: break
        }
        if event.keyCode == 53 { // Esc
            if !findHost.isHidden { hideFindBar() }
            return true
        }
        // typing starts editing
        if !cmd && !flags.contains(.control), let chars = event.characters, !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
            beginEditing(at: cur, initial: chars)
            return true
        }
        return false
    }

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
        let frame = table.frameOfCell(atColumn: p.col, row: p.row)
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
        table.addSubview(f)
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

    private func clearSelectedCells() {
        let changes = selectedCells().compactMap { (r, c) -> (row: Int, col: Int, value: String?)? in
            model.value(r, c).isEmpty ? nil : (model.sourceRow(r), model.sourceColumn(c), "")
        }
        document.setCells(changes, actionName: String(localized: "Clear Contents"))
    }

    @objc func delete(_ sender: Any?) { clearSelectedCells() }

    // MARK: Zwischenablage

    /// Selected block as rows (several ranges: enclosing rectangle).
    private func selectedBlock() -> [[String]] {
        guard !selection.ranges.isEmpty else { return [] }
        let rows = selection.ranges.map(\.rows)
        let cols = selection.ranges.map(\.cols)
        let r0 = rows.map(\.lowerBound).min()!, r1 = rows.map(\.upperBound).max()!
        let c0 = cols.map(\.lowerBound).min()!, c1 = cols.map(\.upperBound).max()!
        return (r0...r1).map { r in
            (c0...c1).map { c in selection.contains(r, c) ? cellValue(r, c) : "" }
        }
    }

    @objc func copy(_ sender: Any?) {
        let block = selectedBlock()
        guard !block.isEmpty else { return }
        let text = block.count == 1 && block[0].count == 1 ? block[0][0] : CSVWriter.string(block, separator: "\t")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        copy(sender)
        clearSelectedCells()
    }

    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), let cur = selection.cursor else { return }
        var clip: [[String]]
        if text.contains("\t") || text.contains("\n") {
            var d = Dialect()
            d.comma = false
            d.tab = true
            let buf = TextBuffer.make(raw: NSData(data: Data(text.utf8)), encoding: .utf8)
            let idx = RecordIndexer.index(buf, dialect: d)
            let p = CSVRowProvider(buffer: buf, dialect: d, index: idx)
            clip = (0..<p.recordCount).map { p.fields($0) }
        } else {
            clip = [[text]]
        }
        guard !clip.isEmpty else { return }
        var changes: [(row: Int, col: Int, value: String?)] = []
        if clip.count == 1 && clip[0].count == 1 && selection.cellCount > 1 {
            // A single value into a selection: insert everywhere
            for (r, c) in selectedCells() { changes.append((model.sourceRow(r), model.sourceColumn(c), clip[0][0])) }
        } else {
            // Beyond the end of the table: create missing rows
            let missing = cur.row + clip.count - model.rowCount
            if missing > 0 {
                if document.isIndexing { NSSound.beep(); return }
                document.undoGroup(String(localized: "Paste")) {
                    document.appendRows(missing)
                    pasteChanges(clip, at: cur)
                }
                return
            }
            for (i, row) in clip.enumerated() where cur.row + i < model.rowCount {
                for (j, v) in row.enumerated() where cur.col + j < model.columnCount {
                    changes.append((model.sourceRow(cur.row + i), model.sourceColumn(cur.col + j), v))
                }
            }
            if let lastRow = clip.indices.last, let maxCols = clip.map(\.count).max() {
                let end = CellPos(row: min(cur.row + lastRow, model.rowCount - 1),
                                  col: min(cur.col + maxCols - 1, model.columnCount - 1))
                setSelection { $0.select(cur); $0.extend(to: end) }
            }
        }
        document.setCells(changes, actionName: String(localized: "Paste"))
    }

    private func pasteChanges(_ clip: [[String]], at cur: CellPos) {
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, row) in clip.enumerated() where cur.row + i < model.rowCount {
            for (j, v) in row.enumerated() where cur.col + j < model.columnCount {
                changes.append((model.sourceRow(cur.row + i), model.sourceColumn(cur.col + j), v))
            }
        }
        document.setCells(changes, actionName: String(localized: "Paste"))
        if let maxCols = clip.map(\.count).max() {
            let end = CellPos(row: min(cur.row + clip.count - 1, model.rowCount - 1),
                              col: min(cur.col + maxCols - 1, model.columnCount - 1))
            setSelection { $0.select(cur); $0.extend(to: end) }
        }
    }

    // MARK: Rows/columns

    @objc func deleteSelectedRows(_ sender: Any?) {
        let rows = selection.rowSet.filteredIndexSet { $0 < model.rowCount }
        guard !rows.isEmpty else { return }
        let first = rows.first!
        document.deleteRows(rows)
        setSelection { $0.select(CellPos(row: min(first, max(0, model.rowCount - 1)), col: $0.cursor?.col ?? 0)) }
    }

    @objc func deleteSelectedColumns(_ sender: Any?) {
        let cols = selection.columnSet
        guard !cols.isEmpty else { return }
        let first = cols.first!
        document.deleteColumns(cols)
        setSelection { $0.select(CellPos(row: $0.cursor?.row ?? 0, col: min(first, max(0, model.columnCount - 1)))) }
    }

    @objc func renameColumn(_ sender: Any?) {
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col
        if let vc { renameColumn(viewColumn: vc) }
    }

    func renameColumn(viewColumn vc: Int) {
        guard vc < model.columnCount, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Edit Column Title")
        let field = NSTextField(string: model.header(vc))
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Apply"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            self.document.setHeader(sourceColumn: self.model.sourceColumn(vc), to: field.stringValue)
        }
    }

    @objc func autosizeColumns(_ sender: Any?) {
        let rows = table.rows(in: table.visibleRect)
        for (vc, col) in table.tableColumns.enumerated() {
            let values = (rows.location..<(rows.location + rows.length)).map { cellValue($0, vc) }
            col.width = estimateWidth(header: model.header(vc), values: values)
            widths[sourceColumn(of: col)] = col.width
        }
    }

    // MARK: Insert, hide, show columns

    @objc func csvInsertColumnLeft(_ sender: Any?) { insertEmptyColumn(left: true, sender) }
    @objc func csvInsertColumnRight(_ sender: Any?) { insertEmptyColumn(left: false, sender) }

    private func insertEmptyColumn(left: Bool, _ sender: Any?) {
        endEditing(commit: true)
        let vc = (sender as? NSMenuItem)?.representedObject as? Int ?? selection.cursor?.col ?? (model.columnCount - 1)
        let c = document.insertColumns(at: left ? vc : vc + 1, titles: [uniqueColumnTitle(String(localized: "New Column"))])[0]
        guard let nv = model.viewColumn(forSource: c) else { return }
        setSelection { $0.selectColumns(nv...nv, rowCount: model.rowCount) }
        table.scrollColumnToVisible(nv)
        // Titel gleich vergeben lassen
        if model.source.hasHeader { renameColumn(viewColumn: nv) }
    }

    /// “Title”, “Title 2”, … — not yet taken (also not by hidden ones).
    func uniqueColumnTitle(_ base: String) -> String {
        let used = Set(model.columnOrder.map(model.title(forSource:)))
        if !used.contains(base) { return base }
        var i = 2
        while used.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }

    /// Hide the selected columns (or the one from the context menu) — view only, they are kept when
    /// saving.
    @objc func csvHideColumns(_ sender: Any?) {
        endEditing(commit: true)
        var cols = selection.columnSet
        if let vc = (sender as? NSMenuItem)?.representedObject as? Int, !cols.contains(vc) { cols = IndexSet(integer: vc) }
        let src = Set(cols.compactMap { $0 < model.columnCount ? model.sourceColumn($0) : nil })
        guard !src.isEmpty, src.count < model.columnCount else { NSSound.beep(); return }
        model.hideColumns(src)
        columnsVisibilityChanged()
    }

    @objc func csvShowColumn(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? Int else { return }
        model.showColumns([c])
        columnsVisibilityChanged()
    }

    @objc func csvShowAllColumns(_ sender: Any?) {
        model.showColumns(model.hiddenColumns)
        columnsVisibilityChanged()
    }

    private func columnsVisibilityChanged() {
        setSelection { $0.clear() }
        modelDidChange(resetColumns: true)
        // filters on hidden columns don't apply → filter again
        if !model.filters.isEmpty { document.runPipeline() }
    }

    /// Submenu “Hidden Columns” (nil if there are none).
    func hiddenColumnsMenuItem() -> NSMenuItem? {
        guard !model.hiddenColumns.isEmpty else { return nil }
        let sub = NSMenu()
        for c in model.columnOrder where model.hiddenColumns.contains(c) {
            sub.addItem(menuItem(model.title(forSource: c), #selector(csvShowColumn(_:)), c))
        }
        sub.addItem(.separator())
        sub.addItem(menuItem(String(localized: "Show All"), #selector(csvShowAllColumns(_:)), nil))
        let item = NSMenuItem(title: String(localized: "Hidden Columns (\(model.hiddenColumns.count))"), action: nil, keyEquivalent: "")
        item.submenu = sub
        return item
    }

    // MARK: Sortieren / Filtern / Suche

    private var cursorSourceColumn: Int? {
        selection.cursor.map { model.sourceColumn($0.col) }
    }

    func sort(sourceColumn sc: Int, ascending: Bool, secondary: Bool = false) {
        endEditing(commit: true)
        var keys = secondary ? model.sortKeys.filter { $0.column != sc } : []
        keys.append(SortKey(column: sc, ascending: ascending))
        document.applySort(keys)
    }

    @objc func sortAscending(_ sender: Any?) {
        let sc = (sender as? NSMenuItem)?.representedObject as? Int ?? cursorSourceColumn
        if let sc { sort(sourceColumn: sc, ascending: true) }
    }

    @objc func sortDescending(_ sender: Any?) {
        let sc = (sender as? NSMenuItem)?.representedObject as? Int ?? cursorSourceColumn
        if let sc { sort(sourceColumn: sc, ascending: false) }
    }

    @objc func clearSort(_ sender: Any?) {
        document.applySort([])
    }

    @objc func clearFilters(_ sender: Any?) {
        if find.filterRows { find.filterRows = false }
        guard !model.filters.isEmpty || model.search != nil || model.rowSubset != nil || !model.wdFacets.isEmpty else { return }
        model.wdFacets = [:]
        #if WIKIDATA
        wikidataPanel.clearWithoutApplying()
        #endif
        model.filters = [:]
        model.search = nil
        model.rowSubset = nil
        model.rowSubsetTitle = nil
        document.runPipeline()
    }

    /// Show only certain source rows (profile issues, file comparison).
    func showOnlyRows(_ rows: Set<Int32>, title: String) {
        model.rowSubset = rows
        model.rowSubsetTitle = title
        document.runPipeline()
    }

    func setFilter(_ f: ColumnFilter?, sourceColumn sc: Int) {
        model.filters[sc] = (f?.isActive == true) ? f : nil
        document.runPipeline()
    }

    @objc func showFilter(_ sender: Any?) {
        guard let vc = selection.cursor?.col, vc < table.numberOfColumns else { return }
        showColumnMenu(viewColumn: vc)
    }

    /// AutoFilter-Popover: Sortieren, Bedingung, Werteliste.
    func showColumnMenu(viewColumn vc: Int) {
        endEditing(commit: true)
        guard vc < table.numberOfColumns else { return }
        table.scrollColumnToVisible(vc)
        let sc = model.sourceColumn(vc)
        let vm = ColumnFilterModel(title: model.header(vc), filter: model.filters[sc] ?? ColumnFilter(),
                                   sortAscending: model.sortKeys.first { $0.column == sc }?.ascending)
        let pop = NSPopover()
        pop.behavior = .transient
        vm.onSort = { [weak self, weak pop] asc in
            pop?.close()
            let secondary = NSEvent.modifierFlags.contains(.shift)
            if let asc { self?.sort(sourceColumn: sc, ascending: asc, secondary: secondary) } else { self?.clearSort(nil) }
        }
        vm.onApply = { [weak self, weak pop] f in
            pop?.close()
            self?.setFilter(f, sourceColumn: sc)
        }
        // Fixed size before showing: if the SwiftUI content grows afterwards (value list loads),
        // NSPopover otherwise jumps to the top edge of the window.
        let host = NSHostingController(rootView: ColumnFilterView(model: vm))
        host.sizingOptions = []
        pop.contentViewController = host
        pop.contentSize = host.sizeThatFits(in: NSSize(width: 340, height: 10_000))
        popover = pop
        // Anchor to the table directly below the column header, not to the header: with the tab bar
        // (macOS 26) NSPopover otherwise attached itself to the top edge of the window.
        // visibleRect.minY is negative (the clip view extends under the header).
        let col = table.rect(ofColumn: vc)
        let anchor = NSRect(x: col.minX, y: max(0, table.visibleRect.minY), width: col.width, height: 1)
        pop.show(relativeTo: anchor, of: table, preferredEdge: .maxY)

        // Werteliste im Hintergrund
        let input = model.pipelineInput()
        DispatchQueue.global(qos: .userInitiated).async {
            let d = Pipeline.distinctValues(input, column: sc)
            DispatchQueue.main.async { vm.setValues(d) }
        }
    }

    func headerContextMenu(viewColumn vc: Int) -> NSMenu {
        let sc = model.sourceColumn(vc)
        if !selection.columnSet.contains(vc) || !selection.coversFullColumns(rowCount: model.rowCount) {
            setSelection { $0.selectColumns(vc...vc, rowCount: model.rowCount) }
        }
        let m = NSMenu()
        m.addItem(menuItem(String(localized: "Sort Ascending"), #selector(sortAscending(_:)), sc))
        m.addItem(menuItem(String(localized: "Sort Descending"), #selector(sortDescending(_:)), sc))
        m.addItem(.separator())
        let f = menuItem(String(localized: "Filter…"), #selector(showFilterFromMenu(_:)), vc)
        m.addItem(f)
        m.addItem(menuItem(String(localized: "Remove Filter"), #selector(clearColumnFilter(_:)), sc))
        m.addItem(menuItem(String(localized: "Remove All Filters"), #selector(clearFilters(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Column Profile…"), #selector(csvShowProfile(_:)), vc))
        m.addItem(menuItem(String(localized: "Transform (GREL)…"), #selector(csvGRELTransform(_:)), nil))
        m.addItem(menuItem(String(localized: "AI Instruction…"), #selector(csvAITransform(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Split Column…"), #selector(csvSplitColumn(_:)), vc))
        m.addItem(menuItem(String(localized: "Merge Columns…"), #selector(csvMergeColumns(_:)), nil))
        m.addItem(menuItem(String(localized: "Replace with IDs…"), #selector(csvPseudonymize(_:)), nil))
        #if WIKIDATA
        m.addItem(wikidataSubmenu(viewColumn: vc))
        #endif
        m.addItem(menuItem(String(localized: "Insert Column Left"), #selector(csvInsertColumnLeft(_:)), vc))
        m.addItem(menuItem(String(localized: "Insert Column Right"), #selector(csvInsertColumnRight(_:)), vc))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Edit Column Title…"), #selector(renameColumn(_:)), vc))
        m.addItem(menuItem(selection.columnSet.count > 1 ? String(localized: "Hide Columns") : String(localized: "Hide Column"),
                           #selector(csvHideColumns(_:)), vc))
        if let hidden = hiddenColumnsMenuItem() { m.addItem(hidden) }
        m.addItem(menuItem(selection.columnSet.count > 1 ? String(localized: "Delete Columns") : String(localized: "Delete Column"),
                           #selector(deleteSelectedColumns(_:)), nil))
        return m
    }

    /// Remove the filter of a column (source column in the menu item, otherwise the cursor column).
    @objc func clearColumnFilter(_ sender: Any?) {
        guard let sc = (sender as? NSMenuItem)?.representedObject as? Int ?? cursorSourceColumn else { return }
        setFilter(nil, sourceColumn: sc)
    }

    @objc private func showFilterFromMenu(_ sender: NSMenuItem) {
        guard let vc = sender.representedObject as? Int else { return }
        showColumnMenu(viewColumn: vc)
    }

    func cellContextMenu(at p: CellPos) -> NSMenu {
        if !selection.contains(p.row, p.col) { mouseSelect(p, extend: false, add: false) }
        let value = cellValue(p.row, p.col)
        let sc = model.sourceColumn(p.col)
        let m = NSMenu()
        m.addItem(menuItem(String(localized: "Cut"), #selector(cut(_:)), nil))
        m.addItem(menuItem(String(localized: "Copy"), #selector(copy(_:)), nil))
        m.addItem(menuItem(String(localized: "Paste"), #selector(paste(_:)), nil))
        m.addItem(menuItem(String(localized: "Clear Contents"), #selector(delete(_:)), nil))
        #if WIKIDATA
        let wdItems = wikidataCellMenuItems(value, at: p)
        if !wdItems.isEmpty {
            m.addItem(.separator())
            wdItems.forEach(m.addItem)
        }
        #endif
        m.addItem(.separator())
        m.addItem(menuItem(selection.rowSet.count > 1 ? String(localized: "Delete Rows") : String(localized: "Delete Row"), #selector(deleteSelectedRows(_:)), nil))
        m.addItem(menuItem(selection.columnSet.count > 1 ? String(localized: "Delete Columns") : String(localized: "Delete Column"), #selector(deleteSelectedColumns(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Sort Ascending"), #selector(sortAscending(_:)), sc))
        m.addItem(menuItem(String(localized: "Sort Descending"), #selector(sortDescending(_:)), sc))
        m.addItem(.separator())
        // filters compare the displayed text (Wikidata cells: labels)
        let shown = CellDisplay.text(value)
        let short = shown.count > 30 ? String(shown.prefix(30)) + "…" : shown
        m.addItem(menuItem(String(localized: "Show Only “\(short)”"), #selector(filterEqualsValue(_:)), [sc: shown] as [Int: String]))
        m.addItem(menuItem(String(localized: "Hide “\(short)”"), #selector(filterExcludeValue(_:)), [sc: shown] as [Int: String]))
        m.addItem(menuItem(String(localized: "Remove Filter"), #selector(clearColumnFilter(_:)), sc))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Transform (GREL)…"), #selector(csvGRELTransform(_:)), nil))
        m.addItem(menuItem(String(localized: "AI Instruction…"), #selector(csvAITransform(_:)), nil))
        #if WIKIDATA
        m.addItem(wikidataSubmenu(viewColumn: p.col))
        #endif
        return m
    }

    // MARK: Row context menu (row numbers)

    func rowContextMenu(at row: Int) -> NSMenu {
        let m = NSMenu()
        if isNewRow(row) {
            selectRows(row...row, adding: false, anchorRow: row)
            m.addItem(menuItem(String(localized: "Paste"), #selector(paste(_:)), nil))
            return m
        }
        if !selection.rowSet.contains(row) { selectRows(row...row, adding: false, anchorRow: row) }
        let n = selectedDataRows.count
        let rows = n == 1 ? String(localized: "Row") : String(localized: "\(n) Rows")
        m.addItem(menuItem(String(localized: "Cut"), #selector(cut(_:)), nil))
        m.addItem(menuItem(String(localized: "Copy"), #selector(copy(_:)), nil))
        m.addItem(menuItem(String(localized: "Copy with Column Titles"), #selector(csvCopyWithHeaders(_:)), nil))
        m.addItem(menuItem(String(localized: "Paste"), #selector(paste(_:)), nil))
        m.addItem(menuItem(String(localized: "Clear Contents"), #selector(delete(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Insert \(rows) Above"), #selector(csvInsertRowsAbove(_:)), nil))
        m.addItem(menuItem(String(localized: "Insert \(rows) Below"), #selector(csvInsertRowsBelow(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Duplicate Row") : String(localized: "Duplicate \(n) Rows"), #selector(csvDuplicateRows(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Delete Row") : String(localized: "Delete \(n) Rows"), #selector(deleteSelectedRows(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(n == 1 ? String(localized: "Show Only This Row") : String(localized: "Show Only These Rows"), #selector(csvShowSelectedRows(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Export Row…") : String(localized: "Export Rows…"), #selector(csvExportSelectedRows(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Transform (GREL)…"), #selector(csvGRELTransform(_:)), nil))
        return m
    }

    /// Selected view rows without the empty new row.
    private var selectedDataRows: IndexSet { selection.rowSet.filteredIndexSet { $0 < model.rowCount } }

    @objc func csvCopyWithHeaders(_ sender: Any?) {
        let block = selectedBlock()
        guard !block.isEmpty else { return }
        let cols = selection.ranges.map(\.cols)
        let c0 = cols.map(\.lowerBound).min()!, c1 = cols.map(\.upperBound).max()!
        let text = CSVWriter.string([(c0...c1).map(model.header)] + block, separator: "\t")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func csvInsertRowsAbove(_ sender: Any?) { insertRows(below: false) }
    @objc func csvInsertRowsBelow(_ sender: Any?) { insertRows(below: true) }

    /// As many empty rows as are selected (like in Excel).
    private func insertRows(below: Bool) {
        let rows = selectedDataRows
        guard let first = rows.first, let last = rows.last, !document.isIndexing else { NSSound.beep(); return }
        let at = below ? last : first
        let added = document.insertRows(rows.count, at: at, below: below)
        guard !added.isEmpty else { return }
        let start = below ? last + 1 : first
        selectRows(start...(start + added.count - 1), adding: false, anchorRow: start)
    }

    /// Copies of the selected rows directly below the last selected one.
    @objc func csvDuplicateRows(_ sender: Any?) {
        let rows = selectedDataRows
        guard let last = rows.last, !document.isIndexing else { NSSound.beep(); return }
        let sources = rows.map(model.sourceRow)
        let name = rows.count == 1 ? String(localized: "Duplicate Row") : String(localized: "Duplicate Rows")
        var added: [Int] = []
        document.undoGroup(name) {
            added = document.insertRows(sources.count, at: last, below: true, actionName: name)
            var changes: [(row: Int, col: Int, value: String?)] = []
            for (src, dst) in zip(sources, added) {
                for c in model.columnOrder {
                    let v = model.sourceValue(src, c)
                    if !v.isEmpty { changes.append((dst, c, v)) }
                }
            }
            document.setCells(changes, actionName: name)
        }
        guard !added.isEmpty else { return }
        selectRows((last + 1)...(last + added.count), adding: false, anchorRow: last + 1)
    }

    @objc func csvShowSelectedRows(_ sender: Any?) {
        let rows = selectedDataRows
        guard !rows.isEmpty else { return }
        showOnlyRows(Set(rows.map { Int32(model.sourceRow($0)) }),
                     title: rows.count == 1 ? String(localized: "Selected row") : String(localized: "\(rows.count.formatted()) selected rows"))
    }

    @objc func csvExportSelectedRows(_ sender: Any?) {
        let rows = selectedDataRows
        guard !rows.isEmpty, let window = view.window else { return }
        exportRows(rows.map { Int32(model.sourceRow($0)) }, suffix: String(localized: "Selection"), window: window) { [weak self] msg in
            guard let window = self?.view.window else { return }
            let alert = NSAlert()
            alert.messageText = msg
            alert.beginSheetModal(for: window)
        }
    }

    @objc private func filterEqualsValue(_ sender: NSMenuItem) {
        guard let (sc, v) = (sender.representedObject as? [Int: String])?.first else { return }
        setFilter(ColumnFilter(condition: v.isEmpty ? .empty : .equals(v)), sourceColumn: sc)
    }

    @objc private func filterExcludeValue(_ sender: NSMenuItem) {
        guard let (sc, v) = (sender.representedObject as? [Int: String])?.first else { return }
        var f = model.filters[sc] ?? ColumnFilter()
        f.hide(v)
        setFilter(f, sourceColumn: sc)
    }

    func menuItem(_ title: String, _ action: Selector, _ represented: Any?) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.representedObject = represented
        return i
    }

    // MARK: Font size

    @objc func increaseFontSize(_ sender: Any?) { setFontSize(Theme.gridFontSize + 1) }
    @objc func decreaseFontSize(_ sender: Any?) { setFontSize(Theme.gridFontSize - 1) }
    @objc func resetFontSize(_ sender: Any?) { setFontSize(12) }

    private func setFontSize(_ s: CGFloat) {
        UserDefaults.standard.set(Double(min(max(s, 9), 24)), forKey: "gridFontSize")
    }

    // MARK: Statistik

    /// Debounced; large selections in the background, cancellable.
    private func updateStats() {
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
        vm.onApply = columnApplier(targetCol: targets[0].viewCol)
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

    private func presentGREL(targets: [AITarget], expression: String) {
        let vm = GRELTransformModel(targets: targets, columns: allAIColumns(), reader: model.reader(), expression: expression)
        let host = NSHostingController(rootView: GRELTransformView(model: vm))
        host.sizingOptions = [.preferredContentSize]
        vm.onApply = columnApplier(targetCol: targets[0].viewCol)
        vm.onHelp = { AppHelpWindow.show(.grelBasics) }
        vm.onClose = { [weak self, weak host] in
            guard let host else { return }
            self?.dismiss(host)
        }
        presentAsSheet(host)
    }

    /// Exactly the selected cells, one target per column (without the “＋” row).
    private func selectionTargets() -> [AITarget]? {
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

    private func allAIColumns() -> [AIColumn] {
        (0..<model.columnCount).map { AIColumn(title: model.header($0), viewCol: $0) }
    }

    /// Applies the results of a column dialog: into the target cells or — with a title — into a new
    /// column right of `targetCol` (one undo step).
    private func columnApplier(targetCol: Int) -> ([(row: Int, col: Int, value: String?)], String, String?) -> Void {
        let model = self.model
        return { [weak self] changes, name, newTitle in
            guard let self, self.model === model else { return }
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

    private func aiTarget(viewCol c: Int, rows: [Int]) -> AITarget {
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
        vm.onDelete = { [weak self] rows in
            guard let self, self.model === model else { return }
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
    private func exportRows(_ rows: [Int32], suffix: String, window: NSWindow, done: @escaping (String) -> Void) {
        // only visible columns, titles to match (headerTitles includes hidden ones too)
        let snap = TableSnapshot(source: model.source, dialect: model.dialect, columns: model.columns,
                                 headers: model.source.hasHeader ? (0..<model.columnCount).map(model.header) : nil,
                                 edits: model.edits, rows: rows)
        exportSnapshot(snap, suffix: suffix, window: window, done: done)
    }

    /// Write any table into a new file; format by file extension.
    private func exportSnapshot(_ snap: TableSnapshot, suffix: String, window: NSWindow, done: @escaping (String) -> Void) {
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

    private func pseudonymize(_ req: PseudonymModel.Request) {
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

    private func saveKey(_ key: PseudonymKey, suggested: URL?, window: NSWindow, then apply: @escaping () -> Void) {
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

    private func resolve(_ key: PseudonymKey, window: NSWindow) {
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
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["public.comma-separated-values-text", "public.tab-separated-values-text", "public.plain-text",
                                     "org.openxmlformats.spreadsheetml.sheet", "org.oasis-open.opendocument.spreadsheet", "public.xml", "public.json"]
            .compactMap { UTType($0) }
        panel.message = String(localized: "Choose the file to compare this table with")
        panel.prompt = String(localized: "Compare")
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            self.state.busy = String(localized: "Loading “\(url.lastPathComponent)”…")
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = Result { try Converter.load(url) }
                DispatchQueue.main.async {
                    self.state.busy = nil
                    switch loaded {
                    case .success(let (src, d)): self.presentCompare(other: src, dialect: d, name: url.lastPathComponent)
                    case .failure(let e):
                        let a = NSAlert(error: e)
                        a.beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    private func presentCompare(other src: SourceTable, dialect d: Dialect, name: String) {
        let aSnap = model.snapshot()
        let aTitles = model.columnOrder.map(model.title(forSource:))
        let bCols = Array(0..<src.columnCount)
        let bTitles = bCols.map { c in
            if let h = src.headers, c < h.count, !h[c].isEmpty { return h[c] }
            return SourceTable.columnLetter(c)
        }
        let bSnap = TableSnapshot(source: src, dialect: d, columns: bCols, headers: src.hasHeader ? bTitles : nil,
                                  edits: [:], rows: nil)
        let vm = CompareModel(otherName: name, a: aSnap, aTitles: aTitles, aRows: model.allRowsInOrder, b: bSnap, bTitles: bTitles)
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
            let snap = TableSnapshot(source: src, dialect: d, columns: bCols, headers: src.hasHeader ? bTitles : nil,
                                     edits: [:], rows: rows)
            self.exportSnapshot(snap, suffix: String(localized: "new in \((name as NSString).deletingPathExtension)"), window: window) { vm?.note = $0 }
        }
        presentSheet(host)
    }

    @objc func csvClearDiffMarks(_ sender: Any?) {
        diffMarks = [:]
        if let t = diffSubsetTitle, model.rowSubsetTitle == t {
            diffSubsetTitle = nil
            model.rowSubset = nil
            model.rowSubsetTitle = nil
            document.runPipeline()
        }
        table.reloadData()
    }

    // MARK: Menu validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        #if WIKIDATA
        if let r = validateWikidataItem(item) { return r }
        #endif
        let busy = document.isIndexing
        switch item.action {
        case #selector(copy(_:)): return !selection.isEmpty
        case #selector(cut(_:)), #selector(delete(_:)): return !selection.isEmpty
        case #selector(paste(_:)): return selection.cursor != nil && NSPasteboard.general.string(forType: .string) != nil
        case #selector(deleteSelectedRows(_:)): return !selection.isEmpty && !busy
        case #selector(csvInsertRowsAbove(_:)), #selector(csvInsertRowsBelow(_:)), #selector(csvDuplicateRows(_:)):
            return !selectedDataRows.isEmpty && !busy
        case #selector(csvCopyWithHeaders(_:)): return !selection.isEmpty
        case #selector(csvShowSelectedRows(_:)): return !selectedDataRows.isEmpty && !busy
        case #selector(csvExportSelectedRows(_:)): return !selectedDataRows.isEmpty
        case #selector(deleteSelectedColumns(_:)): return !selection.isEmpty && selection.columnSet.count < model.columnCount
        case #selector(sortAscending(_:)), #selector(sortDescending(_:)):
            return (item.representedObject != nil || selection.cursor != nil) && !busy
        case #selector(clearSort(_:)): return !model.sortKeys.isEmpty && !busy
        case #selector(showFilter(_:)): return selection.cursor != nil && !busy
        case #selector(clearFilters(_:)): return model.isFiltered || model.search != nil || !model.filters.isEmpty || model.rowSubset != nil || !model.wdFacets.isEmpty
        case #selector(clearColumnFilter(_:)):
            let sc = item.representedObject as? Int ?? cursorSourceColumn
            return sc.map { model.filters[$0] != nil } ?? false
        case #selector(csvFindNext(_:)), #selector(csvFindPrevious(_:)): return !find.query.isEmpty
        case #selector(renameColumn(_:)): return model.source.hasHeader && (item.representedObject != nil || selection.cursor != nil)
        case #selector(csvFindDuplicates(_:)): return model.rowCount > 1 && !busy
        case #selector(csvGRELTransform(_:)): return !selection.isEmpty && model.rowCount > 0 && !busy
        case #selector(csvHideColumns(_:)): return (item.representedObject != nil || !selection.isEmpty) && model.columnCount > 1
        case #selector(csvShowAllColumns(_:)): return !model.hiddenColumns.isEmpty
        case #selector(csvInsertColumnLeft(_:)), #selector(csvInsertColumnRight(_:)): return !busy
        case #selector(csvSplitColumn(_:)), #selector(csvShowProfile(_:)):
            return (item.representedObject != nil || selection.cursor != nil) && model.rowCount > 0 && !busy
        case #selector(csvMergeColumns(_:)): return model.columnCount > 1 && !busy
        case #selector(csvPseudonymize(_:)): return model.columnCount > 1 && model.rowCount > 0 && !busy
        case #selector(csvResolveIDs(_:)): return model.rowCount > 0 && !busy
        case #selector(csvCompareWithFile(_:)): return !busy
        case #selector(csvClearDiffMarks(_:)): return !diffMarks.isEmpty
        case #selector(csvAITransform(_:)): return !selection.isEmpty && model.rowCount > 0 && !busy
        default: return true
        }
    }

    // MARK: Suchen & Ersetzen

    private func setupFind() {
        find.onSearchChanged = { [weak self] in self?.searchChanged() }
        find.onFind = { [weak self] back in self?.findMatch(backwards: back) }
        find.onReplace = { [weak self] in self?.replaceCurrent() }
        find.onReplaceAll = { [weak self] in self?.replaceAll() }
        find.onClose = { [weak self] in self?.hideFindBar() }
    }

    @objc func csvShowFind(_ sender: Any?) { showFindBar(replace: false) }
    @objc func csvShowFindAndReplace(_ sender: Any?) { showFindBar(replace: true) }
    @objc func csvFindNext(_ sender: Any?) { findMatch(backwards: false) }
    @objc func csvFindPrevious(_ sender: Any?) { findMatch(backwards: true) }

    func showFindBar(replace: Bool) {
        endEditing(commit: true)
        if replace { find.showReplace = true }
        findHost.isHidden = false
        view.window?.makeFirstResponder(findHost)
        find.focusToken += 1
        searchChanged()
    }

    func hideFindBar() {
        findHost.isHidden = true
        findToken?.cancel()
        countWork?.cancel()
        countToken?.cancel()
        highlight = nil
        if find.filterRows { find.filterRows = false } else { refreshVisibleCells() }
        view.window?.makeFirstResponder(table)
    }

    /// Current search request; errors (invalid regex) go into the bar.
    private func currentMatcher(reportErrors: Bool = true) -> TextMatcher? {
        guard !find.query.isEmpty else { return nil }
        do {
            return try TextMatcher(SearchSpec(text: find.query, regex: find.regex, caseSensitive: find.caseSensitive))
        } catch {
            if reportErrors { find.error(error.localizedDescription) }
            return nil
        }
    }

    private func searchChanged() {
        if find.onlySelection {
            if findScope == nil {
                if selection.cellCount > 1 { findScope = selection } else {
                    find.info(String(localized: "Select several cells first"))
                }
            }
        } else {
            findScope = nil
        }
        find.info(nil)
        highlight = findHost.isHidden ? nil : currentMatcher()
        refreshVisibleCells()
        scheduleMatchCount()

        // Filter rows with matches (debounced, runs through the pipeline)
        searchWork?.cancel()
        var spec: SearchSpec?
        if find.filterRows, highlight != nil {
            spec = SearchSpec(text: find.query, regex: find.regex, caseSensitive: find.caseSensitive)
            if let scope = findScope {
                spec?.columns = Set(scope.columnSet.compactMap { $0 < model.columnCount ? model.sourceColumn($0) : nil })
            }
        }
        guard spec != model.search else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.model.search = spec
            self.findScope = nil // rows change → selection range invalid
            if self.find.onlySelection && spec != nil { self.find.info(String(localized: "Filter on selected columns")) }
            self.document.runPipeline()
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func refreshVisibleCells() {
        let rows = table.rows(in: table.visibleRect)
        guard rows.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                         columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    /// Rows/columns to search (view coordinates) — the whole table or the frozen selection.
    private func findDomain() -> (rows: [Int]?, rowCount: Int, cols: [Int], scope: GridSelection?) {
        if find.onlySelection, let scope = findScope {
            let rows = scope.rowSet.filter { $0 < model.rowCount }
            let cols = scope.columnSet.filter { $0 < model.columnCount }
            return (Array(rows), rows.count, Array(cols), scope)
        }
        return (nil, model.rowCount, Array(0..<model.columnCount), nil)
    }

    func findMatch(backwards: Bool) {
        if findHost.isHidden { showFindBar(replace: false) }
        guard let matcher = currentMatcher() else { return }
        let (rows, rowCount, cols, scope) = findDomain()
        guard rowCount > 0, !cols.isEmpty else { find.info(String(localized: "No matches")); return }
        let reader = model.reader()
        let start = selection.cursor ?? CellPos(row: 0, col: 0)
        findToken?.cancel()
        let token = CancelToken()
        findToken = token
        find.info(String(localized: "Searching…"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hit = Self.scan(reader: reader, matcher: matcher, rows: rows, rowCount: rowCount, cols: cols,
                                scope: scope, start: start, backwards: backwards, token: token)
            DispatchQueue.main.async {
                guard let self, self.findToken === token else { return }
                self.findToken = nil
                guard let hit else { self.find.info(token.isCancelled ? nil : String(localized: "No matches")); return }
                self.setSelection { $0.select(hit) }
                self.find.info(String(localized: "Row \((hit.row + 1).formatted()), \(self.model.header(hit.col))"))
            }
        }
    }

    /// Row by row from the cursor (with wrap-around) to the next match.
    nonisolated private static func scan(reader: CellReader, matcher: TextMatcher, rows: [Int]?, rowCount: Int, cols: [Int],
                                         scope: GridSelection?, start: CellPos, backwards: Bool, token: CancelToken) -> CellPos? {
        let C = cols.count
        let total = rowCount * C
        func rowAt(_ i: Int) -> Int { rows?[i] ?? i }
        // position of the cursor in the domain (or insertion point)
        var ri = 0
        if let rows { ri = rows.firstIndex { $0 >= start.row } ?? rows.count } else { ri = min(start.row, rowCount) }
        let ci = cols.firstIndex { $0 >= start.col } ?? C
        var k = ri * C + ci
        let onCursor = ri < rowCount && ci < C && rowAt(ri) == start.row && cols[ci] == start.col
        if backwards { k -= 1 } else if onCursor { k += 1 }
        for step in 0..<total {
            if step & 0xFFF == 0 && token.isCancelled { return nil }
            let idx = ((k + (backwards ? -step : step)) % total + total) % total
            let r = rowAt(idx / C), c = cols[idx % C]
            if let scope, !scope.contains(r, c) { continue }
            let v = reader.value(r, c)
            if !v.isEmpty && matcher.matches(v) { return CellPos(row: r, col: c) }
        }
        return nil
    }

    private func replaceCurrent() {
        guard let matcher = currentMatcher(), let cur = selection.cursor else { return }
        let inScope = findScope.map { $0.contains(cur.row, cur.col) } ?? true
        if inScope, cur.row < model.rowCount, cur.col < model.columnCount,
           let new = matcher.replace(model.value(cur.row, cur.col), with: find.replacement) {
            document.setCells([(model.sourceRow(cur.row), model.sourceColumn(cur.col), new)], actionName: String(localized: "Replace"))
        }
        findMatch(backwards: false)
    }

    private func replaceAll() {
        endEditing(commit: true)
        guard let matcher = currentMatcher() else { return }
        if find.onlySelection && findScope == nil { find.error(String(localized: "No cells selected")); return }
        let (rows, rowCount, cols, scope) = findDomain()
        let reader = model.reader()
        let model = self.model
        // resolve source coordinates beforehand (the model is only valid on the main thread)
        let srcCols = cols.map { model.sourceColumn($0) }
        let srcRow: [Int] = (0..<rowCount).map { model.sourceRow(rows?[$0] ?? $0) }
        let template = find.replacement
        findToken?.cancel()
        let token = CancelToken()
        findToken = token
        find.info(String(localized: "Replacing…"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var changes: [(row: Int, col: Int, value: String?)] = []
            for i in 0..<rowCount {
                if i & 0xFFF == 0 && token.isCancelled { return }
                let r = rows?[i] ?? i
                for (j, c) in cols.enumerated() {
                    if let scope, !scope.contains(r, c) { continue }
                    let v = reader.value(r, c)
                    if !v.isEmpty || matcher.spec.regex, let new = matcher.replace(v, with: template), new != v {
                        changes.append((srcRow[i], srcCols[j], new))
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self, self.findToken === token, self.model === model else { return }
                self.findToken = nil
                self.document.setCells(changes, actionName: String(localized: "Replace All"))
                self.find.info(changes.isEmpty ? String(localized: "No matches") : String(localized: "\(changes.count.formatted()) cells replaced"))
                self.refreshVisibleCells()
            }
        }
    }

    // MARK: Trefferzahl

    /// Counts matches (occurrences and cells) in the displayed rows or the selection — debounced
    /// and cancellable in the background.
    private func scheduleMatchCount() {
        countWork?.cancel()
        countToken?.cancel()
        guard findHost != nil, !findHost.isHidden, let matcher = currentMatcher(reportErrors: false) else {
            find.countText = nil
            find.counting = false
            return
        }
        let (rows, rowCount, cols, scope) = findDomain()
        let reader = model.reader()
        let token = CancelToken()
        countToken = token
        let work = DispatchWorkItem { [weak self] in
            self?.find.counting = true
            DispatchQueue.global(qos: .userInitiated).async {
                var cells = 0, hits = 0
                for i in 0..<rowCount {
                    if i & 0x3FF == 0 && token.isCancelled { return }
                    let r = rows?[i] ?? i
                    for c in cols {
                        if let scope, !scope.contains(r, c) { continue }
                        let n = matcher.count(in: reader.value(r, c))
                        if n > 0 { cells += 1; hits += n }
                    }
                }
                DispatchQueue.main.async {
                    guard let self, self.countToken === token else { return }
                    self.find.counting = false
                    let f = { (n: Int) in n.formatted() }
                    var text: String
                    switch (hits, cells) {
                    case (0, _): text = String(localized: "No matches")
                    case (1, _): text = String(localized: "1 match")
                    case let (h, c) where h == c: text = String(localized: "\(f(h)) matches")
                    case let (h, c): text = String(localized: "\(f(h)) matches in \(f(c)) cells")
                    }
                    if scope != nil { text += String(localized: " in the selection") }
                    self.find.countText = text
                }
            }
        }
        countWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: Doppelklick im Spaltenkopf

    /// Sorts by the column: text A–Z, numbers/dates descending (largest first). Another
    /// double-click reverses the direction.
    func headerDoubleClicked(viewColumn vc: Int) {
        guard vc < model.columnCount, !document.isIndexing else { NSSound.beep(); return }
        let sc = model.sourceColumn(vc)
        if model.sortKeys.count == 1, let cur = model.sortKeys.first, cur.column == sc {
            sort(sourceColumn: sc, ascending: !cur.ascending)
            return
        }
        let kind = ColumnTyper.kind(model.pipelineInput(), column: sc)
        sort(sourceColumn: sc, ascending: kind == .text)
    }

    /// Double-click on the column divider: left column as wide as its longest text. Up to 100,000
    /// rows immediately, otherwise in the background.
    func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard column < model.columnCount else { return tableView.tableColumns[column].width }
        let vc = column
        let n = model.rowCount
        let reader = model.reader()
        let headerWidth = headerFitWidth(vc)
        if n <= 100_000 {
            let w = max(headerWidth, measure(Self.longestValues(reader, column: vc, rows: n, token: nil) ?? []))
            widths[model.sourceColumn(vc)] = w
            return w
        }
        fitToken?.cancel()
        let token = CancelToken()
        fitToken = token
        let col = tableView.tableColumns[column]
        let sc = model.sourceColumn(vc)
        state.busy = String(localized: "Measuring column width…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let longest = Self.longestValues(reader, column: vc, rows: n, token: token)
            DispatchQueue.main.async {
                guard let self, self.fitToken === token, let longest else { return }
                self.state.busy = nil
                let w = max(headerWidth, self.measure(longest))
                col.width = w
                self.widths[sc] = w
            }
        }
        return col.width
    }

    /// The longest values (by characters) as candidates — only this handful is measured, not every
    /// row.
    nonisolated private static func longestValues(_ reader: CellReader, column: Int, rows: Int, token: CancelToken?) -> [String]? {
        let k = 30
        var top: [(Int, String)] = []
        var minLen = 0
        for r in 0..<rows {
            if r & 0xFFF == 0, token?.isCancelled == true { return nil }
            let v = reader.value(r, column)
            // Wikidata cells by the displayed text, not by the JSON
            let len = WDCell.isCell(v) ? CellDisplay.text(v).utf16.count + 8 : v.utf16.count
            if len == 0 || (top.count >= k && len <= minLen) { continue }
            if top.count >= k, let i = top.indices.min(by: { top[$0].0 < top[$1].0 }) { top.remove(at: i) }
            top.append((len, v))
            minLen = top.map(\.0).min() ?? 0
        }
        return top.map(\.1)
    }

    private func measure(_ values: [String]) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.gridFont]
        var w: CGFloat = 0
        for v in values {
            #if WIKIDATA
            if let c = WDCell.parse(v) {
                w = max(w, GridCellView.wikidataFitWidth(c) - 14)
                continue
            }
            #else
            let v = WDCell.isCell(v) ? CellDisplay.text(v) : v
            #endif
            // the way the cell draws it (line breaks as ⏎)
            let display = v.replacingOccurrences(of: "\r\n", with: " ⏎ ").replacingOccurrences(of: "\n", with: " ⏎ ")
            w = max(w, (display as NSString).size(withAttributes: attrs).width)
        }
        return min(ceil(w) + 14, 1500)
    }

    private func headerFitWidth(_ vc: Int) -> CGFloat {
        let font = NSFont.systemFont(ofSize: max(11, Theme.gridFontSize - 0.5), weight: .semibold)
        let title = (model.header(vc) as NSString).size(withAttributes: [.font: font]).width
        let sorted = model.sortKeys.contains { $0.column == model.sourceColumn(vc) } ? 13.0 : 0
        return ceil(title) + GridHeaderCell.buttonWidth + 18 + sorted
    }
}
