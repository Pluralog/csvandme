import AppKit
import CMCore
import SwiftUI
import UniformTypeIdentifiers

/// Phase 3: check against a table schema, SQL console.
extension GridViewController {
    // MARK: Schema (3.2)

    @objc func csvCheckSchema(_ sender: Any?) {
        endEditing(commit: true)
        let cols = (0..<model.columnCount).map { (title: model.header($0), column: model.sourceColumn($0)) }
        let input = model.pipelineInput()
        let rows = model.allRowsInOrder
        let schema = document.tableSchema ?? SchemaCheck.infer(input, rows: rows, columns: cols)
        let vm = SchemaModel(columns: cols, schema: schema, input: input, rows: rows)
        let host = NSHostingController(rootView: SchemaView(model: vm))
        let model = self.model
        vm.onChange = { [weak self] s in self?.document.tableSchema = s }
        vm.onMark = { [weak self] r in
            guard let self, self.model === model else { return }
            self.issueMarks = r.marks
            let title = String(localized: "Rows with schema violations")
            self.showOnlyRows(Set(r.rows), title: title)
            self.issueSubsetTitle = title
            self.table.reloadData()
        }
        vm.onExportReport = { [weak self, weak host, weak vm] rows in
            guard let self, let window = host?.view.window else { return }
            let snap = TableSnapshot.from(rows: rows, hasHeader: true, dialect: self.model.dialect)
            self.exportSnapshot(snap, suffix: String(localized: "Schema check"), window: window) { vm?.note = $0 }
        }
        vm.onImport = { [weak host] done in
            guard let window = host?.view.window else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            panel.message = String(localized: "Choose a Table Schema (JSON, Frictionless).")
            panel.beginSheetModal(for: window) { resp in
                guard resp == .OK, let url = panel.url else { return }
                done(Result { try TableSchema.decode(try Data(contentsOf: url)) })
            }
        }
        let base = (document.displayName as NSString).deletingPathExtension
        vm.onExport = { [weak host] schema in
            guard let window = host?.view.window else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = base + ".schema.json"
            panel.beginSheetModal(for: window) { resp in
                guard resp == .OK, let url = panel.url else { return }
                try? schema.encoded().write(to: url, options: .atomic)
            }
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: SQL (3.1)

    @objc func csvSQLConsole(_ sender: Any?) {
        endEditing(commit: true)
        // this table as “t” (and by its name), other open documents as t2, t3 … (and by name)
        var tables: [SQLDatabase.Table] = []
        var used = Set<String>()
        func names(_ display: String, _ short: String) -> [String] {
            var n = [short]
            used.insert(short)
            let long = SQLDatabase.tableName((display as NSString).deletingPathExtension)
            if used.insert(long).inserted { n.append(long) }
            return n
        }
        func table(_ m: TableModel, _ display: String, _ short: String) -> SQLDatabase.Table {
            let snap = m.snapshot()
            return SQLDatabase.Table(names: names(display, short), snapshot: snap, titles: snap.columns.map(m.title(forSource:)),
                                     rows: (0..<snap.rowCount).map { Int32(snap.sourceRow($0)) })
        }
        tables.append(table(model, document.displayName ?? "", "t"))
        let others = NSDocumentController.shared.documents.compactMap { $0 as? CSVDocument }.filter { $0 !== document && $0.model != nil }
        for (i, d) in others.enumerated() { tables.append(table(d.model, d.displayName ?? "", "t\(i + 2)")) }

        let vm = SQLConsoleModel(tables: tables, numberFormat: model.dialect,
                                 query: document.lastSQL ?? "SELECT *\nFROM t\nLIMIT 100")
        let host = NSHostingController(rootView: SQLConsoleView(model: vm))
        let model = self.model
        vm.onQueryChange = { [weak self] q in self?.document.lastSQL = q }
        vm.onOpenTable = { url, name in
            (NSDocumentController.shared as? DocumentController)?.openNewTable(textFile: url, name: name)
            try? FileManager.default.removeItem(at: url)
        }
        vm.onShowRows = { [weak self] rows, title in
            guard let self, self.model === model else { return }
            self.showOnlyRows(Set(rows), title: title)
        }
        vm.onHelp = { AppHelpWindow.show(.sql) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }
}

// MARK: - Repair (4.7)

extension GridViewController {
    @objc func csvFixMojibake(_ sender: Any?) {
        repair(expression: "value.fixMojibake()", name: String(localized: "Fix Mojibake"))
    }

    @objc func csvCleanInvisible(_ sender: Any?) {
        repair(expression: "value.cleanInvisible()", name: String(localized: "Remove Invisible Characters"))
    }

    /// A GREL repair over the selected columns (all columns without a selection) — as a recipe
    /// step, so it is repeatable.
    private func repair(expression: String, name: String) {
        endEditing(commit: true)
        // whole selected columns, otherwise all (there is always a cursor cell)
        let whole = selection.coversFullColumns(rowCount: model.rowCount) && !selection.columnSet.isEmpty
        let vcs = whole ? selection.columnSet.filter { $0 < model.columnCount }.sorted() : Array(0..<model.columnCount)
        // all columns as “[]” so the recipe step fits files with other columns
        let step = Step.transform(.init(columns: whole ? vcs.map(model.header) : [], expression: expression))
        document.applySteps([step], actionName: name) { [weak self] err, _ in
            if let err, let window = self?.view.window { NSAlert(error: err).beginSheetModal(for: window) }
        }
    }

    @objc func csvShowInvisible(_ sender: Any?) {
        showsInvisible.toggle()
        table.reloadData()
    }
}

// MARK: - Schema dialog

@MainActor
final class SchemaModel: ObservableObject {
    struct Row: Identifiable {
        var id: String { field.name }
        var field: TableSchema.Field
        var enabled: Bool
        let column: Int?
    }

    let columns: [(title: String, column: Int)]
    let input: PipelineInput
    let rows: [Int32]
    @Published var fields: [Row] { didSet { changed() } }
    @Published var primaryKey: [String] { didSet { changed() } }
    @Published private(set) var result: SchemaCheck.Result?
    @Published private(set) var running = false
    @Published var error: String?
    @Published var note: String?
    var onChange: ((TableSchema) -> Void)?
    var onMark: ((SchemaCheck.Result) -> Void)?
    var onExportReport: (([[String]]) -> Void)?
    var onImport: ((@escaping (Swift.Result<TableSchema, Error>) -> Void) -> Void)?
    var onExport: ((TableSchema) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?
    /// Missing-value markers of an imported schema (kept for export/check).
    private var missingValues: [String]?

    init(columns: [(title: String, column: Int)], schema: TableSchema, input: PipelineInput, rows: [Int32]) {
        self.columns = columns
        self.input = input
        self.rows = rows
        fields = []
        primaryKey = schema.primaryKey ?? []
        adopt(schema)
    }

    /// Fields in table order; schema fields without a column at the end (reported as missing).
    private func adopt(_ s: TableSchema) {
        missingValues = s.missingValues
        let byName = Dictionary(s.fields.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var rows = columns.map { c in
            Row(field: byName[c.title] ?? TableSchema.Field(name: c.title, type: .any), enabled: byName[c.title] != nil, column: c.column)
        }
        let titles = Set(columns.map(\.title))
        rows += s.fields.filter { !titles.contains($0.name) }.map { Row(field: $0, enabled: true, column: nil) }
        fields = rows
        primaryKey = s.primaryKey ?? []
        result = nil
    }

    var schema: TableSchema {
        var s = TableSchema(fields: fields.filter(\.enabled).map(\.field), primaryKey: primaryKey.isEmpty ? nil : primaryKey)
        s.missingValues = missingValues
        return s
    }

    private func changed() {
        result = nil
        onChange?(schema)
    }

    func infer() {
        adopt(SchemaCheck.infer(input, rows: rows, columns: columns))
    }

    func importSchema() {
        onImport? { [weak self] r in
            switch r {
            case .success(let s): self?.adopt(s); self?.error = nil
            case .failure(let e): self?.error = e.localizedDescription
            }
        }
    }

    func check() {
        let s = schema, input = self.input, rows = self.rows
        let cols = Dictionary(columns.map { ($0.title, $0.column) }, uniquingKeysWith: { a, _ in a })
        let token = CancelToken()
        self.token = token
        running = true
        error = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Swift.Result { try SchemaCheck.run(s, input: input, rows: rows, columns: cols, cancel: token) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token else { return }
                self.running = false
                switch r {
                case .success(let res): self.result = res
                case .failure(let e): self.error = e.localizedDescription
                }
            }
        }
    }

    func exportReport() {
        guard let r = result else { return }
        onExportReport?(SchemaCheck.report(r, input: input, rows: rows))
    }

    func mark() {
        guard let r = result else { return }
        onMark?(r)
        onClose?()
    }
}

struct SchemaView: View {
    @ObservedObject var model: SchemaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("checklist", String(localized: "Check Against Schema"),
                   String(localized: "Type and rules per column — compatible with Frictionless Table Schema. Suggested from the data; adjust, then check."))
            HStack {
                Button("Suggest from Data") { model.infer() }
                Button("Import Schema…") { model.importSchema() }
                Button("Export Schema…") { model.onExport?(model.schema) }
                Spacer()
                Picker("Primary key:", selection: Binding(get: { model.primaryKey.count == 1 ? model.primaryKey[0] : (model.primaryKey.isEmpty ? "" : "*") },
                                                          set: { model.primaryKey = $0.isEmpty ? [] : $0 == "*" ? model.primaryKey : [$0] })) {
                    Text("None").tag("")
                    if model.primaryKey.count > 1 { Text(model.primaryKey.joined(separator: " + ")).tag("*") }
                    ForEach(model.columns, id: \.column) { Text($0.title).tag($0.title) }
                }
                .frame(width: 260)
            }
            .controlSize(.small)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        Text("Column").font(.caption.bold())
                        Text("Type").font(.caption.bold())
                        Text("Format").font(.caption.bold())
                        Text("Required").font(.caption.bold())
                        Text("Unique").font(.caption.bold())
                        Text("Rules").font(.caption.bold())
                        Text("Result").font(.caption.bold())
                    }
                    ForEach($model.fields) { $row in
                        GridRow {
                            Toggle(isOn: $row.enabled) {
                                Text(row.field.name).lineLimit(1).foregroundStyle(row.column == nil ? .red : .primary)
                            }
                            .toggleStyle(.checkbox)
                            .frame(width: 170, alignment: .leading)
                            .help(row.column == nil ? String(localized: "This column does not exist in the table.") : "")
                            Picker("", selection: $row.field.type) {
                                ForEach(TableSchema.FieldType.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 130)
                            formatControl($row.field).frame(width: 130)
                            Toggle("", isOn: constraint($row.field, \.required)).labelsHidden().toggleStyle(.checkbox)
                            Toggle("", isOn: constraint($row.field, \.unique)).labelsHidden().toggleStyle(.checkbox)
                            RulesButton(field: $row.field)
                            resultText(row)
                        }
                    }
                }
                .padding(6)
            }
            .frame(height: 300)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))

