import CMCore
import SwiftUI

@MainActor
final class CompareModel: ObservableObject {
    struct Column: Identifiable {
        var id: String { title }
        let title: String
        let a: Int
        let b: Int
        var isKey: Bool
        var compare: Bool
    }

    let otherName: String
    let a: TableSnapshot
    let aRows: [Int32]
    let b: TableSnapshot
    let bRows: [Int32]
    let onlyHere: [String]
    let onlyThere: [String]
    @Published var columns: [Column] { didSet { result = nil } }
    @Published var options = DiffOptions() { didSet { result = nil } }
    @Published private(set) var result: TableDiffResult?
    @Published private(set) var running = false
    @Published var note: String?

    var onMark: ((TableDiffResult, [DiffColumn]) -> Void)?
    var onExport: ((_ rows: [[String]], _ suffix: String) -> Void)?
    var onExportOther: ((_ rows: [Int32]) -> Void)?
    var onClose: (() -> Void)?
    private var token: CancelToken?

    init(otherName: String, a: TableSnapshot, aTitles: [String], aRows: [Int32], b: TableSnapshot, bTitles: [String]) {
        self.otherName = otherName
        self.a = a
        self.aRows = aRows
        self.b = b
        bRows = (0..<Int32(b.rowCount)).map { $0 }
        var bIndex: [String: Int] = [:]
        for (i, t) in bTitles.enumerated() where bIndex[t] == nil { bIndex[t] = b.columns[i] }
        var cols: [Column] = []
        for (i, t) in aTitles.enumerated() {
            if let bc = bIndex[t], !cols.contains(where: { $0.title == t }) {
                cols.append(Column(title: t, a: a.columns[i], b: bc, isKey: false, compare: true))
            }
        }
        // guess the key: titles like “ID”, “Nr”, “Schlüssel”, otherwise none (row position)
        let keyWords = ["id", "nr", "nummer", "schlüssel", "key", "kennung", "ags", "code"]
        if let k = cols.firstIndex(where: { c in
            let t = c.title.lowercased()
            return keyWords.contains { t == $0 || t.hasSuffix("_" + $0) || t.hasSuffix(" " + $0) || t.hasPrefix($0 + "_") }
        }) {
            cols[k].isKey = true
            cols[k].compare = false
        }
        columns = cols
        onlyHere = aTitles.filter { bIndex[$0] == nil }
        let aSet = Set(aTitles)
        onlyThere = bTitles.filter { !aSet.contains($0) }
    }

    var keys: [DiffColumn] { columns.filter(\.isKey).map { DiffColumn(title: $0.title, a: $0.a, b: $0.b) } }
    var compared: [DiffColumn] { columns.filter { $0.compare && !$0.isKey }.map { DiffColumn(title: $0.title, a: $0.a, b: $0.b) } }

    func run() {
        token?.cancel()
        let token = CancelToken()
        self.token = token
        running = true
        note = nil
        let a = self.a, b = self.b, aRows = self.aRows, bRows = self.bRows, keys = self.keys, cols = compared, o = options
        DispatchQueue.global(qos: .userInitiated).async {
            let r = TableDiff.compare(a: a, aRows: aRows, b: b, bRows: bRows, keys: keys, columns: cols, options: o, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.running = false
                self.result = r
            }
        }
    }

    /// Examples of changed cells (key, column, here, there).
    var samples: [(String, String, String, String)] {
        guard let r = result else { return [] }
        let cols = compared
        var out: [(String, String, String, String)] = []
        for c in r.changed {
            for j in c.columns {
                let key = keys.isEmpty ? String(localized: "Row \(c.a + 1)") : keys.map { a.value(Int(c.a), $0.a) }.joined(separator: " | ")
                out.append((key, cols[j].title, a.value(Int(c.a), cols[j].a), b.value(Int(c.b), cols[j].b)))
                if out.count == 40 { return out }
            }
        }
        return out
    }

    func mark() {
        guard let r = result else { return }
        onMark?(r, compared)
        onClose?()
    }

    func exportReport() {
        guard let r = result else { return }
        onExport?(TableDiff.report(r, a: a, b: b, keys: keys, columns: compared), String(localized: "Comparison"))
    }

