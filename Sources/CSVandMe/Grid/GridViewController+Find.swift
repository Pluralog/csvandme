import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Find & Replace bar, match highlighting and counting.
extension GridViewController {
    // MARK: Suchen & Ersetzen

    func setupFind() {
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
        highlight = quickFilterMatcher
        if find.filterRows { find.filterRows = false } else { refreshVisibleCells() }
        view.window?.makeFirstResponder(table)
    }

    /// The toolbar's search field as a search request (plain text, all columns, case-insensitive —
    /// the raw-byte fast path of the pipeline).
    var quickFilterSpec: SearchSpec? {
        state.quickFilter.isEmpty ? nil : SearchSpec(text: state.quickFilter, regex: false, caseSensitive: false)
    }

    var quickFilterMatcher: TextMatcher? { quickFilterSpec.flatMap { try? TextMatcher($0) } }

    /// Current search request; errors (invalid regex) go into the bar.
    func currentMatcher(reportErrors: Bool = true) -> TextMatcher? {
        guard !find.query.isEmpty else { return nil }
        do {
            return try TextMatcher(SearchSpec(text: find.query, regex: find.regex, caseSensitive: find.caseSensitive))
        } catch {
            if reportErrors { find.error(error.localizedDescription) }
            return nil
        }
    }

    func searchChanged() {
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
        highlight = findHost.isHidden ? quickFilterMatcher : currentMatcher()
        refreshVisibleCells()
        scheduleMatchCount()

        // Filter rows with matches (debounced, runs through the pipeline); without the find bar's
        // “only matching rows” the toolbar's quick filter applies.
        searchWork?.cancel()
        var spec = quickFilterSpec
        if find.filterRows, !findHost.isHidden, highlight != nil {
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

    func refreshVisibleCells() {
        let rows = table.rows(in: table.visibleRect)
        guard rows.length > 0 else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: rows.location..<(rows.location + rows.length)),
                         columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    /// Rows/columns to search (view coordinates) — the whole table or the frozen selection.
    func findDomain() -> (rows: [Int]?, rowCount: Int, cols: [Int], scope: GridSelection?) {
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

    func replaceCurrent() {
        guard let matcher = currentMatcher(), let cur = selection.cursor else { return }
        let inScope = findScope.map { $0.contains(cur.row, cur.col) } ?? true
        if inScope, cur.row < model.rowCount, cur.col < model.columnCount,
           let new = matcher.replace(model.value(cur.row, cur.col), with: find.replacement) {
            document.setCells([(model.sourceRow(cur.row), model.sourceColumn(cur.col), new)], actionName: String(localized: "Replace"))
        }
        findMatch(backwards: false)
    }

    func replaceAll() {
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
        // repeatable: all visible cells (not “Only Selection”) of the current view
        var step: Step?
        if scope == nil {
            let (spec, ok) = RowFilterSpec.current(of: model)
            if ok {
                let all = model.hiddenColumns.isEmpty ? nil : (0..<model.columnCount).map(model.header)
                step = .replace(.init(find: matcher.spec.text, replacement: template, regex: matcher.spec.regex,
                                      caseSensitive: matcher.spec.caseSensitive, columns: all, rows: spec))
            }
        }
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
                if !changes.isEmpty { self.document.recordStep(step) }
                self.document.setCells(changes, actionName: String(localized: "Replace All"))
                self.find.info(changes.isEmpty ? String(localized: "No matches") : String(localized: "\(changes.count.formatted()) cells replaced"))
                self.refreshVisibleCells()
            }
        }
    }

    // MARK: Trefferzahl

    /// Counts matches (occurrences and cells) in the displayed rows or the selection — debounced
    /// and cancellable in the background.
    func scheduleMatchCount() {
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
}