            if let e = model.error { Label(e, systemImage: "xmark.octagon").foregroundStyle(.red) }
            if let r = model.result {
                if r.total == 0 && r.missingColumns.isEmpty {
                    Label("All checked values follow the schema.", systemImage: "checkmark.seal").foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(r.total.formatted()) violations in \(r.rows.count.formatted()) rows.").bold()
                        if !r.missingColumns.isEmpty {
                            Text("Missing columns: \(r.missingColumns.joined(separator: ", "))").foregroundStyle(.red)
                        }
                    }
                }
            }
            if let n = model.note { Label(n, systemImage: "checkmark.circle").foregroundStyle(.secondary) }
            HStack {
                if let r = model.result, r.total > 0 { Button("Export Report…") { model.exportReport() } }
                if model.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close") { model.onClose?() }.keyboardShortcut(.cancelAction)
                if let r = model.result, r.total > 0 {
                    Button("Mark Violations") { model.mark() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Check") { model.check() }.keyboardShortcut(.defaultAction).disabled(model.running)
                }
            }
        }
        .padding(16)
        .frame(width: 900)
    }

    private func constraint(_ f: Binding<TableSchema.Field>, _ key: WritableKeyPath<TableSchema.Constraints, Bool?>) -> Binding<Bool> {
        Binding(get: { f.wrappedValue.constraints?[keyPath: key] ?? false },
                set: { v in
                    var c = f.wrappedValue.constraints ?? TableSchema.Constraints()
                    c[keyPath: key] = v ? true : nil
                    f.wrappedValue.constraints = c.isEmpty ? nil : c
                })
    }

    @ViewBuilder private func formatControl(_ f: Binding<TableSchema.Field>) -> some View {
        switch f.wrappedValue.type {
        case .string:
            Picker("", selection: Binding(get: { f.wrappedValue.format ?? "" }, set: { f.wrappedValue.format = $0.isEmpty ? nil : $0 })) {
                Text("Any text").tag("")
                Text("Email").tag("email")
                Text("URL").tag("uri")
                Text("UUID").tag("uuid")
            }
            .labelsHidden()
        case .date, .datetime, .time:
            TextField("", text: Binding(get: { f.wrappedValue.format ?? "" }, set: { f.wrappedValue.format = $0.isEmpty ? nil : $0 }),
                      prompt: Text(verbatim: "ISO · any · %d.%m.%Y"))
                .help(String(localized: "Empty = ISO (2024-12-31). “any” = every date format the app reads. Or a pattern like %d.%m.%Y."))
        default:
            Text("–").foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private func resultText(_ row: SchemaModel.Row) -> some View {
        if let r = model.result, let f = r.fields.first(where: { $0.field == row.field.name }) {
            if f.column == nil {
                Text("missing").foregroundStyle(.red)
            } else if f.total == 0 {
                Image(systemName: "checkmark").foregroundStyle(.green)
            } else {
                let kinds = f.counts.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.title): \($0.value.formatted())" }
                Text("\(f.total.formatted())").foregroundStyle(.orange).bold()
                    .help(kinds.joined(separator: "\n") + (f.examples.isEmpty ? "" : "\n" + String(localized: "e.g. ") + f.examples.joined(separator: ", ")))
            }
        } else {
            Text("")
        }
    }
}

