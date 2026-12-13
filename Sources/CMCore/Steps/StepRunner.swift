import Foundation

public enum StepError: Error, LocalizedError, Equatable {
    case missingColumn(String)
    case invalidExpression(String)
    case invalidRegex(String)
    case tooManyParts(Int)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missingColumn(let c): String(localized: "Column “\(c)” does not exist.")
        case .invalidExpression(let m): String(localized: "Invalid expression: \(m)")
        case .invalidRegex(let m): String(localized: "Invalid regular expression: \(m)")
        case .tooManyParts(let n): String(localized: "Splitting would create \(n) columns (at most \(Step.Split.maxColumns)).")
        case .cancelled: String(localized: "Cancelled")
        }
    }
}

/// Applies steps to a `TableModel` without UI: recipes in the app (the caller snapshots
/// `editState` for undo) and batch processing (private model per file, any thread). Uses the same
/// building blocks as the dialogs (GREL evaluator, `ColumnSplitter`, `ColumnMerge`, `Duplicates`,
/// `TextMatcher`, `Pipeline`), so a recipe does what the dialog did.
public enum StepRunner {
    /// What a step changed (for messages).
    public struct Outcome: Equatable, Sendable {
        public var cells = 0
        public var rowsRemoved = 0
        public var columnsAdded = 0
        public var columnsRemoved = 0
    }

    public static func apply(_ steps: [Step], to model: TableModel, cancel: CancelToken? = nil,
                             progress: ((Int) -> Void)? = nil) throws -> [Outcome] {
        var out: [Outcome] = []
        for (i, s) in steps.enumerated() {
            if cancel?.isCancelled == true { throw StepError.cancelled }
            progress?(i)
            out.append(try apply(s, to: model, cancel: cancel))
        }
        return out
    }

    @discardableResult
    public static func apply(_ step: Step, to model: TableModel, cancel: CancelToken? = nil) throws -> Outcome {
        switch step {
        case .transform(let t): return try transform(t, model, cancel)
        case .addColumn(let a): return try addColumn(a, model, cancel)
        case .split(let s): return try split(s, model)
        case .merge(let m): return try merge(m, model)
        case .rename(let r):
            let c = try column(r.column, model)
            model.addsHeaderRow = model.addsHeaderRow || !model.hasHeaderRow
            model.setHeader(c, r.to)
            return Outcome()
        case .removeColumns(let r):
            let cols = try Set(r.columns.map { try column($0, model) })
            let keep = model.columns.filter { !cols.contains($0) }
            guard !keep.isEmpty else { return Outcome() }
            model.restoreColumns(keep)
            return Outcome(columnsRemoved: cols.count)
        case .reorderColumns(let r):
            let listed = r.columns.compactMap { model.sourceColumn(titled: $0) }.filter(model.columns.contains)
            var seen = Set<Int>()
            let first = listed.filter { seen.insert($0).inserted }
            model.restoreColumns(first + model.columns.filter { !seen.contains($0) })
            return Outcome()
        case .sort(let s):
            model.sortKeys = try s.keys.map { SortKey(column: try column($0.column, model), ascending: $0.ascending) }
            guard let r = Pipeline.run(model.pipelineInput(), cancel: cancel) else { throw StepError.cancelled }
            model.applyPipeline(order: r.order, visible: r.visible)
            return Outcome()
        case .removeRows(let r):
            let match = try rows(r.filter, model, cancel)
            let remove: IndexSet
            if r.keepMatching {
                let keep = Set(match)
                remove = IndexSet(model.allRowsInOrder.lazy.filter { !keep.contains($0) }.map(Int.init))
            } else {
                remove = IndexSet(match.map(Int.init))
            }
            model.deleteSourceRows(remove)
            return Outcome(rowsRemoved: remove.count)
        case .removeDuplicates(let d):
            let cols = try d.columns.map { try column($0, model) }
            guard let res = Duplicates.find(model.pipelineInput(), rows: try rows(d.rows, model, cancel), columns: cols,
                                            options: d.options, cancel: cancel) else { throw StepError.cancelled }
            model.deleteSourceRows(IndexSet(res.repeats.map(Int.init)))
            return Outcome(rowsRemoved: res.repeats.count)
        case .replace(let r): return try replace(r, model, cancel)
        }
    }

    // MARK: Helpers

    static func column(_ title: String, _ model: TableModel) throws -> Int {
        guard let c = model.sourceColumn(titled: title) else { throw StepError.missingColumn(title) }
        return c
    }

