import AppKit
import CMCore
import SwiftUI

/// Phase 6: cell detail view (long text, indented JSON), row bookmarks and “Row as Form”.
extension GridViewController {
    // MARK: Cell detail

    @objc func csvShowCellDetail(_ sender: Any?) {
        endEditing(commit: true)
        guard let p = selection.cursor, p.col < model.columnCount else { NSSound.beep(); return }
        let raw = cellValue(p.row, p.col)
        let title = isNewRow(p.row)
            ? String(localized: "\(model.header(p.col)), new row")
            : String(localized: "\(model.header(p.col)), row \(p.row + 1)")
        let vm = CellDetailModel(title: title, value: raw, editable: !isNewRow(p.row))
        let host = NSHostingController(rootView: CellDetailView(model: vm))
        let model = self.model
        let src = (row: model.sourceRow(min(p.row, max(0, model.rowCount - 1))), col: model.sourceColumn(p.col))
        vm.onApply = { [weak self] value in
            guard let self, self.model === model, value != raw else { return }
            self.document.setCells([(src.row, src.col, value)], actionName: String(localized: "Edit Cell"))
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        presentSheet(host)
    }

    // MARK: Bookmarks

    private var bookmarkTargetRows: IndexSet {
        let rows = selectedDataRows
        if !rows.isEmpty { return rows }
        if let c = selection.cursor, c.row < model.rowCount { return IndexSet(integer: c.row) }
        return IndexSet()
    }

    func isBookmarked(viewRow r: Int) -> Bool {
        !document.bookmarks.isEmpty && r < model.rowCount && document.bookmarks.contains(model.sourceRow(r))
    }

    /// Bookmark the selected rows — or remove the bookmarks if all of them already have one.
    @objc func csvToggleBookmark(_ sender: Any?) {
        let rows = bookmarkTargetRows.map(model.sourceRow)
        guard !rows.isEmpty else { NSSound.beep(); return }
        if rows.allSatisfy(document.bookmarks.contains) {
            document.bookmarks.subtract(rows)
        } else {
            document.bookmarks.formUnion(rows)
        }
        document.grids.forEach { $0.ruler.needsDisplay = true }
    }

    @objc func csvNextBookmark(_ sender: Any?) { jumpToBookmark(forward: true) }
    @objc func csvPreviousBookmark(_ sender: Any?) { jumpToBookmark(forward: false) }

    private func jumpToBookmark(forward: Bool) {
        guard !document.bookmarks.isEmpty, model.rowCount > 0 else { NSSound.beep(); return }
        let n = model.rowCount
        let start = min(selection.cursor?.row ?? (forward ? -1 : n), n)
        let col = selection.cursor?.col ?? 0
        // from the cursor on, wrapping around at the end (like Find Next)
        for i in 1...n {
            let r = forward ? (start + i) % n : ((start - i) % n + n) % n
            if r >= 0 && document.bookmarks.contains(model.sourceRow(r)) {
                setSelection { $0.select(CellPos(row: r, col: col)) }
                return
            }
        }
        NSSound.beep() // bookmarked rows are filtered out
    }

    @objc func csvShowBookmarkedRows(_ sender: Any?) {
        guard !document.bookmarks.isEmpty else { NSSound.beep(); return }
        showOnlyRows(Set(document.bookmarks.map(Int32.init)), title: String(localized: "Bookmarked rows"))
    }

    @objc func csvClearBookmarks(_ sender: Any?) {
        document.bookmarks = []
        document.grids.forEach { $0.ruler.needsDisplay = true }
    }

    // MARK: Row as form

    @objc func csvShowRowForm(_ sender: Any?) {
        endEditing(commit: true)
        guard model.rowCount > 0 else { NSSound.beep(); return }
        let row = min(selection.cursor?.row ?? 0, model.rowCount - 1)
        let vm = RowFormModel()
        let host = NSHostingController(rootView: RowFormView(model: vm))
        let model = self.model
        vm.rowCount = { [weak self] in self?.model.rowCount ?? 0 }
        vm.load = { [weak self] r in
            guard let self, self.model === model, r < model.rowCount else { return [] }
            let src = model.sourceRow(r)
            return model.columns.enumerated().map { (vc, sc) in
                let raw = model.sourceValue(src, sc)
                let wd = WDCell.isCell(raw)
                return RowFormModel.Field(column: sc, title: model.header(vc), value: wd ? CellDisplay.text(raw) : raw,
                                          original: raw, readOnly: wd)
            }
        }
        vm.commit = { [weak self] r, fields in
            guard let self, self.model === model, r < model.rowCount else { return }
            let src = model.sourceRow(r)
            let changes = fields.filter { !$0.readOnly && $0.value != $0.original }.map { (row: src, col: $0.column, value: Optional($0.value)) }
            self.document.setCells(changes, actionName: String(localized: "Edit Row"))
        }
        vm.onRow = { [weak self] r in
            guard let self else { return }
            let col = self.selection.cursor?.col ?? 0
            self.setSelection { $0.select(CellPos(row: r, col: col)) }
        }
        vm.onClose = { [weak self, weak host] in if let host { self?.dismiss(host) } }
        vm.go(to: row)
        presentSheet(host)
    }
}

// MARK: - Cell detail sheet

@MainActor
final class CellDetailModel: ObservableObject {
    let title: String
    let original: String
    let editable: Bool
    /// The value is a JSON object/array (indenting is offered).
    let isJSON: Bool
    @Published var text: String
    @Published var indented: Bool {
        didSet {
            guard indented != oldValue else { return }
            if indented, let p = PrettyJSON.format(text) { text = p } else if !indented, let c = PrettyJSON.compact(text) { text = c }
        }
    }
    var onApply: ((String) -> Void)?
    var onClose: (() -> Void)?