/// Popover with the less common rules of a field.
struct RulesButton: View {
    @Binding var field: TableSchema.Field
    @State private var shown = false

    private var count: Int {
        let c = field.constraints
        return [c?.pattern != nil, c?.enumValues != nil, c?.minimum != nil, c?.maximum != nil,
                c?.minLength != nil, c?.maxLength != nil].filter { $0 }.count
    }

    private func set(_ body: (inout TableSchema.Constraints) -> Void) {
        var c = field.constraints ?? TableSchema.Constraints()
        body(&c)
        field.constraints = c.isEmpty ? nil : c
    }

    var body: some View {
        Button(count == 0 ? String(localized: "Add…") : String(localized: "\(count) rules")) { shown = true }
            .controlSize(.small)
            .popover(isPresented: $shown, arrowEdge: .trailing) {
                Form {
                    TextField("Pattern (regex)", text: Binding(get: { field.constraints?.pattern ?? "" },
                                                               set: { v in set { $0.pattern = v.isEmpty ? nil : v } }))
                    TextField("Allowed values (one per line)", text: Binding(
                        get: { field.constraints?.enumValues?.joined(separator: "\n") ?? "" },
                        set: { v in set { $0.enumValues = v.isEmpty ? nil : v.components(separatedBy: "\n") } }), axis: .vertical)
                        .lineLimit(2...6)
                    TextField("Minimum", value: Binding(get: { field.constraints?.minimum }, set: { v in set { $0.minimum = v } }), format: .number)
                    TextField("Maximum", value: Binding(get: { field.constraints?.maximum }, set: { v in set { $0.maximum = v } }), format: .number)
                    TextField("Minimum length", value: Binding(get: { field.constraints?.minLength }, set: { v in set { $0.minLength = v } }), format: .number)
                    TextField("Maximum length", value: Binding(get: { field.constraints?.maxLength }, set: { v in set { $0.maxLength = v } }), format: .number)
                }
                .formStyle(.grouped)
                .frame(width: 360)
            }
    }
}

