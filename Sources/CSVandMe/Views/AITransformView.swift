import CMCore
import SwiftUI

/// Cells of a column an AI instruction works on (view and source coordinates resolved beforehand on
/// the main thread).
struct AITarget {
    let title: String
    let viewCol: Int
    let sourceCol: Int
    let viewRows: [Int]
    let sourceRows: [Int]
}

/// A visible column of the table (possible input).
struct AIColumn: Equatable {
    let title: String
    let viewCol: Int
}

/// What a run reads: target cells, input columns and whether the result goes into a new column
/// (then the old target value counts as empty).
struct AIJob: @unchecked Sendable {
    let targets: [AITarget]
    let inputs: [AIColumn]
    let newColumn: Bool
    let reader: CellReader

    /// Input value of a row: one input column → its value, several → “Title: Value | …”, none →
    /// value of the target cell.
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
    /// Columns the values come from (empty = target column itself).
    @Published private(set) var inputs: [AIColumn] = []
    /// Write the result into a new column right of the target column.
    @Published var newColumn = false {
        didSet { if newColumn != oldValue { refreshPreview() } }
    }
    @Published var newColumnTitle = ""
    /// For anonymization the user can switch the kind (without asking the AI again).
    @Published var anonymizeStyle: AnonymizeStyle = .pseudonym {
        didSet { if case .anonymize(let s, let label) = operation, s != anonymizeStyle { setOperation(.anonymize(anonymizeStyle, label: label)) } }
    }

    private(set) var operation: ColumnOperation?
    private var perCellInstruction: String?
    private var mapping: [String: String] = [:]
    private let seed = UInt64.random(in: .min ... .max)
    private var task: Task<Void, Never>?

    /// Apply: changes in source coordinates, name for undo and, if needed, the title of the new
    /// column (then `col` points to the target column, the new column goes right of it).
    var onApply: (([(row: Int, col: Int, value: String?)], String, String?) -> Void)?
    var onClose: (() -> Void)?
    /// Open the AI's GREL expression in the editor.
    var onOpenGREL: ((String) -> Void)?
    /// GREL expression of the plan (checked or for refining).
    @Published private(set) var expression: String?

    static let previewCount = 8
    /// Upper limit for “per cell” — the on-device model manages about 12 values per second.
    nonisolated static let perCellLimit = 10_000

    init(targets: [AITarget], columns: [AIColumn], reader: CellReader) {
        self.targets = targets
        self.columns = columns
        self.reader = reader
        cellCount = targets.reduce(0) { $0 + $1.viewRows.count }
    }

