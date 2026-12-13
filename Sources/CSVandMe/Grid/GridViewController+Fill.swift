import AppKit
import CMCore
import SwiftUI

/// Edit → Fill Down / Fill Series / Fill Cells… (Phase 6). All fills work on the selected cells of
/// the visible rows, column by column from the top, and are one undo step each.
extension GridViewController {
    /// Rows (view, data rows only) and columns of each selected rectangle.
    private var fillBlocks: [(rows: ClosedRange<Int>, cols: ClosedRange<Int>)] {
        selection.ranges.compactMap { rr in
            let last = min(rr.rows.upperBound, model.rowCount - 1)
            guard rr.rows.lowerBound <= last else { return nil }
            return (rr.rows.lowerBound...last, rr.cols)
        }
    }

    /// Excel's ⌘D: the top row of the selection is copied into the rows below. With a single
    /// selected row, the row above is copied into it.
    @objc func csvFillDown(_ sender: Any?) {
        endEditing(commit: true)
        var changes: [(row: Int, col: Int, value: String?)] = []
        var seen = Set<Int64>()
        for b in fillBlocks {
            var top = b.rows.lowerBound
            var first = top + 1
            if b.rows.count == 1 {
                guard top > 0 else { continue }
                top -= 1
                first = b.rows.lowerBound
            }
            guard first <= b.rows.upperBound else { continue }
            for c in b.cols where c < model.columnCount {
                let v = model.value(top, c)
                let sc = model.sourceColumn(c)
                for r in first...b.rows.upperBound where seen.insert(Int64(r) << 20 | Int64(c)).inserted {
                    if model.value(r, c) != v { changes.append((model.sourceRow(r), sc, v)) }
                }
            }
        }
        guard !changes.isEmpty else { NSSound.beep(); return }
        document.setCells(changes, actionName: String(localized: "Fill Down"))
    }

    /// Continues the filled cells at the top of each selected column into the empty ones below:
    /// numbers by their step, dates by days or months, “Item 7” → “Item 8”, other values repeat.
    @objc func csvFillSeries(_ sender: Any?) {
        endEditing(commit: true)
        let numbers = NumberParser(dialect: model.dialect)
        var changes: [(row: Int, col: Int, value: String?)] = []
        for b in fillBlocks {
            let rows = Array(b.rows)
            for c in b.cols where c < model.columnCount {
                var seed: [String] = []
                for r in rows {
                    let v = model.value(r, c)
                    if v.isEmpty { break }
                    seed.append(v)
                }
                // completely filled: the first two values define the series, the rest is replaced
                if seed.count == rows.count { seed = Array(seed.prefix(min(2, rows.count))) }
                guard !seed.isEmpty, seed.count < rows.count else { continue }
                let values = FillSeries.continued(seed, count: rows.count - seed.count, numbers: numbers)
                let sc = model.sourceColumn(c)
                for (i, r) in rows.dropFirst(seed.count).enumerated() where model.value(r, c) != values[i] {
                    changes.append((model.sourceRow(r), sc, values[i]))
                }
            }
        }
        guard !changes.isEmpty else { NSSound.beep(); return }
        document.setCells(changes, actionName: String(localized: "Fill Series"))
    }

    /// Fill the selected cells with one value or with running numbers.
    @objc func csvFillCells(_ sender: Any?) {
        endEditing(commit: true)
        let blocks = fillBlocks
        guard !blocks.isEmpty else { NSSound.beep(); return }
        let count = blocks.reduce(0) { $0 + $1.rows.count * $1.cols.count }
        let numbers = NumberParser(dialect: model.dialect)
        let vm = FillCellsModel(cellCount: count, rowCount: blocks.map(\.rows.count).max() ?? 0, numbers: numbers)
        let host = NSHostingController(rootView: FillCellsView(model: vm))
        let model = self.model
        vm.onApply = { [weak self] in
            guard let self, self.model === model else { return }
            var changes: [(row: Int, col: Int, value: String?)] = []
            var seen = Set<Int64>()
            for b in blocks {
                let values = vm.values(count: b.rows.count)
                for c in b.cols where c < model.columnCount {
                    let sc = model.sourceColumn(c)
                    for (i, r) in b.rows.enumerated() where seen.insert(Int64(r) << 20 | Int64(c)).inserted {
                        if model.value(r, c) != values[i] { changes.append((model.sourceRow(r), sc, values[i])) }
                    }
                }
            }
            self.document.setCells(changes, actionName: String(localized: "Fill Cells"))
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }
}

// MARK: - Fill Cells sheet

@MainActor
final class FillCellsModel: ObservableObject {
    enum Mode: Hashable { case constant, numbering }
    let cellCount: Int
    let rowCount: Int
    let numbers: NumberParser
    @Published var mode: Mode = .constant
    @Published var text = ""
    @Published var start = "1"
    @Published var step = "1"
    @Published var width = 0
    var onApply: (() -> Void)?
    var onClose: (() -> Void)?

    init(cellCount: Int, rowCount: Int, numbers: NumberParser) {
        self.cellCount = cellCount
        self.rowCount = rowCount
        self.numbers = numbers
    }

    private func number(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return numbers.parse(t) ?? NumberParser(localeIdentifier: "en_US").parse(t)
    }

    var canApply: Bool {
        mode == .constant || (number(start) != nil && number(step) != nil)
    }

    /// Values for one column of `count` rows.
    func values(count: Int) -> [String] {
        switch mode {
        case .constant:
            return Array(repeating: text, count: count)
        case .numbering:
            guard let a = number(start), let s = number(step) else { return Array(repeating: "", count: count) }
            let decimals = max(FillSeries.decimalPlaces(start, numbers: numbers), FillSeries.decimalPlaces(step, numbers: numbers))
            return FillSeries.numbering(start: a, step: s, count: count, decimals: decimals, width: width, numbers: numbers)
        }
    }

    var preview: String {
        let v = values(count: min(4, max(1, rowCount)))
        return v.map { $0.isEmpty ? String(localized: "(empty)") : $0 }.joined(separator: ", ") + (rowCount > 4 ? ", …" : "")
    }
}

struct FillCellsView: View {
    @ObservedObject var model: FillCellsModel
    @FocusState private var focused: Bool

    private func apply() {
        guard model.canApply else { return }
        model.onApply?()
        model.onClose?()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("square.and.pencil", String(localized: "Fill Cells"),
                   String(localized: "\(model.cellCount.formatted()) selected cells in the visible rows, each column from the top."))
            Picker("Fill with", selection: $model.mode) {
                Text("One value").tag(FillCellsModel.Mode.constant)
                Text("Running numbers").tag(FillCellsModel.Mode.numbering)
            }
            .pickerStyle(.segmented)
            Form {
                if model.mode == .constant {
                    TextField("Value", text: $model.text, prompt: Text("empty clears the cells"))
                        .focused($focused)
                        .onSubmit(apply)
                } else {
                    TextField("Start", text: $model.start).focused($focused).onSubmit(apply)
                    TextField("Step", text: $model.step).onSubmit(apply)
                    Stepper(value: $model.width, in: 0...12) {
                        Text(model.width == 0 ? String(localized: "Leading zeros: none")
                                              : String(localized: "Leading zeros: \(model.width) digits"))
                    }
                }
            }
            .onAppear { DispatchQueue.main.async { focused = true } }
            Text("Preview: \(model.preview)")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            footer(apply: String(localized: "Fill"), canApply: model.canApply, apply: apply, close: { model.onClose?() })
        }
        .padding(16)
        .frame(width: 440)
    }
}
