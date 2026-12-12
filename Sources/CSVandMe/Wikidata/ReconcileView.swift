import CMCore
import CMWikidata
import SwiftUI

/// “Wikidata ▸ Reconcile Column…” — new column, or in a Wikidata column fetch the missing cells.
@MainActor
final class ReconcileModel: ObservableObject {
    struct Column: Identifiable, Hashable {
        let id: Int      // Quellspalte
        let title: String
    }

    /// Condition: property = value from a column or a fixed value (e.g. P17 = Q183).
    struct Hint: Identifiable {
        let id = UUID()
        /// nil = fixed value
        var column: Int?
        var constant = ""
        /// Label of the item picked via search (constant is then its QID).
        var constantLabel: String?
        var property: WDEntityRef? { didSet { if property?.id != oldValue?.id { datatype = nil } } }
        /// Datatype of the property (loaded after picking it); item properties get a search field.
        var datatype: String?

        /// Fixed value is searched in Wikidata (item properties, or while the datatype is unknown).
        var searchesItems: Bool { datatype == nil || datatype == "wikibase-item" }
    }

    /// One row: query (text of the cell) and its parts.
    struct RowJob {
        let row: Int32
        let query: String
        let parts: [ReconQuery]
    }

    let title: String
    let viewCol: Int
    let sourceCol: Int
    let columns: [Column]
    let snapshot: TableSnapshot
    let rows: [Int32]
    /// The column already is a Wikidata column → only fetch the missing ones.
    let resume: Bool

    @Published var type: WDEntityRef?
    @Published private(set) var suggestedTypes: [WDEntityRef] = []
    @Published var hints: [Hint] = []
    @Published var splitParts = false { didSet { recount() } }
    @Published var separator = ";" { didSet { if splitParts { recount() } } }
    @Published var autoMatch: AutoMatch = .service
    @Published var requeryNone = false { didSet { recount() } }

    @Published private(set) var preview: [(query: String, candidates: [ReconCandidate])] = []
    @Published private(set) var previewLoading = false
    @Published private(set) var previewError: String?

    @Published private(set) var distinctCount: Int?
    @Published private(set) var rowCount = 0
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var failedBatches = 0
    @Published private(set) var cancelled = false
    @Published private(set) var lastError: String?

    var onApplyColumn: ((ColumnBuild) -> Void)?
    var onApplyCells: (([(row: Int, col: Int, value: String?)], String) -> Void)?
    var onClose: (() -> Void)?

    private var task: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var countToken: CancelToken?
    /// Results of this session (preview + run) — in memory only.
    private var cache: [ReconQuery: [ReconCandidate]] = [:]
    private var jobs: [RowJob] = []

    init(title: String, viewCol: Int, sourceCol: Int, columns: [Column], snapshot: TableSnapshot, rows: [Int32], resume: Bool) {
        self.title = title
        self.viewCol = viewCol
        self.sourceCol = sourceCol
        self.columns = columns
        self.snapshot = snapshot
        self.rows = rows
        self.resume = resume
        // Trenner erraten
        let sample = rows.prefix(200).map { snapshot.value(Int($0), sourceCol) }
        if !resume, sample.filter({ $0.contains(";") }).count > 3 { separator = ";" }
        recount()
    }

    var columnTitle: String { "\(title) (Wikidata)" }

    // MARK: Anfragen bauen

    private struct Settings {
        let type: String?
        let hints: [(column: Int?, constant: String, pid: String)]
        let split: String?
        let resume: Bool
        let requeryNone: Bool
    }

    private var settings: Settings {
        Settings(type: type?.id,
                 hints: hints.compactMap { h in
                     guard let p = h.property else { return nil }
                     if h.column == nil && h.constant.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
                     return (h.column, h.constant.trimmingCharacters(in: .whitespaces), p.id)
                 },
                 split: splitParts && !separator.isEmpty ? separator : nil,
                 resume: resume, requeryNone: requeryNone)
    }

