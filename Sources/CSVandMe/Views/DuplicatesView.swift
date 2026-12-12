import AppKit
import CMCore
import SwiftUI

@MainActor
final class DuplicatesModel: ObservableObject {
    struct Column: Identifiable {
        let id: Int // Quellspalte
        let title: String
        var selected: Bool
    }

    enum ExportScope: String, CaseIterable, Identifiable {
        case members, repeats
        var id: String { rawValue }
        var title: String {
            switch self {
            case .members: String(localized: "All affected rows (with first occurrence)")
            case .repeats: String(localized: "Only repetitions")
            }
        }
    }

    @Published var columns: [Column] { didSet { invalidate() } }
    @Published var options = DuplicateOptions() { didSet { invalidate() } }
    @Published var onlyVisible = false { didSet { invalidate() } }
    @Published var exportScope = ExportScope.members
    @Published private(set) var result: DuplicateResult?
    @Published private(set) var searching = false
    @Published private(set) var message: String?
    /// Feedback after the export.
    @Published var note: String?

    let isFiltered: Bool
    private let input: PipelineInput
    private let allRows: [Int32]
    private let visibleRows: [Int32]?
    private var token: CancelToken?

    /// Delete (source rows) or export (source rows in table order).
    var onDelete: ((IndexSet) -> Void)?
    var onExport: (([Int32]) -> Void)?
    var onClose: (() -> Void)?

    init(columns: [Column], input: PipelineInput, allRows: [Int32], visibleRows: [Int32]?) {
        self.columns = columns
        self.input = input
        self.allRows = allRows
        self.visibleRows = visibleRows
        isFiltered = visibleRows != nil
    }

    var selectedColumns: [Int] { columns.filter(\.selected).map(\.id) }

    func setAll(_ on: Bool) {
        for i in columns.indices { columns[i].selected = on }
    }

    private func invalidate() {
        token?.cancel()
        searching = false
        result = nil
        message = nil
    }

    func search() {
        invalidate()
        let cols = selectedColumns
        guard !cols.isEmpty else { message = String(localized: "Please choose at least one column."); return }
        let input = self.input, opts = options
        let rows = onlyVisible ? (visibleRows ?? allRows) : allRows
        let token = CancelToken()
        self.token = token
        searching = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Duplicates.find(input, rows: rows, columns: cols, options: opts, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.searching = false
                self.result = r
                if r.groupCount == 0 { self.message = String(localized: "No duplicates found.") }
            }
        }
    }

    var summary: String? {
        guard let r = result, r.groupCount > 0 else { return nil }
        let rows = r.repeats.count
        return String(localized: "Repeated rows: \(rows.formatted()) · groups: \(r.groupCount.formatted()) · rows affected: \(r.members.count.formatted())")
    }

    func deleteRepeats() {
        guard let r = result, !r.repeats.isEmpty else { return }
        var set = IndexSet()
        for row in r.repeats { set.insert(Int(row)) }
        onDelete?(set)
        onClose?()
    }

    func export() {
        guard let r = result else { return }
        onExport?(exportScope == .members ? r.members : r.repeats)
    }

    func close() {
        token?.cancel()
        onClose?()
    }
}

struct DuplicatesView: View {
    @ObservedObject var model: DuplicatesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "square.on.square")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find Duplicates").font(.headline)
                    Text("Rows count as equal if they match in all chosen columns.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Columns").font(.subheadline.bold())
                        Spacer()
                        Button("All") { model.setAll(true) }
                        Button("None") { model.setAll(false) }
                    }
                    .controlSize(.small)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach($model.columns) { $c in
                                Toggle(c.title, isOn: $c.selected)
                                    .toggleStyle(.checkbox)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                    .frame(height: 200)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                }
                .frame(width: 240)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Comparison").font(.subheadline.bold())
                    Picker("", selection: $model.options.match) {
                        ForEach(DuplicateMatch.ordered, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Fuzzy: “Smith, Anna” = “anna SMITH”. Same sound: “Smith” = “Smyth” (Soundex), “Meier” = “Mayr” (Cologne phonetics).")
                    Toggle("Ignore case", isOn: $model.options.ignoreCase)
                        .disabled(model.options.match != .exact)
                    Toggle("Ignore spaces", isOn: $model.options.trim)
                        .help("Surrounding and double spaces don't count")
                        .disabled(model.options.match != .exact)
                    Toggle("Empty rows are not duplicates", isOn: $model.options.skipEmpty)
                        .help("Rows that are empty in all chosen columns")
                    if model.isFiltered {
                        Toggle("Only displayed rows (filter)", isOn: $model.onlyVisible)
                    }
                }
                .toggleStyle(.checkbox)
            }

            resultView

            HStack {
                if model.result?.groupCount ?? 0 > 0 {
                    Picker("Export:", selection: $model.exportScope) {
                        ForEach(DuplicatesModel.ExportScope.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    Button("Export…") { model.export() }
                }
                Spacer()
                Button("Close") { model.close() }
                    .keyboardShortcut(.cancelAction)
                if model.result?.groupCount ?? 0 > 0 {
                    Button("Delete Repetitions") { model.deleteRepeats() }
                        .help("Deletes every repetition, the first occurrence stays (undo with ⌘Z)")
                } else {
                    Button("Search") { model.search() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.searching || model.selectedColumns.isEmpty)
                }
            }
        }
        .padding(18)
        .frame(width: 640)
    }

    @ViewBuilder private var resultView: some View {
        if let note = model.note {
            Label(note, systemImage: "checkmark.circle").foregroundStyle(.secondary)
        }
        if model.searching {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Searching…").foregroundStyle(.secondary)
            }
        } else if let message = model.message {
            Text(message).foregroundStyle(.secondary)
        } else if let summary = model.summary, let r = model.result {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("Count").font(.caption.bold()).foregroundStyle(.secondary)
                            Text("Values").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        ForEach(Array(r.largest.enumerated()), id: \.offset) { _, g in
                            GridRow {
                                Text("\(g.count.formatted())×").monospacedDigit().foregroundStyle(.secondary)
                                Text(g.values.map { $0.isEmpty ? "–" : $0 }.joined(separator: " · "))
                                    .lineLimit(1).truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 160)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                if r.groupCount > r.largest.count {
                    Text("The \(r.largest.count) largest groups.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
