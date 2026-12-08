import CMCore
import CMWikidata
import SwiftUI

/// „Wikidata ▸ Spalte abgleichen …“ — neue Spalte, oder in einer
/// Wikidata-Spalte die fehlenden Zellen nachholen.
@MainActor
final class ReconcileModel: ObservableObject {
    struct Column: Identifiable, Hashable {
        let id: Int      // Quellspalte
        let title: String
    }

    /// Bedingung: Property = Wert aus Spalte oder fester Wert (z. B. P17 = Q183).
    struct Hint: Identifiable {
        let id = UUID()
        /// nil = fester Wert
        var column: Int?
        var constant = ""
        var property: WDEntityRef?
    }

    /// Eine Zeile: Anfrage (Text der Zelle) und ihre Teile.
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
    /// Die Spalte ist schon eine Wikidata-Spalte → nur fehlende nachholen.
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
    /// Ergebnisse dieser Sitzung (Vorschau + Lauf) — nur im Speicher.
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

    /// Anzahl Zeilen und verschiedener Anfragen (für den Datenschutzhinweis).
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
        let what = cols.count == 1 ? "der Spalte „\(title)“" : "der Spalten " + cols.map { "„\($0)“" }.joined(separator: ", ")
        let n = distinctCount.map { "\($0.formatted()) verschiedene Werte" } ?? "Die Werte"
        return "\(n) \(what) werden an \(WikidataPrefs.serviceHost) gesendet (Wikidata-Abgleichsdienst, wie in OpenRefine). Nichts davon wird auf dem Mac zwischengespeichert."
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

    /// Häufigste Typen der besten Kandidaten (wie OpenRefine).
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
                // Abgebrochen: Ergebnisse bis hier behalten, Rückfrage im Dialog
                self.cache = results.with { $0 }
                self.running = false
                self.cancelled = true
            }
        }
    }

    func cancel() { task?.cancel() }

    /// Nach Abbruch: Bisheriges übernehmen (Rest „nicht abgefragt“, später fortsetzbar).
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
            onApplyCells?(changes, "Wikidata-Abgleich fortsetzen")
        } else {
            let values = rows.map { [cellOf[$0] ?? ""] }
            onApplyColumn?(ColumnBuild(afterViewCol: viewCol, titles: [columnTitle], rows: rows, values: values,
                                       removeSourceColumns: [], actionName: "Mit Wikidata abgleichen"))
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
        var t = "\(done.formatted()) von \(total.formatted())"
        if failedBatches > 0 { t += " · \(failedBatches) Fehler" }
        return t
    }
}

