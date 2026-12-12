import AppKit
import CMCore
import SwiftUI

/// Phase 1: history, recipes, expression filter, deleting the filtered rows.
extension GridViewController {
    // MARK: History

    @objc func csvShowHistory(_ sender: Any?) {
        state.inspectorTab = .history
        state.revealInspector?()
    }

    // MARK: Recipe preview

    /// Shows the steps of a recipe with the columns missing in this table, applies on confirmation.
    func presentRecipe(_ recipe: Recipe, name: String, skipped: [String]) {
        endEditing(commit: true)
        let titles = model.columnOrder.map(model.title(forSource:))
        let vm = RecipePreviewModel(recipe: recipe, name: name, missing: recipe.missingColumns(in: titles), skipped: skipped)
        let host = NSHostingController(rootView: RecipePreviewView(model: vm))
        vm.onApply = { [weak self, weak vm] in
            guard let self, let vm else { return }
            vm.running = true
            vm.error = nil
            self.document.applySteps(recipe.steps, actionName: String(localized: "Apply Recipe “\(name)”")) { [weak vm] err, index in
                guard let vm else { return }
                vm.running = false
                if let err {
                    let step = index.map { String(localized: "Step \($0 + 1): ") } ?? ""
                    vm.error = step + err.localizedDescription
                } else {
                    vm.onClose?()
                }
            }
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: Expression filter (1.5)

    @objc func csvFilterByExpression(_ sender: Any?) {
        endEditing(commit: true)
        let cols = model.columnOrder.map { (title: model.title(forSource: $0), column: $0) }
        let vm = ExpressionFilterModel(columns: cols, input: model.pipelineInput(), total: model.totalRowCount,
                                       expression: model.rowExpression?.source ?? "")
        let host = NSHostingController(rootView: ExpressionFilterView(model: vm))
        let model = self.model
        vm.onApply = { [weak self] expr in
            guard let self, self.model === model else { return }
            model.rowExpression = expr
            self.document.runPipeline()
        }
        vm.onHelp = { AppHelpWindow.show(.grelBasics) }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: Delete filtered rows

    /// Data → “Delete Visible Rows”: all rows of the current filter (repeatable as a step).
    @objc func csvDeleteVisibleRows(_ sender: Any?) { deleteByFilter(keepVisible: false) }

    /// Data → “Keep Only Visible Rows”: deletes everything the filter hides.
    @objc func csvKeepVisibleRows(_ sender: Any?) { deleteByFilter(keepVisible: true) }

    private func deleteByFilter(keepVisible: Bool) {
        endEditing(commit: true)
        guard let visible = model.visibleRows, !document.isIndexing else { NSSound.beep(); return }
        let rows: IndexSet
        if keepVisible {
            let keep = Set(visible)
            rows = IndexSet(model.allRowsInOrder.lazy.filter { !keep.contains($0) }.map(Int.init))
        } else {
            rows = IndexSet(visible.map(Int.init))
        }
        guard !rows.isEmpty else { NSSound.beep(); return }
        let (spec, ok) = RowFilterSpec.current(of: model)
        let name = keepVisible ? String(localized: "Keep Only Visible Rows") : String(localized: "Delete Visible Rows")
        if ok, let spec { document.recordStep(.removeRows(.init(filter: spec, keepMatching: keepVisible))) }
        document.deleteSourceRows(rows, actionName: name)
        // after deleting the shown rows the filter would show nothing — remove it
        if !keepVisible { clearFilters(nil) }
    }
}

// MARK: - Recipe preview

@MainActor
final class RecipePreviewModel: ObservableObject {
    let recipe: Recipe
    let name: String
    let missing: [[String]]
    let skipped: [String]
    @Published var running = false
    @Published var error: String?
    var onApply: (() -> Void)?
    var onClose: (() -> Void)?

    init(recipe: Recipe, name: String, missing: [[String]], skipped: [String]) {
        self.recipe = recipe
        self.name = name
        self.missing = missing
        self.skipped = skipped
    }

    var canApply: Bool { !running && missing.allSatisfy(\.isEmpty) }
}

struct RecipePreviewView: View {
    @ObservedObject var model: RecipePreviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("list.bullet.rectangle", String(localized: "Apply Recipe “\(model.name)”"),
                   String(localized: "\(model.recipe.steps.count) steps are applied in this order — as one step that can be undone."))
            List {
                ForEach(Array(model.recipe.steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.summary).lineLimit(2)
                            if !model.missing[i].isEmpty {
                                Label(String(localized: "Missing: \(model.missing[i].joined(separator: ", "))"),
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 160, maxHeight: 320)
            if !model.skipped.isEmpty {
                Text("Not supported and skipped: \(model.skipped.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.missing.contains(where: { !$0.isEmpty }) {
                Text("This table lacks columns the recipe needs. Rename them, or apply the recipe to another file.")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let e = model.error {
                Label(e, systemImage: "xmark.octagon").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if model.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Apply") { model.onApply?() }.keyboardShortcut(.defaultAction).disabled(!model.canApply)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}

// MARK: - Expression filter

@MainActor
final class ExpressionFilterModel: ObservableObject {
    let columns: [(title: String, column: Int)]
    let input: PipelineInput
    let total: Int
    @Published var expression: String { didSet { schedule() } }
    @Published private(set) var error: String?
    @Published private(set) var count: Int?
    @Published private(set) var counting = false
    var onApply: ((RowExpression?) -> Void)?
    var onHelp: (() -> Void)?
    var onClose: (() -> Void)?
    private var parsed: RowExpression?
    private var work: DispatchWorkItem?
    private var token: CancelToken?
    let hadExpression: Bool

    init(columns: [(title: String, column: Int)], input: PipelineInput, total: Int, expression: String) {
        self.columns = columns
        self.input = input
        self.total = total
        self.expression = expression
        hadExpression = !expression.isEmpty
        schedule()
    }

    var titles: [String] { columns.map(\.title) }

    private func schedule() {
        work?.cancel()
        token?.cancel()
        count = nil
        let w = DispatchWorkItem { [weak self] in self?.update() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func update() {
        let text = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        counting = false
        guard !text.isEmpty else { parsed = nil; error = nil; return }
        do {
            parsed = try RowExpression(text, columns: columns)
            error = nil
        } catch {
            parsed = nil
            self.error = error.localizedDescription
            return
        }
        // count over all rows (other filters ignored), without sorting
        let inp = input.onlyExpression(parsed)
        let token = CancelToken()
        self.token = token
        counting = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Pipeline.run(inp, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.counting = false
                self.count = r.visible?.count ?? self.total
            }
        }
    }

    var canApply: Bool { parsed != nil && error == nil }

    /// `[Word]` that is no column title — GREL reads it as a list, so the filter silently matches
    /// nothing; most likely a typo in the title.
    var unknownColumns: [String] {
        guard let re = try? NSRegularExpression(pattern: #"\[([^\[\]",0-9][^\[\]",]*)\]"#) else { return [] }
        let ns = expression as NSString
        let known = Set(titles)
        return re.matches(in: expression, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
            .filter { !known.contains($0) }
    }

    func insert(_ title: String) {
        let ref = title.contains("]") ? "cells[\"\(title)\"].value" : "[\(title)]"
        expression += (expression.isEmpty || expression.hasSuffix(" ") ? "" : " ") + ref
    }
}

struct ExpressionFilterView: View {
    @ObservedObject var model: ExpressionFilterModel
    @FocusState private var focused: Bool

    private func apply() {
        guard model.canApply else { return }
        let text = model.expression.trimmingCharacters(in: .whitespacesAndNewlines)
        model.onApply?(try? RowExpression(text, columns: model.columns))
        model.onClose?()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("function", String(localized: "Filter by Expression"),
                   String(localized: "Shows the rows for which the GREL expression is true. Columns: [Title]; combine with && and ||."))
            TextField("Expression", text: $model.expression, prompt: Text(verbatim: "[City] == \"Köln\" && [Age].toNumber() > 30"),
                      axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(apply)
                .onAppear { focused = true }
            Menu("Insert Column") {
                ForEach(model.titles, id: \.self) { t in Button(t) { model.insert(t) } }
            }
            .fixedSize()
            Group {
                if let e = model.error {
                    Label(e, systemImage: "xmark.octagon").foregroundStyle(.red)
                } else if let u = model.unknownColumns.first {
                    Label("There is no column “\(u)”.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if model.counting {
                    Text("Counting…").foregroundStyle(.secondary)
                } else if let n = model.count {
                    Text("\(n.formatted()) of \(model.total.formatted()) rows match.")
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("GREL Help") { model.onHelp?() }
                if model.hadExpression {
                    Button("Remove Filter") {
                        model.onApply?(nil)
                        model.onClose?()
                    }
                }
                Spacer()
                Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Filter", action: apply)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canApply)
            }
        }
        .padding(16)
        .frame(width: 520)
    }
}