    nonisolated private static func buildJobs(snapshot: TableSnapshot, rows: [Int32], column: Int, settings s: Settings,
                                              cancel: CancelToken?) -> [RowJob]? {
        var out: [RowJob] = []
        out.reserveCapacity(rows.count)
        for (i, r) in rows.enumerated() {
            if i & 0xFFF == 0 && cancel?.isCancelled == true { return nil }
            let raw = snapshot.value(Int(r), column)
            var query: String
            if s.resume {
                guard let cell = WDCell.parse(raw), let q = cell.query else { continue }
                guard cell.status == .pending || (s.requeryNone && cell.status == .none) else { continue }
                query = q
            } else {
                query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if WDCell.isCell(raw) { query = CellDisplay.text(raw) }
            }
            if query.isEmpty { continue }
            let props: [ReconProperty] = s.hints.compactMap { h in
                let (col, constant, pid) = h
                guard let col else { return ReconProperty(pid: pid, value: constant) }
                let v = snapshot.value(Int(r), col)
                let value: String
                if let c = WDCell.parse(v) { value = c.ids.first ?? c.displayText } else { value = v.trimmingCharacters(in: .whitespaces) }
                return value.isEmpty ? nil : ReconProperty(pid: pid, value: value)
            }
            let texts = s.split.map { sep in
                query.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } ?? [query]
            let parts = texts.map { ReconQuery(query: $0, type: s.type, properties: props) }
            if !parts.isEmpty { out.append(RowJob(row: r, query: query, parts: parts)) }
        }
        return out
    }