    /// Source rows (table order) matching a filter; nil filter = all rows.
    static func rows(_ spec: RowFilterSpec?, _ model: TableModel, _ cancel: CancelToken?) throws -> [Int32] {
        let all = model.allRowsInOrder
        guard let spec, !spec.isEmpty else { return all }
        var filters: [Int: ColumnFilter] = [:]
        for f in spec.filters { filters[try column(f.column, model)] = f.filter }
        var search: SearchSpec?
        if let s = spec.search {
            search = SearchSpec(text: s.text, regex: s.regex, caseSensitive: s.caseSensitive,
                                columns: try s.columns.map { Set(try $0.map { try column($0, model) }) })
            if s.regex { _ = try matcher(search!) }
        }
        var expression: RowExpression?
        for c in spec.expressionColumns ?? [] { _ = try column(c, model) }
        if let e = spec.expression, !e.isEmpty {
            do {
                expression = try RowExpression(e, columns: model.columnOrder.map { (model.title(forSource: $0), $0) })
            } catch {
                throw StepError.invalidExpression(error.localizedDescription)
            }
        }
        let input = PipelineInput(source: model.source, rowCount: model.dataRowCount, dialect: model.dialect,
                                  columns: model.columnOrder, edits: model.edits, deleted: model.rows.deleted,
                                  sortKeys: [], filters: filters, search: search, rowSubset: nil, manualOrder: nil,
                                  wdFacets: [:], expression: expression)
        guard let r = Pipeline.run(input, cancel: cancel) else { throw StepError.cancelled }
        guard let visible = r.visible else { return all }
        // keep table order (the pipeline ran without the current sort)
        let set = Set(visible)
        return all.filter(set.contains)
    }

    static func matcher(_ spec: SearchSpec) throws -> TextMatcher {
        do { return try TextMatcher(spec) } catch { throw StepError.invalidRegex(error.localizedDescription) }
    }

    /// Inserts new empty columns right of `after` (nil = at the front); titles made unique.
    static func insertColumns(after: Int?, titles: [String], _ model: TableModel) -> [Int] {
        var cols = model.columns
        let at = after.flatMap { cols.firstIndex(of: $0).map { $0 + 1 } } ?? (after == nil ? 0 : cols.count)
        let new = titles.map { t -> Int in
            let c = model.reserveColumn()
            model.setHeader(c, model.uniqueTitle(t))
            return c
        }
        cols.insert(contentsOf: new, at: at)
        model.restoreColumns(cols)
        return new
    }