    var scopeText: String {
        let cells = cellCount == 1 ? String(localized: "1 cell") : String(localized: "\(cellCount.formatted()) cells")
        if targets.count == 1 { return String(localized: "Column “\(targets[0].title)” · \(cells)") }
        return String(localized: "\(targets.count) columns · \(cells)")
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

    /// Inputs for the run: in a new column without a named input, the AI reads the selected column.
    private var job: AIJob {
        let ins = inputs.isEmpty && newColumn ? targets.prefix(1).map { AIColumn(title: $0.title, viewCol: $0.viewCol) } : inputs
        return AIJob(targets: targets, inputs: ins, newColumn: newColumn && canCreateColumn, reader: reader)
    }

    var previewSourceTitle: String {
        let ins = job.inputs
        return ins.isEmpty ? String(localized: "Before") : String(localized: "From ") + ins.map { "“\($0.title)”" }.joined(separator: ", ")
    }

    // MARK: Vorschau

    func makePreview() {
        task?.cancel()
        makePreviewStale()
        error = nil
        mapping = [:]
        phase = .planning
        let instruction = self.instruction
        // Columns named in the instruction are certainly inputs; the model may choose the others
        // itself.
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
                // Target column named itself (“title from the URL in loc”, loc selected): derive
                // instead of overwrite → new column.
                if canCreateColumn, mentioned.contains(where: { targetCols.contains($0.viewCol) }) {
                    newColumn = true
                }
                if let t = plan.newColumnTitle?.trimmingCharacters(in: .whitespaces), !t.isEmpty {
                    newColumnTitle = t
                } else if newColumnTitle.isEmpty {
                    newColumnTitle = String(localized: "Result")
                }
                if let op = plan.operation {
                    setOperation(op)
                } else if let pc = plan.perCellInstruction {
                    perCellInstruction = pc
                    let job = self.job
                    let first = previewRows(job).map { job.input($0, job.targets[0]) }.filter { !$0.isEmpty }.uniqued()
                    mapping = try await ColumnAI.transform(first, instruction: pc, inputs: job.inputs.map(\.title)) { _ in }
                    try Task.checkCancellation()
                    detail = String(localized: "Apple Intelligence processes each different value individually — with many values this takes a while.")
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
            detail = String(localized: "Equal values get the same result, empty cells stay empty.")
        case .fill(let values, _):
            detail = String(localized: "Value list (\(values.count)): ") + values.prefix(12).joined(separator: ", ") + (values.count > 12 ? " …" : "")
        case .regexReplace(let p, let t):
            detail = String(localized: "Pattern: \(p)  →  \(t)")
        case .expression:
            detail = String(localized: "The AI wrote a GREL expression for this and checked it on the first value.")
        default:
            detail = nil
        }
        refreshPreview()
    }

    /// Recompute the preview from the plan or existing AI results (without AI).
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

    /// Distinct, non-empty sample values of a column for planning.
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

    // MARK: Apply

    func apply() {
        guard canApply else { return }
        let instruction = self.instruction
        let name = String(localized: "AI: ") + (instruction.count > 40 ? String(instruction.prefix(40)) + "…" : instruction)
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
                error = String(localized: "More than \(Self.perCellLimit.formatted()) different values are too many for processing ")
                    + String(localized: "per cell. Please select fewer rows or filter first.")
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
                    self.eta = left < 60 ? String(localized: "a few seconds left")
                        : String(localized: "about \(Int((left / 60).rounded(.up))) min. left")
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
                onApply?(changes, name, title.map { $0.isEmpty ? String(localized: "Result") : $0 })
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

    /// Instruction changed: discard the preview so an old plan isn't applied by accident.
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

    private let examples = [String(localized: "Anonymize"), String(localized: "Fill with random animal names"), String(localized: "In uppercase"),
                            String(localized: "Translate into Spanish", comment: "Example AI instruction: translate into a language other than the UI language")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "apple.intelligence")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Instruction").font(.headline)
                    Text(model.scopeText).font(.callout).foregroundStyle(.secondary)
                }
            }

            if let reason = model.unavailable {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("What should happen to the cells?", text: $model.instruction, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { if model.canPreview { model.makePreview() } }
                Text("Simply name other columns, e.g. “page title from the URL in column loc”.")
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
                        Toggle("Result in new column:", isOn: $model.newColumn)
                        TextField("Title", text: $model.newColumnTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                            .disabled(!model.newColumn)
                    }
                    .disabled(model.isBusy)
                }
            }

            content

            HStack {
                Label("Runs locally on this Mac", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                if model.canApply || model.isBusy {
                    Button("Apply") { model.apply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canApply)
                } else {
                    Button("Preview") { model.makePreview() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canPreview)
                }
            }
        }
        .padding(18)
        .frame(width: 560)
        .onAppear { focused = true }
        .onChange(of: model.instruction) {
            // New instruction → old preview no longer applies.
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
                Text("Apple Intelligence is planning…").foregroundStyle(.secondary)
            }
        case .running(let done, let total):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text(String(localized: "\(done.formatted()) of \(total.formatted()) values processed") + (model.eta.map { " · \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .applying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Applying…").foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
        if let summary = model.summary, model.phase != .planning {
            VStack(alignment: .leading, spacing: 8) {
                Text(summary).fixedSize(horizontal: false, vertical: true)
                if case .anonymize = model.operation {
                    Picker("Kind", selection: $model.anonymizeStyle) {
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
                        Button("Edit in GREL Editor") { model.onOpenGREL?(expr) }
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
                Text(model.newColumn && model.canCreateColumn ? "New column" : "After")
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