// MARK: - SQL console

@MainActor
final class SQLConsoleModel: ObservableObject {
    let tables: [SQLDatabase.Table]
    @Published var query: String { didSet { onQueryChange?(query) } }
    @Published private(set) var result: SQLDatabase.Result?
    @Published private(set) var running = false
    @Published private(set) var seconds: Double?
    @Published var error: String?
    var onQueryChange: ((String) -> Void)?
    var onOpenTable: ((URL, String) -> Void)?
    var onShowRows: (([Int32], String) -> Void)?
    var onHelp: (() -> Void)?
    var onClose: (() -> Void)?
    /// SQLite connection, used only on `queue`.
    private final class Box: @unchecked Sendable { var db: SQLDatabase? }
    private let box = Box()
    /// The same connection for `stop()` (sqlite3_interrupt may be called from any thread).
    private var active: SQLDatabase?
    private let queue = DispatchQueue(label: "csvandme.sql")
    private let numberFormat: Dialect

    init(tables: [SQLDatabase.Table], numberFormat: Dialect, query: String) {
        self.tables = tables
        self.numberFormat = numberFormat
        self.query = query
    }

    /// The first column is `rowid` of this table (`t`): the rows can be shown in the table.
    var canShowRows: Bool { result?.columns.first?.lowercased() == "rowid" }

