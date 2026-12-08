import CMCore
import SwiftUI

/// Zellen einer Spalte, auf die eine KI-Anweisung wirkt (Ansichts- und
/// Quellkoordinaten vorab auf dem Main-Thread aufgelöst).
struct AITarget {
    let title: String
    let viewCol: Int
    let sourceCol: Int
    let viewRows: [Int]
    let sourceRows: [Int]
}

/// Eine sichtbare Spalte der Tabelle (mögliche Eingabe).
struct AIColumn: Equatable {
    let title: String
    let viewCol: Int
}

/// Was ein Lauf liest: Zielzellen, Eingabespalten und ob das Ergebnis in
/// eine neue Spalte geht (dann gilt der alte Zielwert als leer).
struct AIJob: @unchecked Sendable {
    let targets: [AITarget]
    let inputs: [AIColumn]
    let newColumn: Bool
    let reader: CellReader

    /// Eingabewert einer Zeile: eine Eingabespalte → ihr Wert, mehrere →
    /// „Titel: Wert | …“, keine → Wert der Zielzelle.
    func input(_ r: Int, _ t: AITarget) -> String {
        switch inputs.count {
        case 0: return reader.value(r, t.viewCol)
        case 1: return reader.value(r, inputs[0].viewCol)
        default:
            let parts = inputs.map { ($0.title, reader.value(r, $0.viewCol)) }
            if parts.allSatisfy({ $0.1.isEmpty }) { return "" }
            return parts.map { "\($0.0): \($0.1)" }.joined(separator: " | ")
        }
    }

    func current(_ r: Int, _ t: AITarget) -> String { newColumn ? "" : reader.value(r, t.viewCol) }
}

@MainActor
final class AITransformModel: ObservableObject {
    enum Phase: Equatable {
        case idle, planning, ready, running(done: Int, total: Int), applying
    }

    let targets: [AITarget]
    let columns: [AIColumn]
    let reader: CellReader
    let cellCount: Int
    let unavailable = ColumnAI.unavailableReason

    @Published var instruction = ""
    @Published private(set) var phase = Phase.idle
    @Published private(set) var error: String?
    @Published private(set) var summary: String?
    @Published private(set) var preview: [(before: String, after: String)] = []
    @Published private(set) var detail: String?
    @Published private(set) var eta: String?
    /// Spalten, aus denen die Werte stammen (leer = Zielspalte selbst).
    @Published private(set) var inputs: [AIColumn] = []
    /// Ergebnis in eine neue Spalte rechts neben der Zielspalte schreiben.
    @Published var newColumn = false {
        didSet { if newColumn != oldValue { refreshPreview() } }
    }
    @Published var newColumnTitle = ""
    /// Bei Anonymisierung vom Nutzer umstellbar (ohne erneute KI-Anfrage).
    @Published var anonymizeStyle: AnonymizeStyle = .pseudonym {
        didSet { if case .anonymize(let s, let label) = operation, s != anonymizeStyle { setOperation(.anonymize(anonymizeStyle, label: label)) } }
    }

    private(set) var operation: ColumnOperation?
    private var perCellInstruction: String?
    private var mapping: [String: String] = [:]
    private let seed = UInt64.random(in: .min ... .max)
    private var task: Task<Void, Never>?

    /// Übernehmen: Änderungen in Quellkoordinaten, Name für Widerrufen und
    /// ggf. Titel der neuen Spalte (dann zeigt `col` auf die Zielspalte, die
    /// neue Spalte kommt rechts daneben).
    var onApply: (([(row: Int, col: Int, value: String?)], String, String?) -> Void)?
    var onClose: (() -> Void)?
    /// GREL-Ausdruck der KI im Editor öffnen.
    var onOpenGREL: ((String) -> Void)?
    /// GREL-Ausdruck des Plans (geprüft oder zum Nachbessern).
    @Published private(set) var expression: String?

    static let previewCount = 8
    /// Obergrenze für „pro Zelle“ — das lokale Modell schafft etwa 12 Werte je Sekunde.
    nonisolated static let perCellLimit = 10_000

    init(targets: [AITarget], columns: [AIColumn], reader: CellReader) {
        self.targets = targets
        self.columns = columns
        self.reader = reader
        cellCount = targets.reduce(0) { $0 + $1.viewRows.count }
    }

    var scopeText: String {
        let cells = "\(cellCount.formatted()) \(cellCount == 1 ? "Zelle" : "Zellen")"
        if targets.count == 1 { return "Spalte „\(targets[0].title)“ · \(cells)" }
        return "\(targets.count) Spalten · \(cells)"
    }

