import CMCore
import CMWikidata
import SwiftUI

/// „Über Identifier abgleichen …“: Treffer nur bei gleichem Identifier
/// (Domain, Registernummer …). Ein Item → bestätigt, keins → kein Treffer,
/// mehrere → Kandidaten zur Auswahl.
@MainActor
final class QuickReconModel: ObservableObject {
    /// Häufige Identifier (sicher belegte P-Nummern); weitere über die Suche.
    static let presets: [WDEntityRef] = [
        WDEntityRef(id: "P856", name: "Offizielle Website", description: "Abgleich über die Domain"),
        WDEntityRef(id: "P2657", name: "EU-Transparenzregister-ID"),
        WDEntityRef(id: "P1278", name: "Legal Entity Identifier (LEI)"),
        WDEntityRef(id: "P1320", name: "OpenCorporates-ID"),
        WDEntityRef(id: "P227", name: "GND-ID"),
        WDEntityRef(id: "P214", name: "VIAF-ID"),
    ]

    let title: String
    let viewCol: Int
    let sourceCol: Int
    let snapshot: TableSnapshot
    let rows: [Int32]
    /// andere Spalten (für die Namensspalte)
    let columns: [ReconcileModel.Column]

    /// Spalte mit dem Namen: Anzeige in der Zelle, Grundlage für „Neues Item“/Suche
    @Published var nameColumn: Int?
    /// Ohne Identifier-Treffer über den Namen suchen (nur Kandidaten, nie bestätigt)
    @Published var fallbackByName = true
    @Published private(set) var phase = ""

    @Published var property: WDEntityRef? { didSet { if property != oldValue { loadType() } } }
    @Published private(set) var datatype: String?
    @Published private(set) var typeError: String?
    @Published private(set) var keyCount: Int?
    @Published private(set) var unusable = 0
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var failed = 0
    @Published private(set) var lastError: String?
    @Published private(set) var cancelled = false

    var onApply: ((ColumnBuild) -> Void)?
    var onClose: (() -> Void)?
    private var task: Task<Void, Never>?
    private var results: [String: [WDEntityRef]] = [:]

    init(title: String, viewCol: Int, sourceCol: Int, snapshot: TableSnapshot, rows: [Int32], columns: [ReconcileModel.Column]) {
        self.title = title
        self.viewCol = viewCol
        self.sourceCol = sourceCol
        self.snapshot = snapshot
        self.rows = rows
        self.columns = columns
        // Namensspalte erraten: Titel mit „name“/„bezeichnung“/„titel“, keine Wikidata-Spalte
        let lower = { (s: String) in s.lowercased() }
        nameColumn = columns.first { c in
            let t = lower(c.title)
            guard t.hasSuffix("name") || t.contains(".name") || t == "name" || t.contains("bezeichnung") || t.contains("titel") || t == "title" else { return false }
            return !rows.prefix(20).contains { WDCell.isCell(snapshot.value(Int($0), c.id)) }
        }?.id
        // Vorschlag: Webseite, wenn die Spalte wie URLs aussieht
        let sample = rows.prefix(50).map { snapshot.value(Int($0), sourceCol) }.filter { !$0.isEmpty }
        if !sample.isEmpty, sample.filter({ $0.contains("://") || $0.hasPrefix("www.") }).count * 2 >= sample.count {
            property = Self.presets[0]
            loadType()
        }
    }

    var mode: QuickRecon.Mode { datatype == "url" ? .domain : .exact }

    private func loadType() {
        datatype = nil
        typeError = nil
        keyCount = nil
        guard let p = property?.id else { return }
        Task { [weak self] in
            do {
                let t = try await WikidataAPI.datatypes([p])
                guard let self, self.property?.id == p else { return }
                self.datatype = t[p] ?? "external-id"
                self.recount()
            } catch {
                self?.typeError = error.localizedDescription
                self?.datatype = "external-id"
                self?.recount()
            }
        }
    }

    private func recount() {
        let snap = snapshot, rows = self.rows, col = sourceCol, mode = self.mode
        Task.detached(priority: .userInitiated) { [weak self] in
            var keys = Set<String>()
            var bad = 0
            for r in rows {
                let v = snap.value(Int(r), col)
                if v.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                if let k = QuickRecon.key(CellDisplay.text(v), mode: mode) { keys.insert(k) } else { bad += 1 }
            }
            let n = keys.count
            await MainActor.run { [weak self] in
                self?.keyCount = n
                self?.unusable = bad
            }
        }
    }