    /// Number of rows and distinct queries (for the privacy notice).
    func recount() {
        countToken?.cancel()
        let token = CancelToken()
        countToken = token
        distinctCount = nil
        let snap = snapshot, rows = self.rows, col = sourceCol, s = settings
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let jobs = Self.buildJobs(snapshot: snap, rows: rows, column: col, settings: s, cancel: token) else { return }
            var texts = Set<String>()
            for j in jobs { for p in j.parts { texts.insert(p.query) } }
            let n = texts.count, rc = jobs.count
            DispatchQueue.main.async { [weak self] in
                guard let self, self.countToken === token else { return }
                self.distinctCount = n
                self.rowCount = rc
            }
        }
    }

    var privacyNote: String {
        let cols = [title] + hints.compactMap { h in h.property == nil || h.column == nil ? nil : columns.first { $0.id == h.column }?.title }
        let what = cols.count == 1 ? String(localized: "the column “\(title)”") : String(localized: "the columns ") + cols.map { "“\($0)”" }.joined(separator: ", ")
        let n = distinctCount.map { String(localized: "\($0.formatted()) different values") } ?? String(localized: "The values")
        return String(localized: "\(n) of \(what) are sent to \(WikidataPrefs.serviceHost) (Wikidata reconciliation service, as in OpenRefine). Nothing of it is cached on the Mac.")
    }

    // MARK: Vorschau

    func loadPreview() {
        previewTask?.cancel()
        previewError = nil
        previewLoading = true
        let snap = snapshot, rows = Array(self.rows.prefix(2000)), col = sourceCol, s = settings
        let service = WikidataPrefs.service
        previewTask = Task { [weak self] in
            let jobs = await Task.detached { Self.buildJobs(snapshot: snap, rows: rows, column: col, settings: s, cancel: nil) ?? [] }.value
            var seen = Set<String>()
            var queries: [ReconQuery] = []
            for j in jobs {
                for p in j.parts where seen.insert(p.query).inserted {
                    queries.append(p)
                    if queries.count == 8 { break }
                }
                if queries.count == 8 { break }
            }
            do {
                let res = try await service.reconcile(queries)
                guard let self, !Task.isCancelled else { return }
                for (q, r) in zip(queries, res) { self.cache[q] = r }
                self.preview = zip(queries, res).map { ($0.query, $1) }
                self.suggestTypes(from: res)
                self.previewLoading = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.previewError = error.localizedDescription
                self.previewLoading = false
            }
        }
    }

    /// Most frequent types of the best candidates (as in OpenRefine).
    private func suggestTypes(from res: [[ReconCandidate]]) {
        guard type == nil || suggestedTypes.isEmpty else { return }
        var count: [WDEntityRef: Int] = [:]
        for r in res {
            for t in r.first?.types ?? [] { count[t, default: 0] += 1 }
        }
        suggestedTypes = count.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key.name < $1.key.name) }
            .prefix(6).map(\.key)
    }

    func autoMatchPreview(_ c: [ReconCandidate]) -> Bool { autoMatch.accepts(c) }

    /// Loads the datatype of a condition's property (disk-cached), so fixed values of item
    /// properties can be searched in Wikidata.
    func loadDatatype(hint id: UUID) {
        guard let pid = hints.first(where: { $0.id == id })?.property?.id else { return }
        Task { [weak self] in
            guard let t = try? await WikidataAPI.datatypes([pid])[pid] else { return }
            guard let self, let i = self.hints.firstIndex(where: { $0.id == id }), self.hints[i].property?.id == pid else { return }
            self.hints[i].datatype = t
        }
    }

    // MARK: Lauf

    var canStart: Bool { !running && (distinctCount ?? 0) > 0 }

    func start() {
        guard canStart else { return }
        running = true
        cancelled = false
        failedBatches = 0
        lastError = nil
        done = 0
        let snap = snapshot, rows = self.rows, col = sourceCol, s = settings
        let service = WikidataPrefs.service
        let parallel = WikidataPrefs.parallel
        let known = cache
        let ui = WeakRef(self)
        task = Task { [weak self] in
            let jobs = await Task.detached { Self.buildJobs(snapshot: snap, rows: rows, column: col, settings: s, cancel: nil) ?? [] }.value
            var queries: [ReconQuery] = []
            var seen = Set<ReconQuery>()
            for j in jobs { for p in j.parts where known[p] == nil && seen.insert(p).inserted { queries.append(p) } }
            guard let self else { return }
            self.jobs = jobs
            self.total = queries.count
            let results = LockedBox(known)
            let counter = LockedBox((done: 0, failed: 0, error: String?.none))
            do {
                try await Reconciler.run(queries, service: service, parallel: parallel) { batch, res, err in
                    if let res { results.with { r in for (q, c) in zip(batch, res) { r[q] = c } } }
                    let snap = counter.with { c -> (Int, Int, String?) in
                        c.done += batch.count
                        if let err { c.failed += 1; c.error = err.localizedDescription }
                        return (c.done, c.failed, c.error)
                    }
                    Task { @MainActor in
                        ui.value?.done = snap.0
                        ui.value?.failedBatches = snap.1
                        ui.value?.lastError = snap.2
                    }
                }
                self.cache = results.with { $0 }
                self.running = false
                self.finish()
            } catch {
                // cancelled: keep the results so far, ask in the dialog
                self.cache = results.with { $0 }
                self.running = false
                self.cancelled = true
            }
        }
    }

    func cancel() { task?.cancel() }

    /// After cancelling: keep what we have (the rest “not queried”, can be continued later).
    func applyPartial() { finish() }

    private func finish() {
        let mode = autoMatch
        let cache = self.cache
        var cellOf: [Int32: String] = [:]
        for j in jobs {
            let parts = j.parts.map { cache[$0] }
            cellOf[j.row] = Reconciler.cell(query: j.query, parts: parts, autoMatch: mode).encoded()
        }
        if resume {
            let changes = cellOf.map { (row: Int($0.key), col: sourceCol, value: Optional($0.value)) }
            onApplyCells?(changes, String(localized: "Continue Wikidata Reconciliation"))
        } else {
            let values = rows.map { [cellOf[$0] ?? ""] }
            onApplyColumn?(ColumnBuild(afterViewCol: viewCol, titles: [columnTitle], rows: rows, values: values,
                                       removeSourceColumns: [], actionName: String(localized: "Reconcile with Wikidata")))
        }
        onClose?()
    }

    func close() {
        task?.cancel()
        previewTask?.cancel()
        countToken?.cancel()
        onClose?()
    }

    var statusText: String {
        var t = String(localized: "\(done.formatted()) of \(total.formatted())")
        if failedBatches > 0 { t += String(localized: " · \(failedBatches) errors") }
        return t
    }
}