    private func withDB(_ body: @escaping (SQLDatabase) throws -> Void, done: @escaping (Error?) -> Void) {
        let tables = self.tables, nf = numberFormat, box = self.box
        queue.async {
            var failure: Error?
            do {
                if box.db == nil {
                    let db = try SQLDatabase(tables: tables, numberFormat: nf)
                    box.db = db
                    DispatchQueue.main.async { [weak self] in self?.active = db }
                }
                try body(box.db!)
            } catch {
                failure = error
            }
            DispatchQueue.main.async { done(failure) }
        }
    }

    func run() {
        let sql = query
        running = true
        error = nil
        let start = Date()
        var res: SQLDatabase.Result?
        withDB({ res = try $0.query(sql, limit: 500) }, done: { [weak self] e in
            guard let self else { return }
            self.running = false
            self.seconds = Date().timeIntervalSince(start)
            if let e { self.error = e.localizedDescription; self.result = nil } else { self.result = res }
        })
    }

    func stop() { active?.interrupt() }

    func openAsTable() {
        let sql = query
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
        running = true
        withDB({ _ = try $0.export(sql, to: url) }, done: { [weak self] e in
            guard let self else { return }
            self.running = false
            if let e { self.error = e.localizedDescription; return }
            self.onOpenTable?(url, String(localized: "Query result"))
        })
    }

    func showRows() {
        let sql = query
        var ids: [Int32] = []
        running = true
        withDB({ ids = try $0.rowids(sql) }, done: { [weak self] e in
            guard let self else { return }
            self.running = false
            if let e { self.error = e.localizedDescription; return }
            let short = sql.replacingOccurrences(of: "\n", with: " ")
            self.onShowRows?(ids, "SQL: " + (short.count > 60 ? String(short.prefix(60)) + "…" : short))
            self.onClose?()
        })
    }

