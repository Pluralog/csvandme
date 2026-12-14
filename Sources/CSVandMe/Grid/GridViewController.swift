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

    let scrollView = GridScrollView()
    let table = GridTableView()
    let headerView = GridHeaderView()
    var ruler: RowRulerView!
    var selection = GridSelection()

    var editor: NSTextField?
    var editing: CellPos?
    /// Column in which an entry started via ⇥ — ↩ jumps back there (like Excel/Numbers when
    /// entering row by row).
    var entryStartCol: Int?
    /// Source column → view column (for fast mapping in viewFor).
    var viewColumnOf: [Int: Int] = [:]
    var rightAligned: Set<Int> = []
    /// Column widths per source column survive a rebuild.
    var widths: [Int: CGFloat] = [:]
    /// Leading view columns that stay in place while scrolling horizontally. They are hidden in the
    /// table and drawn by the ruler (`RowRulerView`) with their headers in `FrozenHeaderView`.
    var frozenColumns = 0
    let frozenHeader = FrozenHeaderView()
    var suppressColumnMove = false
    var statsToken: CancelToken?
    var statsWork: DispatchWorkItem?
    var popover: NSPopover?
    /// File comparison: cells with a different value in the compared file (source coordinates →
    /// value there).
    var diffMarks: [CellKey: String] = [:]
    /// Schema violations: cell → problem (tooltip).
    var issueMarks: [CellKey: String] = [:]
    /// Title of the row subset shown by "Mark Differences" (removed again with the marks).
    var diffSubsetTitle: String?
    var issueSubsetTitle: String?
    /// View → “Show Invisible Characters”: NBSP, zero-width characters, tabs and line breaks visible.
    var showsInvisible = false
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
    var findHost: NSHostingView<FindBarView>!
    var highlight: TextMatcher?
    /// Selection frozen by “Only Selection” (showing matches moves the cursor).
    var findScope: GridSelection?
    var findToken: CancelToken?
    var searchWork: DispatchWorkItem?
    var countToken: CancelToken?
    var countWork: DispatchWorkItem?
    var fitToken: CancelToken?

    /// Lower pane of a split window: no status bar of its own (the window has one).
    let isSecondary: Bool
    /// Conditional formatting of the drawn cells (copied from the document on changes).
    var formatter: FormatEvaluator?

    init(document: CSVDocument, secondary: Bool = false) {
        self.document = document
        self.isSecondary = secondary
        super.init(nibName: nil, bundle: nil)
    }

    /// The table got the keyboard focus: this pane now drives the status bar and the dialogs.
    func becameActive() {
        guard document.activeGrid !== self else { return }
        document.activeGrid = self
        updateStats()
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
        table.gridStyleMask = Theme.gridLines.mask
        table.gridColor = Theme.gridLine
        table.usesAlternatingRowBackgroundColors = Theme.zebra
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
        frozenHeader.controller = self
        frozenHeader.isHidden = true
        scrollView.frozenHeader = frozenHeader
        scrollView.addSubview(frozenHeader)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        let status = NSHostingView(rootView: StatusBarView(state: document.state))
        status.heightAnchor.constraint(equalToConstant: 26).isActive = true
        status.isHidden = isSecondary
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

        state.showStructure = { [weak self] in self?.csvShowStructure(nil) }
        state.reloadFromDisk = { [weak self] in self?.document.csvReloadFromDisk(nil) }
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged),
                                               name: Theme.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        formatter = document.formatEvaluator
        modelDidChange(resetColumns: true)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(table)
        if selection.isEmpty && model.columnCount > 0 {
            setSelection { $0.select(CellPos(row: 0, col: 0)) }
        }
        // The ruler's inset is only final after the first layout; until then the first column
        // could stay partly under the row numbers.
        DispatchQueue.main.async { [weak self] in
            guard let self, let c = self.selection.cursor, c.col == 0 else { return }
            self.scrollView.scrollToLeftEdge()
        }
    }

    @objc func scrolled() {
        ruler.needsDisplay = true
        // The editor of a frozen cell lives in the ruler, which does not scroll.
        if let p = editing, isFrozen(p.col) { endEditing(commit: true) }
    }

    /// Status bar statistics settings.
    @objc func defaultsChanged() { updateStats() }

    /// Settings → Appearance or ⌘+/⌘− (`Theme.reload` already ran).
    @objc func themeChanged() {
        GridCellView.refreshFonts()
        table.rowHeight = Theme.rowHeight
        table.gridStyleMask = Theme.gridLines.mask
        table.usesAlternatingRowBackgroundColors = Theme.zebra
        ruler.updateThickness(rowCount: model.rowCount)
        table.reloadData()
        table.headerView?.needsDisplay = true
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
        if !document.formatStats.isEmpty { document.scheduleFormatStats() }
        #if WIKIDATA
        if resetColumns { applyWikidataHeaderStats() }
        scheduleWikidataStats()
        #endif
    }

    func cellsDidChange(_ cells: [(Int, Int)]) {
        ruler.needsDisplay = true
        let rows = table.rows(in: table.visibleRect)
        if rows.length > 0 {
            table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                             columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
        updateStats()
        scheduleMatchCount()
        document.scheduleFormatStats()
        #if WIKIDATA
        scheduleWikidataStats()
        #endif
    }

    func headersDidChange() {
        for (i, col) in table.tableColumns.enumerated() where i < model.columnCount {
            col.headerCell.stringValue = model.header(i)
        }
        headerView.needsDisplay = true
        frozenHeader.needsDisplay = true
    }

    /// After reinterpretation the old widths no longer fit.
    func forgetColumnWidths() {
        widths = [:]
        while let c = table.tableColumns.last { table.removeTableColumn(c) }
    }

    func updateCounts() {
        state.visibleRows = model.rowCount
        state.totalRows = model.totalRowCount
        state.columns = model.columnCount
        state.hasActiveFilter = model.isFiltered
        state.hiddenColumns = model.hiddenColumns.count
        state.activeFilters = activeFilterList()
        state.clearAllFilters = { [weak self] in self?.clearFilters(nil) }
    }

    func rebuildColumns() {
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
        applyFrozenColumns()
    }

    func estimateWidth(header: String, values: [String]) -> CGFloat {
        let font = Theme.gridFont
        let hfont = NSFont.systemFont(ofSize: Theme.gridFontSize, weight: .semibold)
        var w = (header as NSString).size(withAttributes: [.font: hfont]).width + GridHeaderCell.buttonWidth + 28
        for v in values.prefix(40) {
            let line = v.split(whereSeparator: \.isNewline).first.map(String.init) ?? v
            w = max(w, (String(line.prefix(80)) as NSString).size(withAttributes: [.font: font]).width + 14)
        }
        return min(max(w, 56), 380)
    }

    func sourceColumn(of col: NSTableColumn) -> Int {
        Int(col.identifier.rawValue.dropFirst()) ?? 0
    }

    func updateHeaderIndicators() {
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
        frozenHeader.needsDisplay = true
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
        let v = (tableView.makeView(withIdentifier: GridCellView.identifier, owner: nil) as? GridCellView) ?? {
            let c = GridCellView()
            c.identifier = GridCellView.identifier
            return c
        }()
        configure(v, row: row, sourceColumn: sourceColumn(of: tableColumn))
        return v
    }

    /// Sets up a cell view for a view row and source column — used by the table and by the ruler,
    /// which draws the frozen columns.
    func configure(_ v: GridCellView, row: Int, sourceColumn sc: Int) {
        if isNewRow(row) {
            let vc = viewColumnOf[sc] ?? -1
            v.text = ""
            #if WIKIDATA
            v.wd = nil
            v.showsInlineCandidates = false
            v.wdCellTip = nil
            #endif
            v.isEdited = false
            v.fill = nil
            v.isMatch = false
            v.isDiff = false
            v.toolTip = nil
            v.isSelected = selection.contains(row, vc)
            v.isCursor = selection.cursor == CellPos(row: row, col: vc) && editing == nil
            return
        }
        let srcRow = model.sourceRow(row)
        #if WIKIDATA
        v.text = model.sourceValue(srcRow, sc)
        v.wd = parsedWikidataCell(v.text)
        v.showsInlineCandidates = (v.wd?.status == .candidates || v.wd?.status == .none) && !inlineLines.isEmpty && inlineLines[Int32(srcRow)] != nil
        // Wikidata cells get tooltip areas (first line, each candidate) instead of one view tooltip
        v.wdCellTip = v.wd.map { wikidataTooltip($0, listsCandidates: !v.showsInlineCandidates) }
        let cellTip: String? = nil
        #else
        // Without the Wikidata features: show Wikidata cells as labels instead of JSON
        let raw = model.sourceValue(srcRow, sc)
        v.text = WDCell.isCell(raw) ? CellDisplay.text(raw) : raw
        let cellTip: String? = nil
        #endif
        v.isEdited = !model.edits.isEmpty && model.edits.isEdited(srcRow, sc)
        if showsInvisible { v.text = TextRepair.visualized(v.text) }
        if diffMarks.isEmpty {
            v.isDiff = false
            v.toolTip = cellTip
        } else {
            let other = diffMarks[CellKey(srcRow, sc)]
            v.isDiff = other != nil
            v.toolTip = other.map { String(localized: "In the compared file: ") + ($0.isEmpty ? String(localized: "(empty)") : CellDisplay.text($0)) } ?? cellTip
        }
        if issueMarks.isEmpty {
            v.isIssue = false
        } else if let issue = issueMarks[CellKey(srcRow, sc)] {
            v.isIssue = true
            v.toolTip = issue
        } else {
            v.isIssue = false
        }
        v.alignRight = rightAligned.contains(sc)
        v.fill = formatter.flatMap { f in
            f.fill(column: sc, value: CellDisplay.text(model.sourceValue(srcRow, sc))) { c in
                CellDisplay.text(self.model.sourceValue(srcRow, c))
            }
        }.map { f in
            (NSColor(hexString: f.color) ?? .systemYellow).withAlphaComponent(0.12 + 0.43 * f.strength)
        }
        let vc = viewColumnOf[sc] ?? -1
        v.isMatch = highlight.map { m in
            !v.text.isEmpty && m.matches(v.text) && (findScope.map { $0.contains(row, vc) } ?? true)
        } ?? false
        v.isSelected = selection.contains(row, vc)
        v.isCursor = selection.cursor == CellPos(row: row, col: vc) && editing == nil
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
            guard let self else { return }
            self.document.recordStep(.reorderColumns(.init(columns: cols.map(self.model.title(forSource:)))))
            self.document.setColumns(cols, actionName: String(localized: "Move Column"))
        }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        if let col = notification.userInfo?["NSTableColumn"] as? NSTableColumn {
            widths[sourceColumn(of: col)] = col.width
        }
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
        case #selector(csvCopyWithHeaders(_:)), #selector(csvCopyAs(_:)): return !selection.isEmpty
        case #selector(csvShowSelectedRows(_:)): return !selectedDataRows.isEmpty && !busy
        case #selector(csvExportSelectedRows(_:)): return !selectedDataRows.isEmpty
        case #selector(deleteSelectedColumns(_:)): return !selection.isEmpty && selection.columnSet.count < model.columnCount
        case #selector(sortAscending(_:)), #selector(sortDescending(_:)):
            return (item.representedObject != nil || selection.cursor != nil) && !busy
        case #selector(clearSort(_:)): return !model.sortKeys.isEmpty && !busy
        case #selector(showFilter(_:)): return selection.cursor != nil && !busy
        case #selector(clearFilters(_:)): return model.isFiltered || model.search != nil || !model.filters.isEmpty || model.rowSubset != nil || !model.wdFacets.isEmpty || model.rowExpression != nil
        case #selector(csvFilterByExpression(_:)): return model.columnCount > 0 && !busy
        case #selector(csvDeleteVisibleRows(_:)), #selector(csvKeepVisibleRows(_:)): return model.isFiltered && !busy
        case #selector(clearColumnFilter(_:)):
            let sc = item.representedObject as? Int ?? cursorSourceColumn
            return sc.map { model.filters[$0] != nil } ?? false
        case #selector(csvFindNext(_:)), #selector(csvFindPrevious(_:)): return !find.query.isEmpty
        case #selector(renameColumn(_:)): return item.representedObject != nil || selection.cursor != nil
        case #selector(csvFindDuplicates(_:)): return model.rowCount > 1 && !busy
        case #selector(csvShowStructure(_:)): return document.structureReport != nil
        case #selector(csvGoTo(_:)): return model.columnCount > 0
        case #selector(csvFreezeColumns(_:)):
            let vc = item.representedObject as? Int ?? selection.cursor?.col ?? 0
            return vc + 1 < model.columnCount
        case #selector(csvUnfreezeColumns(_:)): return frozenColumns > 0
        case #selector(csvGRELTransform(_:)): return !selection.isEmpty && model.rowCount > 0 && !busy
        case #selector(csvHideColumns(_:)): return (item.representedObject != nil || !selection.isEmpty) && model.columnCount > 1
        case #selector(csvShowAllColumns(_:)): return !model.hiddenColumns.isEmpty
        case #selector(csvInsertColumnLeft(_:)), #selector(csvInsertColumnRight(_:)): return !busy
        case #selector(csvSplitColumn(_:)), #selector(csvShowProfile(_:)):
            return (item.representedObject != nil || selection.cursor != nil) && model.rowCount > 0 && !busy
        case #selector(csvMergeColumns(_:)): return model.columnCount > 1 && !busy
        case #selector(csvPseudonymize(_:)): return model.columnCount > 1 && model.rowCount > 0 && !busy
        case #selector(csvResolveIDs(_:)): return model.rowCount > 0 && !busy
        case #selector(csvCompareWithFile(_:)), #selector(csvLookupValues(_:)): return !busy
        case #selector(csvGroupAggregate(_:)): return model.columnCount > 0 && !busy
        case #selector(csvSplitIntoFiles(_:)): return model.rowCount > 0 && !busy
        case #selector(csvClearDiffMarks(_:)): return !diffMarks.isEmpty || !issueMarks.isEmpty
        case #selector(csvCheckSchema(_:)), #selector(csvSQLConsole(_:)): return model.columnCount > 0 && !busy
        case #selector(csvFixMojibake(_:)), #selector(csvCleanInvisible(_:)): return model.rowCount > 0 && !busy
        case #selector(csvShowInvisible(_:)):
            item.state = showsInvisible ? .on : .off
            return true
        case #selector(csvAITransform(_:)): return !selection.isEmpty && model.rowCount > 0 && !busy
        case #selector(csvFillDown(_:)), #selector(csvFillSeries(_:)), #selector(csvFillCells(_:)):
            return !selection.isEmpty && model.rowCount > 0
        case #selector(csvShowCellDetail(_:)): return selection.cursor != nil && model.columnCount > 0
        case #selector(csvShowRowForm(_:)): return model.rowCount > 0 && model.columnCount > 0
        case #selector(csvToggleBookmark(_:)): return selection.cursor.map { $0.row < model.rowCount } ?? false
        case #selector(csvNextBookmark(_:)), #selector(csvPreviousBookmark(_:)), #selector(csvShowBookmarkedRows(_:)),
             #selector(csvClearBookmarks(_:)):
            return !document.bookmarks.isEmpty
        case #selector(csvConditionalFormatting(_:)): return model.columnCount > 0
        default: return true
        }
    }

}
