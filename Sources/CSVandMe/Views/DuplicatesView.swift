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
            case .members: "Alle betroffenen Zeilen (mit erstem Vorkommen)"
            case .repeats: "Nur Wiederholungen"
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
    /// Rückmeldung nach dem Export.
    @Published var note: String?

    let isFiltered: Bool
    private let input: PipelineInput
    private let allRows: [Int32]
    private let visibleRows: [Int32]?
    private var token: CancelToken?

    /// Löschen (Quellzeilen) bzw. Exportieren (Quellzeilen in Tabellenreihenfolge).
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
        guard !cols.isEmpty else { message = "Bitte mindestens eine Spalte wählen."; return }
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
                if r.groupCount == 0 { self.message = "Keine Duplikate gefunden." }
            }
        }
    }

    var summary: String? {
        guard let r = result, r.groupCount > 0 else { return nil }
        let rows = r.repeats.count
        return "\(rows.formatted()) \(rows == 1 ? "Zeile wiederholt" : "Zeilen wiederholen") eine frühere Zeile — "
            + "\(r.groupCount.formatted()) \(r.groupCount == 1 ? "Gruppe" : "Gruppen"), "
            + "\(r.members.count.formatted()) Zeilen betroffen."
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
                    Text("Duplikate suchen").font(.headline)
                    Text("Zeilen gelten als gleich, wenn sie in allen gewählten Spalten übereinstimmen.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Spalten").font(.subheadline.bold())
                        Spacer()
                        Button("Alle") { model.setAll(true) }
                        Button("Keine") { model.setAll(false) }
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
                    Text("Vergleich").font(.subheadline.bold())
                    Picker("", selection: $model.options.match) {
                        ForEach(DuplicateMatch.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Unscharf: „Müller, Anna“ = „anna MÜLLER“. Gleicher Klang: „Meier“ = „Mayr“.")
                    Toggle("Groß-/Kleinschreibung ignorieren", isOn: $model.options.ignoreCase)
                        .disabled(model.options.match != .exact)
                    Toggle("Leerzeichen ignorieren", isOn: $model.options.trim)
                        .help("Leerzeichen am Rand und doppelte Leerzeichen zählen nicht")
                        .disabled(model.options.match != .exact)
                    Toggle("Leere Zeilen nicht als Duplikat", isOn: $model.options.skipEmpty)
                        .help("Zeilen, die in allen gewählten Spalten leer sind")
                    if model.isFiltered {
                        Toggle("Nur angezeigte Zeilen (Filter)", isOn: $model.onlyVisible)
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
                    Button("Exportieren …") { model.export() }
                }
                Spacer()
                Button("Schließen") { model.close() }
                    .keyboardShortcut(.cancelAction)
                if model.result?.groupCount ?? 0 > 0 {
                    Button("Wiederholungen löschen") { model.deleteRepeats() }
                        .help("Löscht jede Wiederholung, das erste Vorkommen bleibt (widerrufbar mit ⌘Z)")
                } else {
                    Button("Suchen") { model.search() }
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
                Text("Suche …").foregroundStyle(.secondary)
            }
        } else if let message = model.message {
            Text(message).foregroundStyle(.secondary)
        } else if let summary = model.summary, let r = model.result {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("Anzahl").font(.caption.bold()).foregroundStyle(.secondary)
                            Text("Werte").font(.caption.bold()).foregroundStyle(.secondary)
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
                    Text("Die \(r.largest.count) größten Gruppen.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