    var canCreateColumn: Bool { targets.count == 1 }

    var canPreview: Bool {
        unavailable == nil && !instruction.trimmingCharacters(in: .whitespaces).isEmpty
            && phase != .planning && !isBusy
    }

    var canApply: Bool { phase == .ready && (operation != nil || perCellInstruction != nil) }

    var isBusy: Bool {
        switch phase {
        case .running, .applying: true
        default: false
        }
    }

    /// Eingaben für den Lauf: in neuer Spalte ohne genannte Eingabe liest
    /// die KI die markierte Spalte.
    private var job: AIJob {
        let ins = inputs.isEmpty && newColumn ? targets.prefix(1).map { AIColumn(title: $0.title, viewCol: $0.viewCol) } : inputs
        return AIJob(targets: targets, inputs: ins, newColumn: newColumn && canCreateColumn, reader: reader)
    }

    var previewSourceTitle: String {
        let ins = job.inputs
        return ins.isEmpty ? "Vorher" : "Aus " + ins.map { "„\($0.title)“" }.joined(separator: ", ")
    }

    // MARK: Vorschau

    func makePreview() {
        task?.cancel()
        makePreviewStale()
        error = nil
        mapping = [:]
        phase = .planning
        let instruction = self.instruction
        // In der Anweisung genannte Spalten sind sicher Eingaben; die übrigen
        // darf das Modell selbst wählen.
        let mentioned = mentionedColumns(in: instruction, titles: columns.map(\.title)).map { columns[$0] }
        let targetCols = Set(targets.map(\.viewCol))
        let targetInfo = targets.map { ColumnAI.ColumnInfo(title: $0.title, samples: samples($0.viewCol, 12)) }
        let inputInfo = mentioned.filter { !targetCols.contains($0.viewCol) }
            .map { ColumnAI.ColumnInfo(title: $0.title, samples: samples($0.viewCol, 6)) }
        let others = columns.filter { c in !targetCols.contains(c.viewCol) && !mentioned.contains(c) }
            .prefix(15).map { ColumnAI.ColumnInfo(title: $0.title, samples: samples($0.viewCol, 2)) }
        task = Task {
            do {
                let plan = try await ColumnAI.plan(instruction: instruction, targets: targetInfo,
                                                   inputs: inputInfo, others: others,
                                                   mentionsColumns: !mentioned.isEmpty, dialect: reader.dialect)
                try Task.checkCancellation()
                summary = plan.summary
                expression = plan.expression
                inputs = plan.inputs.compactMap { t in columns.first { $0.title == t } }
                // Zielspalte selbst genannt („Titel aus der URL in loc“, loc markiert):
                // ableiten statt überschreiben → neue Spalte.
                if canCreateColumn, mentioned.contains(where: { targetCols.contains($0.viewCol) }) {
                    newColumn = true
                }
                if let t = plan.newColumnTitle?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
                    newColumnTitle = t
                } else if newColumnTitle.isEmpty {
                    newColumnTitle = "Ergebnis"
                }
                if let op = plan.operation {
                    setOperation(op)
                } else if let pc = plan.perCellInstruction {
                    perCellInstruction = pc
                    let job = self.job
                    let first = previewRows(job).map { job.input($0, job.targets[0]) }.filter { !$0.isEmpty }.uniqued()
                    mapping = try await ColumnAI.transform(first, instruction: pc, inputs: job.inputs.map(\.title)) { _ in }
                    try Task.checkCancellation()
                    detail = "Apple Intelligence bearbeitet jeden verschiedenen Wert einzeln — bei vielen Werten dauert das."
                    refreshPreview()
                }
                phase = .ready
            } catch is CancellationError {
            } catch {
                self.error = ColumnAI.message(for: error)
                phase = .idle
            }
        }
    }

    private func setOperation(_ op: ColumnOperation) {
        operation = op
        switch op {
        case .anonymize(let s, _):
            if anonymizeStyle != s { anonymizeStyle = s }
            detail = "Gleiche Werte bekommen dasselbe Ergebnis, leere Zellen bleiben leer."
        case .fill(let values, _):
            detail = "Werteliste (\(values.count)): " + values.prefix(12).joined(separator: ", ") + (values.count > 12 ? " …" : "")
        case .regexReplace(let p, let t):
            detail = "Muster: \(p)  →  \(t)"
        case .expression:
            detail = "Die KI hat dafür einen GREL-Ausdruck geschrieben und am ersten Wert geprüft."
        default:
            detail = nil
        }
        refreshPreview()
    }

    /// Vorschau aus Plan bzw. vorhandenen KI-Ergebnissen neu berechnen (ohne KI).
    private func refreshPreview() {
        guard let t = targets.first else { return }
        let job = self.job
        let rows = previewRows(job)
        if perCellInstruction != nil {
            preview = rows.map { r in
                let input = job.input(r, t)
                return (input, mapping[input] ?? job.current(r, t))
            }
            return
        }
        guard let op = operation else { return }
        do {
            var tr = try ColumnTransformer(op, seed: Self.seed(seed, t.sourceCol), dialect: reader.dialect)
            preview = rows.map { r in
                let input = job.input(r, t)
                return (job.inputs.isEmpty ? job.current(r, t) : input, tr.next(input))
            }
        } catch {
            self.error = error.localizedDescription
            operation = nil
            preview = []
        }
    }

    private func previewRows(_ job: AIJob) -> [Int] {
        Array(job.targets.first?.viewRows.prefix(Self.previewCount) ?? [])
    }

    /// Verschiedene, nicht leere Beispielwerte einer Spalte für die Planung.
    private func samples(_ viewCol: Int, _ n: Int) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for r in (targets.first?.viewRows ?? []).prefix(500) {
            let v = reader.value(r, viewCol)
            if !v.isEmpty, seen.insert(v).inserted { out.append(v) }
            if out.count == n { break }
        }
        return out
    }

    // MARK: Übernehmen

    func apply() {
        guard canApply else { return }
        let instruction = self.instruction
        let name = "KI: " + (instruction.count > 40 ? String(instruction.prefix(40)) + "…" : instruction)
        if let op = operation {
            commit(op, name: name)
            return
        }
        guard let pc = perCellInstruction else { return }
        let job = self.job
        phase = .applying
        task = Task {
            let distinct = await Task.detached { Self.distinctInputs(job) }.value
            if distinct.count > Self.perCellLimit {
                error = "Mehr als \(Self.perCellLimit.formatted()) verschiedene Werte sind zu viele für die Bearbeitung "
                    + "pro Zelle. Bitte weniger Zeilen markieren oder vorher filtern."
                phase = .ready
                return
            }
            let todo = distinct.filter { mapping[$0] == nil }
            let start = Date()
            phase = .running(done: 0, total: todo.count)
            do {
                let more = try await ColumnAI.transform(todo, instruction: pc, inputs: job.inputs.map(\.title)) { [weak self] n in
                    guard let self else { return }
                    self.phase = .running(done: n, total: todo.count)
                    let left = Date().timeIntervalSince(start) / Double(max(n, 1)) * Double(todo.count - n)
                    self.eta = left < 60 ? "noch wenige Sekunden"
                        : "noch etwa \(Int((left / 60).rounded(.up))) Min."
                }
                mapping.merge(more) { a, _ in a }
                commit(.mapping(mapping), name: name)
            } catch is CancellationError {
            } catch {
                self.error = ColumnAI.message(for: error)
                phase = .ready
            }
        }
    }

    private func commit(_ op: ColumnOperation, name: String) {
        phase = .applying
        let job = self.job, seed = self.seed
        let title = job.newColumn ? newColumnTitle.trimmingCharacters(in: .whitespaces) : nil
        task = Task {
            let result = await Task.detached { () -> Result<[(row: Int, col: Int, value: String?)], Error> in
                Result { try Self.changes(op, seed: seed, job: job) }
            }.value
            switch result {
            case .success(let changes):
                onApply?(changes, name, title.map { $0.isEmpty ? "Ergebnis" : $0 })
                onClose?()
            case .failure(let e):
                error = e.localizedDescription
                phase = .ready
            }
        }
    }

    func cancel() {
        task?.cancel()
        onClose?()
    }

    /// Anweisung geändert: Vorschau verwerfen, damit nicht versehentlich ein
    /// alter Plan übernommen wird.
    func makePreviewStale() {
        task?.cancel()
        phase = .idle
        operation = nil
        perCellInstruction = nil
        summary = nil
        preview = []
        detail = nil
        eta = nil
        expression = nil
        inputs = []
    }

    // MARK: Hintergrund

    nonisolated static func seed(_ base: UInt64, _ col: Int) -> UInt64 { base ^ UInt64(col) &* 0x9E37_79B9 }

    nonisolated static func changes(_ op: ColumnOperation, seed: UInt64,
                                    job: AIJob) throws -> [(row: Int, col: Int, value: String?)] {
        var out: [(row: Int, col: Int, value: String?)] = []
        for t in job.targets {
            var tr = try ColumnTransformer(op, seed: Self.seed(seed, t.sourceCol), dialect: job.reader.dialect)
            for (i, r) in t.viewRows.enumerated() {
                let input = job.input(r, t)
                let v = job.current(r, t)
                let n: String
                if case .mapping(let m) = op {
                    guard let x = m[input] else { continue }
                    n = x
                } else {
                    n = tr.next(input)
                }
                if n != v { out.append((t.sourceRows[i], t.sourceCol, n)) }
            }
        }
        return out
    }

    nonisolated static func distinctInputs(_ job: AIJob) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in job.targets {
            for r in t.viewRows {
                let v = job.input(r, t)
                if !v.isEmpty, seen.insert(v).inserted { out.append(v) }
                if out.count > perCellLimit { return out }
            }
        }
        return out
    }
}

