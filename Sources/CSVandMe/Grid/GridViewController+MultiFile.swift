import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// A second table for lookup/compare: an open document or a file (sandbox: chosen in a panel).
struct OtherTable {
    let name: String
    let snapshot: TableSnapshot
    /// Titles of `snapshot.columns`.
    let titles: [String]
    /// Source rows in table order.
    let rows: [Int32]
}

/// Phase 2: several tables — lookup (join), group & aggregate, split into files.
extension GridViewController {
    static let tableContentTypes: [UTType] = ["public.comma-separated-values-text", "public.tab-separated-values-text",
                                              "public.plain-text", "org.openxmlformats.spreadsheetml.sheet",
                                              "org.oasis-open.opendocument.spreadsheet", "public.xml", "public.json"]
        .compactMap { UTType($0) }

    // MARK: Choosing the other table

    /// Another open document (popup) or a file; `done` on the main thread.
    func chooseOtherTable(message: String, prompt: String, done: @escaping (OtherTable) -> Void) {
        guard let window = view.window else { return }
        let others = NSDocumentController.shared.documents.compactMap { $0 as? CSVDocument }
            .filter { $0 !== document && $0.model != nil }
        guard !others.isEmpty else {
            chooseOtherFile(message: message, prompt: prompt, window: window, done: done)
            return
        }
        let alert = NSAlert()
        alert.messageText = message
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        for d in others { popup.addItem(withTitle: d.displayName ?? "") }
        popup.menu?.addItem(.separator())
        popup.addItem(withTitle: String(localized: "Other File…"))
        alert.accessoryView = popup
        alert.addButton(withTitle: prompt)
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            let i = popup.indexOfSelectedItem
            if i < others.count {
                let m = others[i].model!
                let snap = m.snapshot()
                done(OtherTable(name: others[i].displayName ?? "", snapshot: snap, titles: snap.columns.map(m.title(forSource:)),
                                rows: (0..<snap.rowCount).map { Int32(snap.sourceRow($0)) }))
            } else {
                DispatchQueue.main.async { self.chooseOtherFile(message: message, prompt: prompt, window: window, done: done) }
            }
        }
    }

    private func chooseOtherFile(message: String, prompt: String, window: NSWindow, done: @escaping (OtherTable) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.tableContentTypes
        panel.message = message
        panel.prompt = prompt
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self, resp == .OK, let url = panel.url else { return }
            self.state.busy = String(localized: "Loading “\(url.lastPathComponent)”…")
            DispatchQueue.global(qos: .userInitiated).async {
                let loaded = Result { try Converter.load(url) }
                DispatchQueue.main.async {
                    self.state.busy = nil
                    switch loaded {
                    case .success(let (src, d)):
                        let cols = Array(0..<src.columnCount)
                        let titles = cols.map { c in
                            if let h = src.headers, c < h.count, !h[c].isEmpty { return h[c] }
                            return SourceTable.columnLetter(c)
                        }
                        let snap = TableSnapshot(source: src, dialect: d, columns: cols, headers: src.hasHeader ? titles : nil,
                                                 edits: CellEdits(), rows: nil)
                        done(OtherTable(name: url.lastPathComponent, snapshot: snap, titles: titles,
                                        rows: (0..<Int32(src.rowCount)).map { $0 }))
                    case .failure(let e):
                        NSAlert(error: e).beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    // MARK: Lookup (2.1)

    @objc func csvLookupValues(_ sender: Any?) {
        endEditing(commit: true)
        chooseOtherTable(message: String(localized: "Look up values in:"), prompt: String(localized: "Continue")) { [weak self] other in
            self?.presentLookup(other)
        }
    }

    func presentLookup(_ other: OtherTable) {
        let here = (0..<model.columnCount).map { JoinModel.Col(id: model.sourceColumn($0), title: model.header($0)) }
        let there = zip(other.snapshot.columns, other.titles).map { JoinModel.Col(id: $0, title: $1) }
        let vm = JoinModel(otherName: other.name, here: here, there: there, a: model.snapshot(), aRows: model.allRowsInOrder,
                           other: other, preferredHere: selection.cursor.map { model.sourceColumn($0.col) })
        let host = NSHostingController(rootView: JoinView(model: vm))
        let model = self.model
        vm.onApply = { [weak self, weak vm] r in
            guard let self, let vm, self.model === model else { return }
            self.applyLookup(r, vm: vm)
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    private func applyLookup(_ r: TableJoin.Result, vm: JoinModel) {
        let name = String(localized: "Look Up from “\(vm.otherName)”")
        switch vm.mode {
        case .onlyUnmatched:
            showOnlyRows(Set(r.unmatched), title: String(localized: "Rows without match in “\(vm.otherName)”"))
        case .addColumns, .addColumnsKeepMatched:
            let build = ColumnBuild(afterViewCol: model.columnCount - 1, titles: vm.taken.map(\.title), rows: vm.aRows,
                                    values: r.values, removeSourceColumns: [], actionName: name)
            document.undoGroup(name) {
                applyColumnBuild(build)
                if vm.mode == .addColumnsKeepMatched {
                    document.deleteSourceRows(IndexSet(r.unmatched.map(Int.init)), actionName: name)
                }
            }
        }
    }

    // MARK: Group & aggregate (2.3)

    @objc func csvGroupAggregate(_ sender: Any?) {
        endEditing(commit: true)
        let cols = (0..<model.columnCount).map { GroupModel.Col(id: model.sourceColumn($0), title: model.header($0)) }
        let marked = selection.coversFullColumns(rowCount: model.rowCount) ? selection.columnSet.map(model.sourceColumn) : []
        let vm = GroupModel(columns: cols, input: model.pipelineInput(), allRows: model.allRowsInOrder, visibleRows: model.visibleRows,
                            preselected: Set(marked.prefix(2)))
        let host = NSHostingController(rootView: GroupView(model: vm))
        let locale = model.dialect.localeIdentifier
        let base = (document.displayName as NSString).deletingPathExtension
        vm.onResult = { rows, groupTitles in
            let name = String(localized: "\(base) by \(groupTitles)")
            (NSDocumentController.shared as? DocumentController)?.openNewTable(rows: rows, name: name, localeIdentifier: locale)
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: Split into files (2.5)

    @objc func csvSplitIntoFiles(_ sender: Any?) {
        endEditing(commit: true)
        let cols = (0..<model.columnCount).map { (model.sourceColumn($0), model.header($0)) }
        // visible columns with their titles, like other exports
        let snap = TableSnapshot(source: model.source, dialect: model.dialect, columns: model.columns,
                                 headers: model.hasHeaderRow ? (0..<model.columnCount).map(model.header) : nil,
                                 edits: model.edits, rows: nil)
        let vm = SplitFileModel(columns: cols, snapshot: snap, allRows: model.allRowsInOrder, visibleRows: model.visibleRows,
                                base: (document.displayName as NSString).deletingPathExtension, dialect: model.dialect,
                                preferred: selection.cursor.map { model.sourceColumn($0.col) })
        let host = NSHostingController(rootView: SplitFileView(model: vm))
        vm.chooseFolder = { [weak host] done in
            guard let window = host?.view.window else { return }
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = String(localized: "Split")
            panel.message = String(localized: "Choose the folder for the files.")
            panel.beginSheetModal(for: window) { resp in
                if resp == .OK, let url = panel.url { done(url) }
            }
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }
}

// MARK: - Lookup dialog

@MainActor
final class JoinModel: ObservableObject {
    struct Col: Identifiable, Hashable {
        let id: Int
        let title: String
    }

    struct KeyPair: Identifiable {
        let id = UUID()
        var here: Int
        var there: Int
    }

    enum Mode: String, CaseIterable, Identifiable {
        case addColumns, addColumnsKeepMatched, onlyUnmatched
        var id: String { rawValue }
        var title: String {
            switch self {
            case .addColumns: String(localized: "Add columns (keep all rows)")
            case .addColumnsKeepMatched: String(localized: "Add columns, delete rows without match")
            case .onlyUnmatched: String(localized: "Only show rows without match")
            }
        }
    }

    let otherName: String
    let here: [Col]
    let there: [Col]
    let a: TableSnapshot
    let aRows: [Int32]
    let other: OtherTable
    @Published var keys: [KeyPair] { didSet { invalidate() } }
    @Published var take: Set<Int> { didSet { invalidate() } }
    @Published var options = DuplicateOptions() { didSet { invalidate() } }
    @Published var multiple = TableJoin.Multiple.first { didSet { invalidate() } }
    @Published var mode = Mode.addColumns
    @Published private(set) var result: TableJoin.Result?
    @Published private(set) var running = false
    var onApply: ((TableJoin.Result) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?

    init(otherName: String, here: [Col], there: [Col], a: TableSnapshot, aRows: [Int32], other: OtherTable, preferredHere: Int?) {
        self.otherName = otherName
        self.here = here
        self.there = there
        self.a = a
        self.aRows = aRows
        self.other = other
        // first key guess: the cursor's column, else a common title that looks like a key, else the
        // first common title
        let hereTitles = Dictionary(here.map { ($0.title, $0.id) }, uniquingKeysWith: { a, _ in a })
        let common = there.filter { hereTitles[$0.title] != nil }
        var pair: KeyPair?
        if let p = preferredHere, let h = here.first(where: { $0.id == p }), let t = there.first(where: { $0.title == h.title }) {
            pair = KeyPair(here: h.id, there: t.id)
        } else if let g = TableJoin.guessKey(a: a, aRows: aRows, aColumns: here.map { ($0.id, $0.title) },
                                             b: other.snapshot, bRows: other.rows, bColumns: there.map { ($0.id, $0.title) }) {
            pair = KeyPair(here: g.0, there: g.1)
        } else if let t = common.first(where: { ColumnTitleWords.matches($0.title, ColumnTitleWords.key) }) ?? common.first {
            pair = KeyPair(here: hereTitles[t.title]!, there: t.id)
        }
        let first = pair ?? KeyPair(here: preferredHere ?? here.first?.id ?? 0, there: there.first?.id ?? 0)
        keys = [first]
        // take over the columns that don't exist here yet
        take = Set(there.filter { hereTitles[$0.title] == nil && $0.id != first.there }.map(\.id))
    }

    var taken: [Col] { there.filter { take.contains($0.id) } }
    var canRun: Bool { !keys.isEmpty && (mode == .onlyUnmatched || !take.isEmpty) && !running }

    private func invalidate() {
        token?.cancel()
        result = nil
        running = false
    }

    func addKey() {
        keys.append(KeyPair(here: here.first?.id ?? 0, there: there.first?.id ?? 0))
    }

    func run() {
        invalidate()
        let a = self.a, aRows = self.aRows, b = other.snapshot, bRows = other.rows
        let aKeys = keys.map(\.here), bKeys = keys.map(\.there), take = taken.map(\.id)
        let o = options, m = multiple
        let token = CancelToken()
        self.token = token
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = TableJoin.lookup(a: a, aRows: aRows, aKeys: aKeys, b: b, bRows: bRows, bKeys: bKeys, take: take,
                                     options: o, multiple: m, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.running = false
                self.result = r
            }
        }
    }

    func apply() {
        guard let result else { return }
        onApply?(result)
        onClose?()
    }
}

struct JoinView: View {
    @ObservedObject var model: JoinModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("arrow.triangle.merge", String(localized: "Look Up Values"),
                   String(localized: "Pairs rows of this table (\(model.aRows.count.formatted()) rows) with rows of “\(model.otherName)” (\(model.other.rows.count.formatted()) rows) via key columns and takes over values — like VLOOKUP or XLOOKUP in Excel."))
            GroupBox("Key columns") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($model.keys) { $k in
                        HStack {
                            Picker("", selection: $k.here) { ForEach(model.here) { Text($0.title).tag($0.id) } }
                                .labelsHidden().frame(width: 200)
                            Image(systemName: "equal").foregroundStyle(.secondary)
                            Picker("", selection: $k.there) { ForEach(model.there) { Text($0.title).tag($0.id) } }
                                .labelsHidden().frame(width: 200)
                            if model.keys.count > 1 {
                                Button { model.keys.removeAll { $0.id == k.id } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    HStack {
                        Button("Add Key Column") { model.addKey() }.controlSize(.small)
                        Spacer()
                        Picker("Compare:", selection: $model.options.match) {
                            ForEach(DuplicateMatch.ordered, id: \.self) { Text($0.title).tag($0) }
                        }
                        .frame(width: 280)
                    }
                    if model.options.match == .exact {
                        HStack {
                            Toggle("Ignore case", isOn: $model.options.ignoreCase)
                            Toggle("Ignore spaces", isOn: $model.options.trim)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .padding(4)
            }
            if model.mode != .onlyUnmatched {
                GroupBox("Take over from “\(model.otherName)”") {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 4) {
                            ForEach(model.there) { c in
                                Toggle(c.title, isOn: Binding(get: { model.take.contains(c.id) },
                                                              set: { if $0 { model.take.insert(c.id) } else { model.take.remove(c.id) } }))
                                    .toggleStyle(.checkbox).lineLimit(1)
                            }
                        }
                        .padding(4)
                    }
                    .frame(maxHeight: 130)
                    Picker("Several matches:", selection: $model.multiple) {
                        Text("Use the first").tag(TableJoin.Multiple.first)
                        Text("Join all values with “; ”").tag(TableJoin.Multiple.joinAll)
                    }
                    .frame(width: 360)
                }
            }
            Picker("Result:", selection: $model.mode) {
                ForEach(JoinModel.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            if model.running {
                HStack { ProgressView().controlSize(.small); Text("Looking up…").foregroundStyle(.secondary) }
            } else if let r = model.result {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r.matched.formatted()) rows with match, \(r.unmatched.count.formatted()) without.")
                    if r.ambiguous > 0 {
                        Label("\(r.ambiguous.formatted()) rows have several matches.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    if r.emptyKeys > 0 {
                        Text("\(r.emptyKeys.formatted()) rows have an empty key.").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                if model.result == nil {
                    Button("Find Matches") { model.run() }.keyboardShortcut(.defaultAction).disabled(!model.canRun)
                } else {
                    Button("Apply") { model.apply() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 600)
    }
}

// MARK: - Group & aggregate dialog

@MainActor
final class GroupModel: ObservableObject {
    struct Col: Identifiable, Hashable {
        let id: Int
        let title: String
    }

    struct MeasureRow: Identifiable {
        let id = UUID()
        var function: Aggregate.Function
        var column: Int
    }

    let columns: [Col]
    let input: PipelineInput
    let allRows: [Int32]
    let visibleRows: [Int32]?
    @Published var groupBy: Set<Int>
    @Published var measures: [MeasureRow]
    @Published var pivot: Int?
    @Published var onlyVisible = false
    @Published private(set) var running = false
    @Published var error: String?
    var onResult: (([[String]], String) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?

    init(columns: [Col], input: PipelineInput, allRows: [Int32], visibleRows: [Int32]?, preselected: Set<Int>) {
        self.columns = columns
        self.input = input
        self.allRows = allRows
        self.visibleRows = visibleRows
        groupBy = preselected.isEmpty ? Set(columns.prefix(1).map(\.id)) : preselected
        measures = [MeasureRow(function: .count, column: columns.first?.id ?? 0)]
        onlyVisible = visibleRows != nil
    }

    func title(_ c: Int) -> String { columns.first { $0.id == c }?.title ?? SourceTable.columnLetter(c) }

    var canRun: Bool { !groupBy.isEmpty && !measures.isEmpty && !running }

    func run() {
        let group = columns.map(\.id).filter(groupBy.contains)
        let ms = measures.map { Aggregate.Measure($0.function, column: $0.column) }
        let rows = onlyVisible ? (visibleRows ?? allRows) : allRows
        let titles = Dictionary(columns.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let input = self.input, pivot = self.pivot.flatMap { groupBy.contains($0) ? nil : $0 }
        let token = CancelToken()
        self.token = token
        running = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Aggregate.run(input, rows: rows, groupBy: group, measures: ms, pivot: pivot,
                                  titles: { titles[$0] ?? SourceTable.columnLetter($0) }, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.running = false
                self.onResult?(r.rows, group.map { titles[$0] ?? "" }.joined(separator: ", "))
                self.onClose?()
            }
        }
    }

    func close() {
        token?.cancel()
        onClose?()
    }
}

struct GroupView: View {
    @ObservedObject var model: GroupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("square.grid.3x2", String(localized: "Group & Aggregate"),
                   String(localized: "One row per combination of the group columns, with counts, sums and more. The result opens as a new table."))
            GroupBox("Group by") {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 4) {
                        ForEach(model.columns) { c in
                            Toggle(c.title, isOn: Binding(get: { model.groupBy.contains(c.id) },
                                                          set: { if $0 { model.groupBy.insert(c.id) } else { model.groupBy.remove(c.id) } }))
                                .toggleStyle(.checkbox).lineLimit(1)
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: 120)
            }
            GroupBox("Values") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($model.measures) { $m in
                        HStack {
                            Picker("", selection: $m.function) {
                                ForEach(Aggregate.Function.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 220)
                            if m.function.needsColumn {
                                Text("of").foregroundStyle(.secondary)
                                Picker("", selection: $m.column) { ForEach(model.columns) { Text($0.title).tag($0.id) } }
                                    .labelsHidden().frame(width: 200)
                            }
                            Spacer()
                            if model.measures.count > 1 {
                                Button { model.measures.removeAll { $0.id == m.id } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Add Value") {
                        model.measures.append(.init(function: .sum, column: model.columns.last?.id ?? 0))
                    }
                    .controlSize(.small)
                }
                .padding(4)
            }
            Picker("Cross table — columns from:", selection: $model.pivot) {
                Text("None").tag(Int?.none)
                ForEach(model.columns.filter { !model.groupBy.contains($0.id) }) { Text($0.title).tag(Optional($0.id)) }
            }
            .frame(width: 420)
            if model.visibleRows != nil {
                Toggle("Only the visible (filtered) rows", isOn: $model.onlyVisible).toggleStyle(.checkbox)
            }
            if let e = model.error { Label(e, systemImage: "xmark.octagon").foregroundStyle(.red) }
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                Button("Create Table") { model.run() }.keyboardShortcut(.defaultAction).disabled(!model.canRun)
            }
        }
        .padding(16)
        .frame(width: 600)
    }
}

// MARK: - Split into files dialog

@MainActor
final class SplitFileModel: ObservableObject {
    enum Kind: String { case byColumn, everyRows }
    enum Format: String, CaseIterable, Identifiable {
        case csv, csvExcel, tsv, xlsx, ods
        var id: String { rawValue }
        var output: OutputFormat { OutputFormat(rawValue: rawValue)! }
    }

    let columns: [(Int, String)]
    let snapshot: TableSnapshot
    let allRows: [Int32]
    let visibleRows: [Int32]?
    let base: String
    let dialect: Dialect
    @Published var kind = Kind.byColumn { didSet { count() } }
    @Published var column: Int { didSet { count() } }
    @Published var size = 10_000 { didSet { count() } }
    @Published var format = Format.csv
    @Published var onlyVisible: Bool { didSet { count() } }
    @Published var overwrite = false
    @Published private(set) var partCount: Int?
    @Published private(set) var running = false
    @Published var message: String?
    @Published var error: String?
    var chooseFolder: ((@escaping (URL) -> Void) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?
    private var written: URL?

    init(columns: [(Int, String)], snapshot: TableSnapshot, allRows: [Int32], visibleRows: [Int32]?, base: String,
         dialect: Dialect, preferred: Int?) {
        self.columns = columns
        self.snapshot = snapshot
        self.allRows = allRows
        self.visibleRows = visibleRows
        self.base = base
        self.dialect = dialect
        column = preferred ?? columns.first?.0 ?? 0
        onlyVisible = visibleRows != nil
        count()
    }

    var rows: [Int32] { onlyVisible ? (visibleRows ?? allRows) : allRows }
    var mode: FileSplit.Mode { kind == .byColumn ? .byColumn(column) : .everyRows(max(1, size)) }

    private func count() {
        token?.cancel()
        partCount = nil
        error = nil
        let snap = snapshot, rows = self.rows, mode = self.mode, base = self.base
        let token = CancelToken()
        self.token = token
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try FileSplit.parts(snap, rows: rows, mode: mode, base: base) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token else { return }
                switch r {
                case .success(let p): self.partCount = p.count
                case .failure(let e): self.error = e.localizedDescription
                }
            }
        }
    }

    func split() {
        chooseFolder? { [weak self] folder in self?.write(to: folder) }
    }

    private func write(to folder: URL) {
        let snap = snapshot, rows = self.rows, mode = self.mode, base = self.base, fmt = format.output
        let d = fmt.dialect(basedOn: dialect), overwrite = self.overwrite
        let token = CancelToken()
        self.token = token
        running = true
        message = nil
        error = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result {
                try FileSplit.write(snap, parts: try FileSplit.parts(snap, rows: rows, mode: mode, base: base), to: folder,
                                    format: fmt, dialect: d, overwrite: overwrite, cancel: token)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.running = false
                switch r {
                case .success(let urls):
                    self.written = folder
                    self.message = String(localized: "\(urls.count.formatted()) files written to “\(folder.lastPathComponent)”.")
                case .failure(let e as CocoaError) where e.code == .fileWriteFileExists:
                    self.error = String(localized: "Some files already exist in this folder. Allow overwriting or choose another folder.")
                case .failure(let e):
                    self.error = e.localizedDescription
                }
            }
        }
    }

    func reveal() {
        if let written { NSWorkspace.shared.activateFileViewerSelecting([written]) }
    }
}

struct SplitFileView: View {
    @ObservedObject var model: SplitFileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("square.split.2x2", String(localized: "Split into Files"),
                   String(localized: "Writes the table into several files — one per value of a column, or parts with a fixed number of rows."))
            Picker("Split:", selection: $model.kind) {
                Text("One file per value of a column").tag(SplitFileModel.Kind.byColumn)
                Text("Every N rows").tag(SplitFileModel.Kind.everyRows)
            }
            .pickerStyle(.radioGroup)
            if model.kind == .byColumn {
                Picker("Column:", selection: $model.column) {
                    ForEach(model.columns, id: \.0) { Text($0.1).tag($0.0) }
                }
                .frame(width: 360)
            } else {
                HStack {
                    Text("Rows per file:")
                    TextField("", value: $model.size, format: .number).frame(width: 100)
                }
            }
            Picker("Format:", selection: $model.format) {
                ForEach(SplitFileModel.Format.allCases) { Text($0.output.displayName).tag($0) }
            }
            .frame(width: 360)
            if model.visibleRows != nil {
                Toggle("Only the visible (filtered) rows", isOn: $model.onlyVisible).toggleStyle(.checkbox)
            }
            Toggle("Overwrite existing files", isOn: $model.overwrite).toggleStyle(.checkbox)
            Group {
                if let e = model.error {
                    Label(e, systemImage: "xmark.octagon").foregroundStyle(.red)
                } else if let m = model.message {
                    Label(m, systemImage: "checkmark.circle").foregroundStyle(.green)
                } else if let n = model.partCount {
                    Text("\(n.formatted()) files, named like “\(model.base) – …”.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                if model.message != nil { Button("Show in Finder") { model.reveal() } }
                Spacer()
                Button(model.message == nil ? "Cancel" : "Done") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Choose Folder & Split…") { model.split() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.running || model.partCount == nil || model.partCount == 0)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}
