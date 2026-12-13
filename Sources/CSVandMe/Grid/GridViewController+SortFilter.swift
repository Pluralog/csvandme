import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Sorting, AutoFilter, context menus for headers, cells and row numbers.
extension GridViewController {
    // MARK: Sortieren / Filtern / Suche

    var cursorSourceColumn: Int? {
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
        if !state.quickFilter.isEmpty { state.quickFilter = "" }
        guard !model.filters.isEmpty || model.search != nil || model.rowSubset != nil || !model.wdFacets.isEmpty
            || model.rowExpression != nil else { return }
        model.rowExpression = nil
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

    /// Everything that hides rows right now, for the status bar's filter chip — each with its own
    /// way to remove it.
    func activeFilterList() -> [ActiveFilter] {
        var list: [ActiveFilter] = []
        let active = model.filters.filter { $0.value.isActive }
        for sc in active.keys.sorted(by: { (viewColumnOf[$0] ?? Int.max, $0) < (viewColumnOf[$1] ?? Int.max, $1) }) {
            list.append(ActiveFilter(id: "column\(sc)", symbol: "line.3.horizontal.decrease.circle",
                                     title: String(localized: "Filter on “\(model.title(forSource: sc))”")) { [weak self] in
                self?.setFilter(nil, sourceColumn: sc)
            })
        }
        if let s = model.search, !s.text.isEmpty {
            list.append(ActiveFilter(id: "search", symbol: "magnifyingglass",
                                     title: String(localized: "Rows containing “\(s.text)”")) { [weak self] in
                guard let self else { return }
                for g in self.document.grids where g.find.filterRows { g.find.filterRows = false }
                if self.state.quickFilter.isEmpty {
                    self.model.search = nil
                    self.document.runPipeline()
                } else {
                    self.state.quickFilter = "" // re-filters and re-highlights via the window controller
                }
            })
        }
        if let e = model.rowExpression {
            list.append(ActiveFilter(id: "expression", symbol: "function",
                                     title: String(localized: "Expression: \(e.source)")) { [weak self] in
                self?.model.rowExpression = nil
                self?.document.runPipeline()
            })
        }
        if model.rowSubset != nil {
            list.append(ActiveFilter(id: "subset", symbol: "list.bullet.rectangle",
                                     title: model.rowSubsetTitle ?? String(localized: "Selected rows")) { [weak self] in
                self?.model.rowSubset = nil
                self?.model.rowSubsetTitle = nil
                self?.document.runPipeline()
            })
        }
        if model.wdFacets.contains(where: { $0.value.isActive }) {
            list.append(ActiveFilter(id: "facets", symbol: "globe", title: String(localized: "Wikidata facets")) { [weak self] in
                guard let self else { return }
                self.model.wdFacets = [:]
                #if WIKIDATA
                self.wikidataPanel.clearWithoutApplying()
                #endif
                self.document.runPipeline()
            })
        }
        return list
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
        if !isFrozen(vc) { table.scrollColumnToVisible(vc) }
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
        let anchor = columnAnchor(vc)
        pop.show(relativeTo: anchor.rect, of: anchor.view, preferredEdge: .maxY)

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
        m.addItem(columnColorMenuItem(sourceColumn: sc))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Edit Column Title…"), #selector(renameColumn(_:)), vc))
        m.addItem(menuItem(selection.columnSet.count > 1 ? String(localized: "Hide Columns") : String(localized: "Hide Column"),
                           #selector(csvHideColumns(_:)), vc))
        if let hidden = hiddenColumnsMenuItem() { m.addItem(hidden) }
        if frozenColumns > 0 {
            m.addItem(menuItem(String(localized: "Unfreeze Columns"), #selector(csvUnfreezeColumns(_:)), nil))
        } else if vc + 1 < model.columnCount {
            m.addItem(menuItem(String(localized: "Freeze Columns up to Here"), #selector(csvFreezeColumns(_:)), vc))
        }
        m.addItem(menuItem(selection.columnSet.count > 1 ? String(localized: "Delete Columns") : String(localized: "Delete Column"),
                           #selector(deleteSelectedColumns(_:)), nil))
        return m
    }

    /// Remove the filter of a column (source column in the menu item, otherwise the cursor column).
    @objc func clearColumnFilter(_ sender: Any?) {
        guard let sc = (sender as? NSMenuItem)?.representedObject as? Int ?? cursorSourceColumn else { return }
        setFilter(nil, sourceColumn: sc)
    }

    @objc func showFilterFromMenu(_ sender: NSMenuItem) {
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
        m.addItem(menuItem(String(localized: "Fill Down"), #selector(csvFillDown(_:)), nil))
        m.addItem(menuItem(String(localized: "Cell Contents…"), #selector(csvShowCellDetail(_:)), nil))
        m.addItem(menuItem(String(localized: "Row as Form…"), #selector(csvShowRowForm(_:)), nil))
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
        let copyAs = NSMenuItem(title: String(localized: "Copy As"), action: nil, keyEquivalent: "")
        copyAs.submenu = Self.copyAsMenu()
        for i in copyAs.submenu!.items { i.target = self }
        m.addItem(copyAs)
        m.addItem(menuItem(String(localized: "Paste"), #selector(paste(_:)), nil))
        m.addItem(menuItem(String(localized: "Clear Contents"), #selector(delete(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Insert \(rows) Above"), #selector(csvInsertRowsAbove(_:)), nil))
        m.addItem(menuItem(String(localized: "Insert \(rows) Below"), #selector(csvInsertRowsBelow(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Duplicate Row") : String(localized: "Duplicate \(n) Rows"), #selector(csvDuplicateRows(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Delete Row") : String(localized: "Delete \(n) Rows"), #selector(deleteSelectedRows(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(n == 1 ? String(localized: "Show Only This Row") : String(localized: "Show Only These Rows"), #selector(csvShowSelectedRows(_:)), nil))
        let marked = selectedDataRows.allSatisfy(isBookmarked(viewRow:))
        m.addItem(menuItem(marked ? String(localized: "Remove Bookmark") : String(localized: "Add Bookmark"), #selector(csvToggleBookmark(_:)), nil))
        m.addItem(menuItem(String(localized: "Row as Form…"), #selector(csvShowRowForm(_:)), nil))
        m.addItem(menuItem(n == 1 ? String(localized: "Export Row…") : String(localized: "Export Rows…"), #selector(csvExportSelectedRows(_:)), nil))
        m.addItem(.separator())
        m.addItem(menuItem(String(localized: "Transform (GREL)…"), #selector(csvGRELTransform(_:)), nil))
        return m
    }

    /// Selected view rows without the empty new row.
    var selectedDataRows: IndexSet { selection.rowSet.filteredIndexSet { $0 < model.rowCount } }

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
    func insertRows(below: Bool) {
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

    @objc func filterEqualsValue(_ sender: NSMenuItem) {
        guard let (sc, v) = (sender.representedObject as? [Int: String])?.first else { return }
        setFilter(ColumnFilter(condition: v.isEmpty ? .empty : .equals(v)), sourceColumn: sc)
    }

    @objc func filterExcludeValue(_ sender: NSMenuItem) {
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
}