struct ReconcileView: View {
    @ObservedObject var model: ReconcileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("globe", model.resume ? "Wikidata-Abgleich fortsetzen" : "Mit Wikidata abgleichen",
                   model.resume ? "Nicht abgefragte Zellen in „\(model.title)“ erneut abfragen"
                                : "„\(model.title)“ → neue Spalte „\(model.columnTitle)“")
                .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StepSection(1, "Wonach wird gesucht?", "Ein Typ grenzt die Suche ein (optional).") { typeStep }
                    StepSection(2, "Bedingungen", "Werte, die das gesuchte Item haben sollte — aus einer Spalte oder fest, z. B. Staat (P17) = Q183.") { hintStep }
                    StepSection(3, "Optionen", nil) { optionStep }
                    StepSection(4, "Vorschau", nil) { previewBox }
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
                Text("Typ").frame(width: 70, alignment: .leading).foregroundStyle(.secondary)
                if let t = model.type {
                    EntityChip(ref: t) { model.type = nil }
                } else {
                    Text("kein Typ").foregroundStyle(.tertiary)
                }
                Spacer()
            }
            if !model.suggestedTypes.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("Vorschläge").frame(width: 70, alignment: .leading).foregroundStyle(.secondary).font(.caption)
                    FlowRow(model.suggestedTypes.filter { $0.id != model.type?.id }) { t in
                        Button(t.display) { model.type = t }.controlSize(.small)
                    }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Text("Suchen").frame(width: 70, alignment: .leading).foregroundStyle(.secondary).padding(.top, 4)
                EntitySearchField(kind: .type, placeholder: "z. B. Stadt, Mensch, Organisation …") { model.type = $0 }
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
                        Text("Wert").font(.caption).foregroundStyle(.secondary)
                        Text("")
                    }
                    ForEach($model.hints) { $h in
                        GridRow(alignment: .top) {
                            Group {
                                if let p = h.property {
                                    EntityChip(ref: p) { h.property = nil }
                                } else {
                                    EntitySearchField(kind: .property, placeholder: "Property suchen") { h.property = $0 }
                                }
                            }
                            .frame(width: 250, alignment: .leading)
                            Text("=").foregroundStyle(.secondary).padding(.top, 4)
                            HStack {
                                Picker("", selection: $h.column) {
                                    Text("Fester Wert").tag(Int?.none)
                                    Divider()
                                    ForEach(model.columns) { Text("Spalte „\($0.title)“").tag(Int?.some($0.id)) }
                                }
                                .labelsHidden()
                                .frame(width: 170)
                                if h.column == nil {
                                    TextField("z. B. Q183 oder Text", text: $h.constant).frame(width: 130)
                                }
                            }
                            Button { model.hints.removeAll { $0.id == h.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain).padding(.top, 4)
                        }
                    }
                }
            }
            Button {
                model.hints.append(.init(column: model.columns.first?.id))
            } label: { Label("Bedingung hinzufügen", systemImage: "plus") }
                .controlSize(.small)
        }
    }

    private var optionStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.resume {
                Toggle("Auch Zellen ohne Treffer erneut abfragen", isOn: $model.requeryNone)
            } else {
                HStack {
                    Toggle("Mehrere Werte je Zelle, getrennt durch", isOn: $model.splitParts)
                    TextField("", text: $model.separator).frame(width: 40).disabled(!model.splitParts)
                }
            }
            HStack {
                Text("Automatisch bestätigen")
                Picker("", selection: $model.autoMatch) {
                    ForEach(AutoMatch.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 320)
            }
        }
    }

    // MARK: Fuß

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
                Text("Letzter Fehler: \(e)").font(.caption).foregroundStyle(.red)
            }
            if model.cancelled {
                HStack {
                    Text("Abgebrochen nach \(model.done.formatted()) von \(model.total.formatted()) Anfragen.")
                    Spacer()
                    Button("Verwerfen") { model.close() }
                    Button("Bisherige übernehmen") { model.applyPartial() }.keyboardShortcut(.defaultAction)
                }
            } else {
                HStack {
                    if let n = model.distinctCount {
                        Text("\(model.rowCount.formatted()) Zeilen · \(n.formatted()) verschiedene Werte")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Button("Abbrechen") { model.close() }.keyboardShortcut(.cancelAction)
                    Button(model.resume ? "Fortsetzen" : "Abgleichen") { model.start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canStart)
                }
            }
        }
    }

    private var previewBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.preview.isEmpty ? "Fragt die ersten 8 verschiedenen Werte ab und schlägt passende Typen vor."
                                           : "Erste \(model.preview.count) Werte mit dem besten Kandidaten")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.previewLoading { ProgressView().controlSize(.small) }
                Button(model.preview.isEmpty ? "Vorschau laden" : "Aktualisieren") { model.loadPreview() }
                    .controlSize(.small)
                    .disabled(model.previewLoading || model.running)
            }
            if let e = model.previewError {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            if !model.preview.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow {
                        Text("Wert").font(.caption.bold())
                        Text("").font(.caption)
                        Text("Bester Kandidat").font(.caption.bold())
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
                                Text("kein Treffer").foregroundStyle(.secondary)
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

/// Nummerierter Abschnitt eines Dialogs.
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

/// Einfache umbrechende Reihe (Typvorschläge).
struct FlowRow<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        // Wenige Einträge: zwei Zeilen à drei reichen
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { i in
                HStack(spacing: 4) {
                    ForEach(items[i..<min(items.count, i + 3)]) { content($0) }
                }
            }
        }
    }
}
