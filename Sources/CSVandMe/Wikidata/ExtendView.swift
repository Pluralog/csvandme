import CMCore
import CMWikidata
import SwiftUI

/// “Wikidata ▸ Add Values…”: one new column per property with (several) values and qualifiers.
@MainActor
final class ExtendModel: ObservableObject {
    enum QualifierChoice: String, CaseIterable, Identifiable {
        case none, all, selected
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: String(localized: "None")
            case .all: String(localized: "All")
            case .selected: String(localized: "Only these:")
            }
        }
    }

    let title: String
    let viewCol: Int
    let sourceCol: Int
    let snapshot: TableSnapshot
    let rows: [Int32]

    @Published var properties: [WDEntityRef] = []
    @Published var rank: WDClaims.RankMode = .best
    @Published var qualifiers: QualifierChoice = .none
    @Published var qualifierList = "P580, P582, P585"
    static let limitKey = "wikidataExtendLimit"
    /// Values per new cell (the first ones in Wikidata's statement order); remembered.
    @Published var limit: Int = {
        let n = UserDefaults.standard.integer(forKey: ExtendModel.limitKey)
        return n == 0 ? WDClaims.defaultLimit : WDClaims.clampedLimit(n)
    }() {
        didSet {
            let c = WDClaims.clampedLimit(limit)
            if c != limit { limit = c; return }
            UserDefaults.standard.set(limit, forKey: Self.limitKey)
        }
    }
    @Published private(set) var itemCount: Int?
    @Published private(set) var running = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var error: String?

    var onApply: ((ColumnBuild) -> Void)?
    var onClose: (() -> Void)?
    private var task: Task<Void, Never>?
    /// Quellzeile → QIDs
    private var idsOfRow: [Int32: [String]] = [:]

    init(title: String, viewCol: Int, sourceCol: Int, snapshot: TableSnapshot, rows: [Int32]) {
        self.title = title
        self.viewCol = viewCol
        self.sourceCol = sourceCol
        self.snapshot = snapshot
        self.rows = rows
        let snap = snapshot, col = sourceCol
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var map: [Int32: [String]] = [:]
            var all = Set<String>()
            for r in rows {
                guard let c = WDCell.parse(snap.value(Int(r), col)), c.status == .matched else { continue }
                let ids = c.ids
                if !ids.isEmpty {
                    map[r] = ids
                    all.formUnion(ids)
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.idsOfRow = map
                self?.itemCount = all.count
            }
        }
    }

    var canStart: Bool { !running && !properties.isEmpty && (itemCount ?? 0) > 0 }

    private var qualifierMode: WDClaims.QualifierMode {
        switch qualifiers {
        case .none: return .none
        case .all: return .all
        case .selected:
            let set = Set(qualifierList.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                .filter(WDIDs.isPropertyID))
            return set.isEmpty ? .none : .only(set)
        }
    }

    func start() {
        guard canStart else { return }
        running = true
        error = nil
        progress = 0
        let ids = Array(Set(idsOfRow.values.flatMap { $0 }))
        let props = properties.map(\.id)
        let rank = self.rank, qm = qualifierMode, langs = WikidataPrefs.languages, limit = self.limit
        let idsOfRow = self.idsOfRow, rows = self.rows
        let names = Dictionary(properties.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let ui = WeakRef(self)
        task = Task { [weak self] in
            do {
                let res = try await WDExtender.fetch(ids: ids, properties: props, rank: rank, qualifiers: qm, languages: langs,
                                                       limit: limit) { f in
                    Task { @MainActor in ui.value?.progress = f }
                }
                guard let self else { return }
                let values: [[String]] = rows.map { r in
                    let rowIDs = idsOfRow[r] ?? []
                    return props.map { p in
                        var vs: [WDValue] = []
                        var more = false
                        for id in rowIDs {
                            guard let x = res.values[id]?[p] else { continue }
                            vs += x.values
                            more = more || x.more
                        }
                        if vs.isEmpty { return "" }
                        // several items in one cell: the limit applies to the cell, not per item
                        if vs.count > limit {
                            vs = Array(vs.prefix(limit))
                            more = true
                        }
                        return WDCell(property: p, status: .matched, values: vs, more: more).encoded()
                    }
                }
                let titles = props.map { p in
                    let label = res.propertyLabels[p].flatMap { $0 == p ? nil : $0 } ?? names[p] ?? p
                    return "\(self.title): \(label) (\(p))"
                }
                self.running = false
                self.onApply?(ColumnBuild(afterViewCol: self.viewCol, titles: titles, rows: rows, values: values,
                                          removeSourceColumns: [], actionName: String(localized: "Add Values from Wikidata")))
                self.onClose?()
            } catch is CancellationError {
                self?.running = false
            } catch {
                self?.running = false
                self?.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    func close() {
        task?.cancel()
        onClose?()
    }
}

struct ExtendView: View {
    @ObservedObject var model: ExtendModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("plus.rectangle.on.rectangle", String(localized: "Add values from Wikidata"),
                   String(localized: "One new column per property, right of “\(model.title)”"))
            Form {
                Section {
                    LabeledContent("Properties") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.properties) { p in
                                EntityChip(ref: p) { model.properties.removeAll { $0.id == p.id } }
                            }
                            EntitySearchField(kind: .property, placeholder: String(localized: "Search property, e.g. instance of, population …")) { p in
                                if !model.properties.contains(where: { $0.id == p.id }) { model.properties.append(p) }
                            }
                        }
                    }
                    Picker("Rank", selection: $model.rank) {
                        ForEach(WDClaims.RankMode.allCases) { Text($0.title).tag($0) }
                    }
                    LabeledContent("Values per cell") {
                        HStack(spacing: 6) {
                            TextField("", value: $model.limit, format: .number)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 60)
                            Stepper("", value: $model.limit, in: 1...WDClaims.maxLimit).labelsHidden()
                            Text(model.limit == 1 ? String(localized: "only the first value") : String(localized: "at most, in Wikidata's order"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Picker("Qualifiers", selection: $model.qualifiers) {
                            ForEach(ExtendModel.QualifierChoice.allCases) { Text($0.title).tag($0) }
                        }
                        if model.qualifiers == .selected {
                            TextField("", text: $model.qualifierList).frame(width: 160)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: 340)

            Label("Only the QIDs of confirmed cells are queried — at www.wikidata.org.",
                  systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.running {
                WDProgressRow(text: "\(Int(model.progress * 100)) %", fraction: model.progress, cancel: model.cancel)
            }
            if let e = model.error {
                Text(e).font(.caption).foregroundStyle(.red)
            }
            HStack {
                if let n = model.itemCount {
                    Text("\(n.formatted()) different items").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel") { model.close() }.keyboardShortcut(.cancelAction)
                Button("Add") { model.start() }.keyboardShortcut(.defaultAction).disabled(!model.canStart)
            }
        }
        .padding(18)
        .frame(width: 600)
    }
}

// MARK: Kandidaten-Popover

@MainActor
final class CandidateModel: ObservableObject {
    @Published var cell: WDCell
    @Published var applyToAll = true
    let identicalCount: Int
    /// new cell (nil = clear the cell), for all identical ones?
    var onCommit: ((WDCell?, Bool) -> Void)?
    var onEditRaw: (() -> Void)?

    init(cell: WDCell, identicalCount: Int) {
        self.cell = cell
        self.identicalCount = identicalCount
    }

    func choose(_ v: WDValue, add: Bool) {
        var c = cell
        let item = WDValue.item(v.id ?? "", v.label)
        if add {
            if !c.values.contains(where: { $0.id == item.id }) { c.values.append(item) }
        } else {
            c.values = [item]
        }
        c.status = .matched
        commit(c)
    }

    func remove(_ v: WDValue) {
        var c = cell
        c.values.removeAll { $0 == v }
        if c.values.isEmpty { c.status = c.candidates.isEmpty ? .none : .candidates }
        cell = c
        commit(c, close: false)
    }

    func markNew() {
        var c = cell
        c.status = .new
        c.values = []
        commit(c)
    }

    func markNone() {
        var c = cell
        c.status = .none
        c.values = []
        commit(c)
    }

    func reset() {
        var c = cell
        c.status = c.candidates.isEmpty ? .none : .candidates
        c.values = []
        commit(c)
    }

    private func commit(_ c: WDCell, close: Bool = true) {
        onCommit?(c, applyToAll && identicalCount > 1)
        cell = c
        _ = close
    }
}

struct CandidateView: View {
    @ObservedObject var model: CandidateModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(Color(nsColor: WDColors.color(model.cell.status))).frame(width: 9, height: 9)
                Text(model.cell.query ?? model.cell.displayText).font(.headline).lineLimit(2)
                Spacer()
                Text(model.cell.status.title).font(.caption).foregroundStyle(.secondary)
            }
            if let p = model.cell.property {
                Text("Values of \(p)").font(.caption).foregroundStyle(.secondary)
            }

            if !model.cell.values.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.cell.status == .candidates ? "Already confirmed" : "Values").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(Array(model.cell.values.enumerated()), id: \.offset) { _, v in
                        HStack(alignment: .firstTextBaseline) {
                            Text(v.displayText).lineLimit(1)
                            if let id = v.id {
                                Button(id) { WikidataPrefs.open(id) }.buttonStyle(.link).font(.caption.monospaced())
                            }
                            ForEach(v.qualifiers, id: \.property) { q in
                                Text("\(q.property): \(q.values.map(\.displayText).joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if model.cell.property == nil {
                                Button { model.remove(v) } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.plain).help("Remove value")
                            }
                        }
                    }
                }
            }

            if !model.cell.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Candidates").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(Array(model.cell.candidates.enumerated()), id: \.offset) { _, c in
                        candidateRow(c)
                    }
                }
            }

            if model.cell.property == nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Search other item").font(.caption.bold()).foregroundStyle(.secondary)
                    EntitySearchField(kind: .entity, placeholder: String(localized: "Search or enter QID"),
                                      initialText: model.cell.query ?? "") { r in
                        model.choose(WDValue(id: r.id, label: r.name), add: false)
                    }
                }

                Divider()
                HStack {
                    Button("New Item") { model.markNew(); close() }
                    Button("No Match") { model.markNone(); close() }
                    Button("Reset") { model.reset() }
                    Spacer()
                    Button("Edit JSON…") { model.onEditRaw?() }
                }
                .controlSize(.small)
                if model.identicalCount > 1 {
                    Toggle("For all \(model.identicalCount.formatted()) identical cells", isOn: $model.applyToAll)
                        .controlSize(.small)
                }
            } else {
                HStack {
                    Spacer()
                    Button("Edit JSON…") { model.onEditRaw?() }.controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(width: 420)
    }

    private func candidateRow(_ c: WDValue) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(c.label ?? c.id ?? "").lineLimit(1)
                    if let id = c.id {
                        Button(id) { WikidataPrefs.open(id) }.buttonStyle(.link).font(.caption.monospaced())
                    }
                }
                if let d = c.desc {
                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if let s = c.score {
                ProgressView(value: min(100, max(0, s)), total: 100)
                    .frame(width: 44)
                    .help("Score \(Int(s))")
            }
            Button("Apply") { model.choose(c, add: false); close() }
                .controlSize(.small)
            Button { model.choose(c, add: true) } label: { Image(systemName: "plus") }
                .controlSize(.small)
                .help("Add as further value")
        }
    }
}