    func insert(_ s: String) {
        query += (query.last.map { $0.isWhitespace || $0 == "(" } ?? true ? "" : " ") + s
    }
}

struct SQLConsoleView: View {
    @ObservedObject var model: SQLConsoleModel
    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("cylinder.split.1x2", String(localized: "SQL"),
                   String(localized: "Query this table (“t”) and the other open tables with SQL (SQLite). Empty cells are NULL; rowid is the row in the table."))
            HStack(alignment: .top, spacing: 10) {
                List {
                    ForEach(Array(model.tables.enumerated()), id: \.offset) { _, t in
                        Section {
                            ForEach(t.columnNames, id: \.self) { c in
                                Button(c) { model.insert(SQLDatabase.quote(c)) }.buttonStyle(.plain).lineLimit(1)
                            }
                        } header: {
                            Button(t.names.joined(separator: " · ")) { model.insert(t.names[0]) }.buttonStyle(.plain).bold()
                        }
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 200, height: 220)
                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $model.query)
                        .font(.system(.body, design: .monospaced))
                        .focused($editorFocused)
                        // the text view would swallow Escape otherwise
                        .onExitCommand { model.onClose?() }
                        .onAppear {
                            // in a sheet the window isn't key yet during onAppear
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { editorFocused = true }
                        }
                        .frame(height: 190)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
                    HStack {
                        Button("Run") { model.run() }.keyboardShortcut(.return, modifiers: .command).disabled(model.running)
                        if model.running {
                            ProgressView().controlSize(.small)
                            Button("Stop") { model.stop() }
                        }
                        if let s = model.seconds, let r = model.result, !model.running {
                            Text(r.truncated ? String(localized: "First \(r.rows.count.formatted()) rows · \(s.formatted(.number.precision(.fractionLength(2)))) s")
                                 : String(localized: "\(r.rows.count.formatted()) rows · \(s.formatted(.number.precision(.fractionLength(2)))) s"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("SQL Help") { model.onHelp?() }.controlSize(.small)
                    }
                }
            }
            if let e = model.error {
                Label(e, systemImage: "xmark.octagon").foregroundStyle(.red).textSelection(.enabled)
            }
            resultGrid
            HStack {
                Button("Open as New Table") { model.openAsTable() }.disabled(model.result == nil || model.running)
                Button("Show Rows in Table") { model.showRows() }
                    .disabled(!model.canShowRows || model.running)
                    .help(String(localized: "Needs rowid as the first column, e.g. SELECT rowid FROM t WHERE …"))
                Spacer()
                Button("Close") { model.onClose?() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 900)
    }

    private var resultGrid: some View {
        ScrollView([.horizontal, .vertical]) {
            if let r = model.result {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(Array(r.rows.enumerated()), id: \.offset) { i, row in
                            HStack(spacing: 0) {
                                ForEach(Array(row.enumerated()), id: \.offset) { _, v in
                                    Text(v).lineLimit(1).frame(width: 140, alignment: .leading).padding(.horizontal, 4)
                                }
                            }
                            .padding(.vertical, 2)
                            .background(i % 2 == 1 ? Color(nsColor: .alternatingContentBackgroundColors[1]) : .clear)
                        }
                    } header: {
                        HStack(spacing: 0) {
                            ForEach(Array(r.columns.enumerated()), id: \.offset) { _, c in
                                Text(c).bold().lineLimit(1).frame(width: 140, alignment: .leading).padding(.horizontal, 4)
                            }
                        }
                        .padding(.vertical, 3)
                        .background(Color(nsColor: .windowBackgroundColor))
                    }
                }
                .font(.system(.callout))
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .defaultScrollAnchor(.topLeading)
        .frame(height: 260)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
    }
}