    func exportAdded() {
        guard let r = result, !r.added.isEmpty else { return }
        onExportOther?(r.added)
    }

    func close() {
        token?.cancel()
        onClose?()
    }
}

struct CompareView: View {
    @ObservedObject var model: CompareModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("arrow.left.arrow.right.square", String(localized: "Compare with File"),
                   String(localized: "This table (\(model.aRows.count.formatted()) rows) ↔ “\(model.otherName)” (\(model.bRows.count.formatted()) rows)"))
            if model.columns.isEmpty {
                Label("No common column titles — a comparison is only possible via columns with the same name.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                        GridRow {
                            Text("Common column").font(.caption.bold())
                            Text("Key").font(.caption.bold())
                            Text("Compare").font(.caption.bold())
                        }
                    }
                    ScrollView {
                        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                            ForEach($model.columns) { $c in
                                GridRow {
                                    Text(c.title).lineLimit(1).frame(width: 200, alignment: .leading)
                                    Toggle("", isOn: $c.isKey).labelsHidden()
                                    Toggle("", isOn: $c.compare).labelsHidden().disabled(c.isKey)
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: 190)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    Text(model.keys.isEmpty ? "Without key: rows are compared by position."
                         : "Rows are matched via “\(model.keys.map(\.title).joined(separator: " + "))”.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 330)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Ignore surrounding spaces", isOn: $model.options.trim)
                    Toggle("Ignore case", isOn: $model.options.ignoreCase)
                    if !model.onlyHere.isEmpty {
                        Text(String(localized: "Only here: ") + model.onlyHere.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if !model.onlyThere.isEmpty {
                        Text(String(localized: "Only there: ") + model.onlyThere.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }

            if model.running {
                HStack { ProgressView().controlSize(.small); Text("Comparing…").foregroundStyle(.secondary) }
            } else if let r = model.result {
                resultView(r)
            }
            if let note = model.note { Label(note, systemImage: "checkmark.circle").foregroundStyle(.secondary) }

            HStack {
                if let r = model.result, !r.isEqual {
                    Button("Export Report…") { model.exportReport() }
                    if !r.added.isEmpty { Button("Export New Rows…") { model.exportAdded() } }
                }
                Spacer()
                Button("Close") { model.close() }.keyboardShortcut(.cancelAction)
                if let r = model.result, !r.isEqual {
                    Button("Mark Differences") { model.mark() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Compare") { model.run() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.running || model.columns.isEmpty)
                }
            }
        }
        .padding(18)
        .frame(width: 720)
    }

    @ViewBuilder private func resultView(_ r: TableDiffResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if r.isEqual {
                Label("No differences in the compared columns.", systemImage: "checkmark.seal").foregroundStyle(.green)
            }
            HStack(spacing: 20) {
                count(String(localized: "Unchanged"), r.unchanged, .secondary)
                count(String(localized: "Changed"), r.changed.count, .blue, detail: String(localized: "\(r.changedCells.formatted()) cells"))
                count(String(localized: "Only here"), r.removed.count, .orange)
                count(String(localized: "Only in “\(model.otherName)”"), r.added.count, .green)
            }
            if r.duplicateKeysA + r.duplicateKeysB > 0 {
                Label("Key not unique: \(r.duplicateKeysA) duplicates here, \(r.duplicateKeysB) there — matched in order.",
                      systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            let samples = model.samples
            if !samples.isEmpty {
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("Key").font(.caption.bold())
                            Text("Column").font(.caption.bold())
                            Text("Here").font(.caption.bold())
                            Text("There").font(.caption.bold())
                        }
                        ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                            GridRow {
                                Text(s.0).lineLimit(1)
                                Text(s.1).lineLimit(1).foregroundStyle(.secondary)
                                Text(s.2.isEmpty ? "–" : s.2).lineLimit(1)
                                Text(s.3.isEmpty ? "–" : s.3).lineLimit(1).foregroundStyle(.blue)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 150)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                Text("“Mark Differences” colors changed cells blue (the tooltip shows the value there) and shows only changed rows and rows present only here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func count(_ label: String, _ n: Int, _ color: Color, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(n.formatted()).font(.title2.monospacedDigit().bold()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}