struct ReconcileView: View {
    @ObservedObject var model: ReconcileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("globe", model.resume ? String(localized: "Continue Wikidata reconciliation") : String(localized: "Reconcile with Wikidata"),
                   model.resume ? String(localized: "Query unqueried cells in “\(model.title)” again")
                                : String(localized: "“\(model.title)” → new column “\(model.columnTitle)”"))
                .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StepSection(1, String(localized: "What are you looking for?"), String(localized: "A type narrows the search (optional).")) { typeStep }
                    StepSection(2, String(localized: "Conditions"), String(localized: "Values the item should have — from a column or fixed, e.g. country (P17) = Q183.")) { hintStep }
                    StepSection(3, String(localized: "Options"), nil) { optionStep }
                    StepSection(4, String(localized: "Preview"), nil) { previewBox }
                }
                .padding(.trailing, 6)
            }
            .frame(maxHeight: 540)

            Divider().padding(.vertical, 10)
            footer
        }
        .padding(18)
        .frame(width: 720)
    }

    // MARK: Schritte

    private var typeStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Type").frame(width: 70, alignment: .leading).foregroundStyle(.secondary)
                if let t = model.type {
                    EntityChip(ref: t) { model.type = nil }
                } else {
                    Text("no type").foregroundStyle(.tertiary)
                }
                Spacer()
            }
            if !model.suggestedTypes.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("Suggestions").frame(width: 70, alignment: .leading).foregroundStyle(.secondary).font(.caption)
                    FlowRow(model.suggestedTypes.filter { $0.id != model.type?.id }) { t in
                        Button(t.display) { model.type = t }.controlSize(.small)
                    }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Text("Search").frame(width: 70, alignment: .leading).foregroundStyle(.secondary).padding(.top, 4)
                EntitySearchField(kind: .type, placeholder: String(localized: "e.g. city, human, organization …")) { model.type = $0 }
            }
        }
    }

    private var hintStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.hints.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Text("Property").font(.caption).foregroundStyle(.secondary)
                        Text("")
                        Text("Value").font(.caption).foregroundStyle(.secondary)
                        Text("")
                    }
                    ForEach($model.hints) { $h in
                        GridRow(alignment: .top) {
                            Group {
                                if let p = h.property {
                                    EntityChip(ref: p) { h.property = nil }
                                } else {
                                    EntitySearchField(kind: .property, placeholder: String(localized: "Search property")) { h.property = $0 }
                                }
                            }
                            .frame(width: 220, alignment: .leading)
                            Text("=").foregroundStyle(.secondary).padding(.top, 4)
                            HStack {
                                Picker("", selection: $h.column) {
                                    Text("Fixed value").tag(Int?.none)
                                    Divider()
                                    ForEach(model.columns) { Text("Column “\($0.title)”").tag(Int?.some($0.id)) }
                                }
                                .labelsHidden()
                                .frame(width: 150)
                                if h.column == nil { constantField($h) }
                            }
                            Button { model.hints.removeAll { $0.id == h.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain).padding(.top, 4)
                        }
                        .task(id: h.property?.id) { if h.property != nil && h.datatype == nil { model.loadDatatype(hint: h.id) } }
                    }
                }
            }
            Button {
                model.hints.append(.init(column: model.columns.first?.id))
            } label: { Label("Add Condition", systemImage: "plus") }
                .controlSize(.small)
        }
    }

    /// Fixed value of a condition: for item properties a Wikidata search (picked item → QID chip),
    /// free text and typed QIDs are kept as they are.
    @ViewBuilder
    private func constantField(_ h: Binding<ReconcileModel.Hint>) -> some View {
        let hint = h.wrappedValue
        if let label = hint.constantLabel, WDIDs.isItemID(hint.constant) {
            EntityChip(ref: WDEntityRef(id: hint.constant, name: label)) {
                h.wrappedValue.constant = ""
                h.wrappedValue.constantLabel = nil
            }
            .frame(width: 210, alignment: .leading)
            .padding(.top, 2)
        } else if hint.searchesItems {
            EntitySearchField(kind: .entity, placeholder: String(localized: "Search item or QID, e.g. Germany"),
                              initialText: hint.constant,
                              onTextChange: { t in
                                  h.wrappedValue.constant = t
                                  h.wrappedValue.constantLabel = nil
                              }) { r in
                h.wrappedValue.constant = r.id
                h.wrappedValue.constantLabel = r.name
            }
            .frame(width: 210)
            .id(hint.property?.id)
        } else {
            TextField("Text, number, date …", text: h.constant).frame(width: 210)
        }
    }

    private var optionStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.resume {
                Toggle("Query cells without match again too", isOn: $model.requeryNone)
            } else {
                HStack {
                    Toggle("Several values per cell, separated by", isOn: $model.splitParts)
                    TextField("", text: $model.separator).frame(width: 40).disabled(!model.splitParts)
                }
            }
            HStack {
                Text("Confirm automatically")
                Picker("", selection: $model.autoMatch) {
                    ForEach(AutoMatch.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 320)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model.privacyNote, systemImage: "hand.raised")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.running {
                WDProgressRow(text: model.statusText,
                              fraction: model.total > 0 ? Double(model.done) / Double(model.total) : nil,
                              cancel: model.cancel)
            }
            if let e = model.lastError {
                Text("Last error: \(e)").font(.caption).foregroundStyle(.red)
            }
            if model.cancelled {
                HStack {
                    Text("Cancelled after \(model.done.formatted()) of \(model.total.formatted()) requests.")
                    Spacer()
                    Button("Discard") { model.close() }
                    Button("Keep Results So Far") { model.applyPartial() }.keyboardShortcut(.defaultAction)
                }
            } else {
                HStack {
                    if let n = model.distinctCount {
                        Text("\(model.rowCount.formatted()) rows · \(n.formatted()) different values")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                    Button(model.resume ? "Continue" : "Reconcile") { model.start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canStart)
                }
            }
        }
    }

    private var previewBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.preview.isEmpty ? "Queries the first 8 different values and suggests matching types."
                                           : "First \(model.preview.count) values with the best candidate")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.previewLoading { ProgressView().controlSize(.small) }
                Button(model.preview.isEmpty ? "Load Preview" : "Refresh") { model.loadPreview() }
                    .controlSize(.small)
                    .disabled(model.previewLoading || model.running)
            }
            if let e = model.previewError {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            if !model.preview.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Value").font(.caption.bold())
                        Text("").font(.caption)
                        Text("Best candidate").font(.caption.bold())
                        Text("Score").font(.caption.bold())
                    }
                    .foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(Array(model.preview.enumerated()), id: \.offset) { _, p in
                        GridRow {
                            Text(p.query).lineLimit(1).frame(maxWidth: 170, alignment: .leading)
                            if let best = p.candidates.first {
                                let ok = model.autoMatchPreview(p.candidates)
                                Circle().fill(Color(nsColor: WDColors.color(ok ? .matched : .candidates))).frame(width: 7, height: 7)
                                HStack(spacing: 5) {
                                    Text(best.name).lineLimit(1)
                                    Button(best.id) { WikidataPrefs.open(best.id) }.buttonStyle(.link).font(.caption.monospaced())
                                    if let d = best.description {
                                        Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: 380, alignment: .leading)
                                Text("\(Int(best.score))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            } else {
                                Circle().fill(Color(nsColor: WDColors.color(.none))).frame(width: 7, height: 7)
                                Text("no match").foregroundStyle(.secondary)
                                Text("")
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
    }
}

/// Numbered section of a dialog.
struct StepSection<Content: View>: View {
    let number: Int
    let title: String
    let subtitle: String?
    let content: Content

    init(_ number: Int, _ title: String, _ subtitle: String?, @ViewBuilder content: () -> Content) {
        self.number = number
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Simple wrapping row (type suggestions).
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        // few entries: two rows of three are enough
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { i in
                HStack(spacing: 4) {
                    ForEach(items[i..<min(items.count, i + 3)]) { content($0) }
                }
            }
        }
    }
}