private extension Sequence where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

struct AITransformView: View {
    @ObservedObject var model: AITransformModel
    @FocusState private var focused: Bool

    private let examples = ["Anonymisieren", "Mit zufälligen Tiernamen füllen", "In Großbuchstaben",
                            "Ins Englische übersetzen"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "apple.intelligence")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("KI-Anweisung").font(.headline)
                    Text(model.scopeText).font(.callout).foregroundStyle(.secondary)
                }
            }

            if let reason = model.unavailable {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("Was soll mit den Zellen passieren?", text: $model.instruction, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { if model.canPreview { model.makePreview() } }
                Text("Andere Spalten einfach beim Namen nennen, z. B. „Seitentitel aus der URL in Spalte loc“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(examples, id: \.self) { ex in
                        Button(ex) {
                            model.instruction = ex
                            model.makePreview()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.phase == .planning || model.isBusy)
                    }
                }
                if model.canCreateColumn {
                    HStack(spacing: 8) {
                        Toggle("Ergebnis in neue Spalte:", isOn: $model.newColumn)
                        TextField("Titel", text: $model.newColumnTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .disabled(!model.newColumn)
                    }
                    .disabled(model.isBusy)
                }
            }

            content

            HStack {
                Label("Läuft lokal auf diesem Mac", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                if model.canApply || model.isBusy {
                    Button("Übernehmen") { model.apply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canApply)
                } else {
                    Button("Vorschau") { model.makePreview() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canPreview)
                }
            }
        }
        .padding(18)
        .frame(width: 560)
        .onAppear { focused = true }
        .onChange(of: model.instruction) {
            // Neue Anweisung → alte Vorschau gilt nicht mehr.
            if model.phase == .ready { model.makePreviewStale() }
        }
    }

    @ViewBuilder private var content: some View {
        if let error = model.error {
            Label(error, systemImage: "xmark.octagon")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        switch model.phase {
        case .planning:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Apple Intelligence plant …").foregroundStyle(.secondary)
            }
        case .running(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("\(done.formatted()) von \(total.formatted()) Werten bearbeitet" + (model.eta.map { " · \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .applying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Wende an …").foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
        if let summary = model.summary, model.phase != .planning {
            VStack(alignment: .leading, spacing: 8) {
                Text(summary).fixedSize(horizontal: false, vertical: true)
                if case .anonymize = model.operation {
                    Picker("Art", selection: $model.anonymizeStyle) {
                        ForEach(AnonymizeStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .frame(maxWidth: 320)
                }
                if let detail = model.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                if let expr = model.expression {
                    HStack(spacing: 6) {
                        Text(expr).font(.system(.caption, design: .monospaced)).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        Button("Im GREL-Editor bearbeiten") { model.onOpenGREL?(expr) }
                            .controlSize(.small)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                }
                if !model.preview.isEmpty { previewTable }
            }
        }
    }

    private var previewTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text(model.previewSourceTitle).font(.caption.bold()).foregroundStyle(.secondary)
                Text("")
                Text(model.newColumn && model.canCreateColumn ? "Neue Spalte" : "Nachher")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            Divider()
            ForEach(Array(model.preview.enumerated()), id: \.offset) { _, row in
                GridRow {
                    cell(row.before).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                    cell(row.after).foregroundStyle(row.after == row.before ? .secondary : .primary)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
    }

    private func cell(_ s: String) -> some View {
        Text(s.isEmpty ? "–" : s)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.system(.body, design: .monospaced))
    }
}