    init(title: String, value: String, editable: Bool) {
        self.title = title
        original = value
        self.editable = editable
        let pretty = PrettyJSON.format(value)
        isJSON = pretty != nil
        text = pretty ?? value
        indented = pretty != nil
    }

    /// Indented JSON goes back into the cell on one line, as it was (unless it had line breaks).
    var result: String {
        if isJSON && indented && !original.contains("\n"), let c = PrettyJSON.compact(text) { return c }
        return text
    }

    var counts: String {
        let lines = text.isEmpty ? 0 : text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return String(localized: "\(text.count.formatted()) characters · \(words.formatted()) words · \(lines.formatted()) lines")
    }

    var jsonProblem: Bool { isJSON && indented && PrettyJSON.compact(text) == nil }
}

struct CellDetailView: View {
    @ObservedObject var model: CellDetailModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.title).font(.headline).lineLimit(1)
                Spacer()
                if model.isJSON {
                    Toggle("Indent JSON", isOn: $model.indented).toggleStyle(.switch).controlSize(.small)
                }
            }
            TextEditor(text: $model.text)
                .font(model.isJSON ? .system(.body, design: .monospaced) : .body)
                .disabled(!model.editable)
                .frame(minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
            HStack {
                Text(model.counts).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if model.jsonProblem {
                    Label("No longer valid JSON — saved as typed.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.text, forType: .string)
                }
                if model.editable {
                    Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                    Button("Apply") {
                        model.onApply?(model.result)
                        model.onClose?()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.result == model.original)
                } else {
                    Button("Close") { model.onClose?() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 640, height: 460)
    }
}

// MARK: - Row form sheet

@MainActor
final class RowFormModel: ObservableObject {
    struct Field: Identifiable {
        var id: Int { column }
        let column: Int
        let title: String
        var value: String
        let original: String
        let readOnly: Bool
    }

    @Published var row = 0
    @Published var fields: [Field] = []
    @Published var filter = ""
    var rowCount: () -> Int = { 0 }
    var load: (Int) -> [Field] = { _ in [] }
    var commit: (Int, [Field]) -> Void = { _, _ in }
    var onRow: ((Int) -> Void)?
    var onClose: (() -> Void)?

    var hasChanges: Bool { fields.contains { !$0.readOnly && $0.value != $0.original } }

    /// Saves the current row's changes, then shows another row.
    func go(to r: Int) {
        if hasChanges { commit(row, fields) }
        let n = rowCount()
        guard n > 0 else { onClose?(); return }
        row = min(max(0, r), n - 1)
        fields = load(row)
        onRow?(row)
    }

    func save() {
        if hasChanges { commit(row, fields) }
        fields = load(row)
    }

    var shownIndices: [Int] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(fields.indices) }
        return fields.indices.filter {
            fields[$0].title.localizedCaseInsensitiveContains(q) || fields[$0].value.localizedCaseInsensitiveContains(q)
        }
    }
}

struct RowFormView: View {
    @ObservedObject var model: RowFormModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { model.go(to: model.row - 1) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .disabled(model.row == 0)
                    .help("Previous Row (⌘↑)")
                Button { model.go(to: model.row + 1) } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .disabled(model.row + 1 >= model.rowCount())
                    .help("Next Row (⌘↓)")
                Text("Row \(model.row + 1) of \(model.rowCount().formatted())")
                    .font(.headline).monospacedDigit()
                Spacer()
                TextField("Find Field", text: $model.filter, prompt: Text("Find column or value"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    ForEach(model.shownIndices, id: \.self) { i in
                        GridRow {
                            Text(model.fields[i].title)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .frame(width: 170, alignment: .trailing)
                                .help(model.fields[i].title)
                            TextField("", text: $model.fields[i].value, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(1...6)
                                .disabled(model.fields[i].readOnly)
                                .overlay(alignment: .trailing) {
                                    if model.fields[i].value != model.fields[i].original && !model.fields[i].readOnly {
                                        Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(.trailing, -10)
                                    }
                                }
                        }
                    }
                }
                .padding(.trailing, 14)
                .padding(.vertical, 4)
            }
            .frame(minHeight: 240, idealHeight: 420, maxHeight: 560)
            HStack {
                Text("Changes are saved when you move to another row or click Done — one undo step per row.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    model.save()
                    model.onClose?()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 620)
    }
}