    var canStart: Bool { !running && property != nil && datatype != nil && (keyCount ?? 0) > 0 }

    var privacyNote: String {
        let n = keyCount.map { "\($0.formatted()) verschiedene Werte" } ?? "Die Werte"
        var t = "\(n) der Spalte „\(title)“ werden an query.wikidata.org gesendet (SPARQL)."
        if fallbackByName, let c = nameColumn, let name = columns.first(where: { $0.id == c })?.title {
            t += " Namen ohne Identifier-Treffer („\(name)“) gehen an \(WikidataPrefs.serviceHost)."
        }
        return t
    }

    private var nameResults: [String: [ReconCandidate]] = [:]

    private func name(_ r: Int32) -> String? {
        guard let c = nameColumn else { return nil }
        let v = CellDisplay.text(snapshot.value(Int(r), c)).trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    func start() {
        guard canStart, let p = property?.id else { return }
        running = true
        cancelled = false
        done = 0
        failed = 0
        lastError = nil
        let snap = snapshot, rows = self.rows, col = sourceCol, mode = self.mode, langs = WikidataPrefs.languages
        let ui = WeakRef(self)
        nameResults = [:]
        phase = "Identifier"
        let nameCol = fallbackByName ? nameColumn : nil
        let service = WikidataPrefs.service, parallel = WikidataPrefs.parallel
        task = Task { [weak self] in
            let keys = await Task.detached { () -> [String] in
                var set = Set<String>()
                for r in rows {
                    if let k = QuickRecon.key(CellDisplay.text(snap.value(Int(r), col)), mode: mode) { set.insert(k) }
                }
                return set.sorted()
            }.value
            guard let self else { return }
            self.total = keys.count
            let box = LockedBox([String: [WDEntityRef]]())
            let counter = LockedBox((done: 0, failed: 0, error: String?.none))
            do {
                try await QuickRecon.run(property: p, keys: keys, mode: mode, languages: langs) { batch, res, err in
                    if let res { box.with { r in r.merge(res) { a, _ in a } } }
                    let s = counter.with { c -> (Int, Int, String?) in
                        c.done += batch.count
                        if let err { c.failed += 1; c.error = err.localizedDescription }
                        return (c.done, c.failed, c.error)
                    }
                    Task { @MainActor in
                        ui.value?.done = s.0
                        ui.value?.failed = s.1
                        ui.value?.lastError = s.2
                    }
                }
                self.results = box.with { $0 }
                // Schritt 2: ohne Identifier-Treffer über den Namen suchen
                if let nameCol {
                    let found = self.results
                    var names = Set<String>()
                    for r in rows {
                        let raw = CellDisplay.text(snap.value(Int(r), col))
                        if let k = QuickRecon.key(raw, mode: mode), let f = found[k], !f.isEmpty { continue }
                        let n = CellDisplay.text(snap.value(Int(r), nameCol)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !n.isEmpty { names.insert(n) }
                    }
                    let queries = names.sorted().map { ReconQuery(query: $0) }
                    self.phase = "Namen"
                    self.done = 0
                    self.total = queries.count
                    let nbox = LockedBox([String: [ReconCandidate]]())
                    let ncount = LockedBox(0)
                    try await Reconciler.run(queries, service: service, parallel: parallel) { batch, res, err in
                        if let res { nbox.with { m in for (q, c) in zip(batch, res) { m[q.query] = c } } }
                        let d = ncount.with { $0 += batch.count; return $0 }
                        Task { @MainActor in
                            ui.value?.done = d
                            if let err { ui.value?.lastError = err.localizedDescription }
                        }
                    }
                    self.nameResults = nbox.with { $0 }
                }
                self.running = false
                self.finish()
            } catch {
                self.results = box.with { $0 }
                self.running = false
                self.cancelled = true
            }
        }
    }

    func cancel() { task?.cancel() }

    func finish() {
        let mode = self.mode
        let values: [[String]] = rows.map { r in
            let raw = CellDisplay.text(snapshot.value(Int(r), sourceCol)).trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name(r)
            guard !raw.isEmpty || label != nil else { return [""] }
            // In der Zelle steht der Name (Anzeige, „Neues Item“, Suche), sonst der Identifier
            let query = label ?? raw
            if let k = QuickRecon.key(raw, mode: mode), let items = results[k], !items.isEmpty {
                return [QuickRecon.cell(query: query, items: items).encoded()]
            }
            // Treffer über den Namen: nur Kandidaten — der Identifier hat sie nicht bestätigt
            if let label, let cands = nameResults[label], !cands.isEmpty {
                return [WDCell(query: query, status: .candidates,
                               candidates: Array(cands.prefix(WDCell.maxCandidates)).map(\.value)).encoded()]
            }
            let k = QuickRecon.key(raw, mode: mode)
            let pending = k != nil && results[k!] == nil && !raw.isEmpty
            return [WDCell(query: query, status: pending ? .pending : .none).encoded()]
        }
        let pid = property?.id ?? ""
        onApply?(ColumnBuild(afterViewCol: viewCol, titles: ["\(title) (Wikidata)"], rows: rows, values: values,
                             removeSourceColumns: [], actionName: "Über \(pid) mit Wikidata abgleichen"))
        onClose?()
    }

    func close() {
        task?.cancel()
        onClose?()
    }
}

struct QuickReconView: View {
    @ObservedObject var model: QuickReconModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("number", "Über Identifier abgleichen",
                   "Treffer nur bei gleichem Wert — Ergebnis in neuer Spalte „\(model.title) (Wikidata)“")
            Text("Genau ein Item mit diesem Identifier wird bestätigt (QID und Name). Haben mehrere Items denselben Wert, stehen sie zur Auswahl. Ohne Treffer wird auf Wunsch über den Namen gesucht — das ergibt nur Vorschläge, nie eine Zuordnung.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Form {
                LabeledContent("Identifier") {
                    VStack(alignment: .leading, spacing: 6) {
                        if let p = model.property {
                            EntityChip(ref: p) { model.property = nil }
                        }
                        HStack(spacing: 4) {
                            ForEach(QuickReconModel.presets.prefix(3)) { p in
                                Button(p.name) { model.property = p }.controlSize(.small)
                            }
                        }
                        HStack(spacing: 4) {
                            ForEach(QuickReconModel.presets.dropFirst(3)) { p in
                                Button(p.name) { model.property = p }.controlSize(.small)
                            }
                        }
                        EntitySearchField(kind: .property, placeholder: "Andere Property, z. B. Lobbyregister, Steuernummer …") {
                            model.property = $0
                        }
                    }
                }
                LabeledContent("Namensspalte") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("", selection: $model.nameColumn) {
                            Text("keine").tag(Int?.none)
                            Divider()
                            ForEach(model.columns.filter { $0.id != model.sourceCol }) { Text($0.title).tag(Int?.some($0.id)) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 320)
                        Text("Steht als Name in der Zelle und dient für „Neues Item“ und die Suche.")
                            .font(.caption).foregroundStyle(.secondary)
                        Toggle("Ohne Identifier-Treffer über den Namen suchen (nur Vorschläge)", isOn: $model.fallbackByName)
                            .disabled(model.nameColumn == nil)
                    }
                }
                if model.property != nil {
                    LabeledContent("Vergleich") {
                        if model.datatype == nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(model.mode == .domain ? "Domain (ohne http(s), www. und Pfad; Websites auf Wikidata müssen auf die Startseite zeigen)"
                                                       : "Genauer Wert (ohne Leerzeichen am Rand)")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            if let e = model.typeError {
                Text("Datentyp nicht geladen: \(e)").font(.caption).foregroundStyle(.orange)
            }
            Label(model.privacyNote, systemImage: "hand.raised").font(.callout).foregroundStyle(.secondary)

            if model.running {
                WDProgressRow(text: "\(model.phase): \(model.done.formatted()) von \(model.total.formatted())" + (model.failed > 0 ? " · \(model.failed) Fehler" : ""),
                              fraction: model.total > 0 ? Double(model.done) / Double(model.total) : nil,
                              cancel: model.cancel)
            }
            if let e = model.lastError {
                Text("Letzter Fehler: \(e)").font(.caption).foregroundStyle(.red)
            }
            if model.cancelled {
                HStack {
                    Text("Abgebrochen nach \(model.done.formatted()) von \(model.total.formatted()) Werten.")
                    Spacer()
                    Button("Verwerfen") { model.close() }
                    Button("Bisherige übernehmen") { model.finish() }.keyboardShortcut(.defaultAction)
                }
            } else {
                HStack {
                    if let n = model.keyCount {
                        Text("\(n.formatted()) verschiedene Werte" + (model.unusable > 0 ? " · \(model.unusable.formatted()) unbrauchbar" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Abbrechen") { model.close() }.keyboardShortcut(.cancelAction)
                    Button("Abgleichen") { model.start() }.keyboardShortcut(.defaultAction).disabled(!model.canStart)
                }
            }
        }
        .padding(18)
        .frame(width: 620)
    }
}