    /// GREL over rows; `write` gets (row index in `rows`, source row, result).
    static func evaluate(_ program: GRELProgram, rows: [Int32], valueColumn: Int?, columnName: String,
                         onError: Step.Transform.OnError, blankKeeps: Bool, _ model: TableModel,
                         _ cancel: CancelToken?) throws -> [String?] {
        let snap = model.snapshot()
        var titles: [String: Int] = [:]
        for c in model.columns where titles[model.title(forSource: c)] == nil { titles[model.title(forSource: c)] = c }
        let n = rows.count
        var out = [String?](repeating: nil, count: n)
        let chunk = 16_384
        let chunks = (n + chunk - 1) / chunk
        out.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                if cancel?.isCancelled == true { return }
                let ev = GRELEvaluator(dialect: snap.dialect)
                for i in (ci * chunk)..<min(n, (ci + 1) * chunk) {
                    let r = Int(rows[i])
                    let v = valueColumn.map { snap.value(r, $0) } ?? ""
                    let ctx = GRELContext(value: v, columnName: columnName, rowIndex: r) { name in
                        titles[name].map { snap.value(r, $0) }
                    }
                    let res = ev.output(ev.evaluate(program, ctx))
                    if let t = res.text {
                        (base + i).pointee = t
                    } else {
                        switch onError {
                        case .keep: (base + i).pointee = blankKeeps ? "" : v
                        case .blank: (base + i).pointee = ""
                        case .message: (base + i).pointee = String(localized: "#ERROR: ") + (res.message ?? "")
                        }
                    }
                }
            }
        }
        if cancel?.isCancelled == true { throw StepError.cancelled }
        return out
    }

    static func parse(_ expression: String, _ model: TableModel) throws -> GRELProgram {
        let p: GRELProgram
        do {
            p = try GREL.parse(expression, columns: model.columns.map(model.title(forSource:)))
        } catch {
            throw StepError.invalidExpression(error.localizedDescription)
        }
        // `cells["Title"]` (OpenRefine style) to a column that doesn't exist
        for c in p.referencedColumns { _ = try column(c, model) }
        return p
    }

    // MARK: Steps

    static func transform(_ t: Step.Transform, _ model: TableModel, _ cancel: CancelToken?) throws -> Outcome {
        let cols = t.columns.isEmpty ? model.columns : try t.columns.map { try column($0, model) }
        let names = t.columns.isEmpty ? cols.map(model.title(forSource:)) : t.columns
        for c in t.uses ?? [] { _ = try column(c, model) }
        let rowList = try rows(t.rows, model, cancel)
        let program = try parse(t.expression, model)
        if let title = t.newColumn, let c = cols.first {
            let values = try evaluate(program, rows: rowList, valueColumn: c, columnName: names[0], onError: t.onError,
                                      blankKeeps: true, model, cancel)
            let nc = insertColumns(after: c, titles: [title], model)[0]
            var changes: [(row: Int, col: Int, value: String?)] = []
            for (i, r) in rowList.enumerated() where !(values[i] ?? "").isEmpty { changes.append((Int(r), nc, values[i])) }
            model.applyBulk(changes)
            return Outcome(cells: changes.count, columnsAdded: 1)
        }
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (j, c) in cols.enumerated() {
            let values = try evaluate(program, rows: rowList, valueColumn: c, columnName: names[j], onError: t.onError,
                                      blankKeeps: false, model, cancel)
            for (i, r) in rowList.enumerated() {
                if let v = values[i], v != model.sourceValue(Int(r), c) { changes.append((Int(r), c, v)) }
            }
        }
        model.applyBulk(changes)
        return Outcome(cells: changes.count)
    }

    static func addColumn(_ a: Step.AddColumn, _ model: TableModel, _ cancel: CancelToken?) throws -> Outcome {
        let after = try a.after.map { try column($0, model) }
        guard let e = a.expression, !e.isEmpty else {
            _ = insertColumns(after: after, titles: [a.title], model)
            return Outcome(columnsAdded: 1)
        }
        let program = try parse(e, model)
        let rowList = model.allRowsInOrder
        let values = try evaluate(program, rows: rowList, valueColumn: after, columnName: a.after ?? "", onError: .keep,
                                  blankKeeps: true, model, cancel)
        let nc = insertColumns(after: after, titles: [a.title], model)[0]
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, r) in rowList.enumerated() where !(values[i] ?? "").isEmpty { changes.append((Int(r), nc, values[i])) }
        model.applyBulk(changes)
        return Outcome(cells: changes.count, columnsAdded: 1)
    }

    static func split(_ s: Step.Split, _ model: TableModel) throws -> Outcome {
        let c = try column(s.column, model)
        let splitter: ColumnSplitter
        do {
            splitter = try ColumnSplitter(s.splitSeparator, maxParts: s.maxParts, trim: s.trim)
        } catch {
            throw StepError.invalidRegex(error.localizedDescription)
        }
        let snap = model.snapshot()
        let rowList = model.allRowsInOrder
        let parts = rowList.map { splitter.split(snap.value(Int($0), c)) }
        let n = parts.map(\.count).max() ?? 0
        guard n <= Step.Split.maxColumns else { throw StepError.tooManyParts(n) }
        guard n > 1 else { return Outcome() }
        let base = (s.prefix ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? s.column : s.prefix!.trimmingCharacters(in: .whitespaces)
        let new = insertColumns(after: c, titles: (1...n).map { "\(base) \($0)" }, model)
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, r) in rowList.enumerated() {
            for (j, p) in parts[i].enumerated() where !p.isEmpty { changes.append((Int(r), new[j], p)) }
        }
        model.applyBulk(changes)
        if s.removeOriginal { model.restoreColumns(model.columns.filter { $0 != c }) }
        return Outcome(cells: changes.count, columnsAdded: n, columnsRemoved: s.removeOriginal ? 1 : 0)
    }

    static func merge(_ m: Step.Merge, _ model: TableModel) throws -> Outcome {
        let cols = try m.columns.map { try column($0, model) }
        guard cols.count >= 2 else { return Outcome() }
        let snap = model.snapshot()
        let rowList = model.allRowsInOrder
        let last = cols.max { (model.columns.firstIndex(of: $0) ?? -1) < (model.columns.firstIndex(of: $1) ?? -1) }
        let title = m.title.trimmingCharacters(in: .whitespaces).isEmpty ? String(localized: "Merged") : m.title
        let nc = insertColumns(after: last, titles: [title], model)[0]
        var changes: [(row: Int, col: Int, value: String?)] = []
        for r in rowList {
            let v = ColumnMerge.join(cols.map { snap.value(Int(r), $0) }, separator: m.separator, skipEmpty: m.skipEmpty)
            if !v.isEmpty { changes.append((Int(r), nc, v)) }
        }
        model.applyBulk(changes)
        if m.removeOriginals {
            let remove = Set(cols)
            model.restoreColumns(model.columns.filter { !remove.contains($0) })
        }
        return Outcome(cells: changes.count, columnsAdded: 1, columnsRemoved: m.removeOriginals ? cols.count : 0)
    }

    static func replace(_ r: Step.Replace, _ model: TableModel, _ cancel: CancelToken?) throws -> Outcome {
        let cols = try r.columns.map { try $0.map { try column($0, model) } } ?? model.columns
        let m = try matcher(SearchSpec(text: r.find, regex: r.regex, caseSensitive: r.caseSensitive))
        let rowList = try rows(r.rows, model, cancel)
        let snap = model.snapshot()
        var changes: [(row: Int, col: Int, value: String?)] = []
        for (i, row) in rowList.enumerated() {
            if i & 0xFFF == 0 && cancel?.isCancelled == true { throw StepError.cancelled }
            for c in cols {
                let v = snap.value(Int(row), c)
                if !v.isEmpty || r.regex, let new = m.replace(v, with: r.replacement), new != v {
                    changes.append((Int(row), c, new))
                }
            }
        }
        model.applyBulk(changes)
        return Outcome(cells: changes.count)
    }
}
