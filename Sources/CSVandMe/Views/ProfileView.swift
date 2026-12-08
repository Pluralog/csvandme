import CMCore
import SwiftUI

@MainActor
final class ProfileModel: ObservableObject {
    struct Column: Identifiable, Hashable {
        let id: Int // Quellspalte
        let viewCol: Int
        let title: String
    }

    let columns: [Column]
    let input: PipelineInput
    let rows: [Int32]
    let isFiltered: Bool
    @Published var selected: Int { didSet { load() } }
    @Published private(set) var profiles: [Int: ColumnProfile] = [:]
    @Published private(set) var loading = false
    private var token: CancelToken?

    /// Zeilen zeigen (Quellzeilen, Beschreibung), Wert filtern (Quellspalte, Wert),
    /// mit GREL beheben (Ansichtsspalte, Ausdruck).
    var onShowRows: ((Set<Int32>, String) -> Void)?
    var onFilterValue: ((Int, String) -> Void)?
    var onFix: ((Int, String) -> Void)?
    var onClose: (() -> Void)?

    init(columns: [Column], selected: Int, input: PipelineInput, rows: [Int32], isFiltered: Bool) {
        self.columns = columns
        self.selected = selected
        self.input = input
        self.rows = rows
        self.isFiltered = isFiltered
        load()
    }

    var column: Column? { columns.first { $0.id == selected } }
    var profile: ColumnProfile? { profiles[selected] }

    private func load() {
        guard profiles[selected] == nil, let col = column else { return }
        token?.cancel()
        let token = CancelToken()
        self.token = token
        loading = true
        let input = self.input, rows = self.rows
        DispatchQueue.global(qos: .userInitiated).async {
            let p = ColumnProfiler.profile(input, rows: rows, column: col.id, title: col.title, cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let p else { return }
                self.loading = false
                self.profiles[col.id] = p
            }
        }
    }

    /// Passender GREL-Ausdruck zum Beheben einer Auffälligkeit.
    func fix(for issue: ProfileIssue) -> String? {
        switch issue.title {
        case "Leerzeichen am Anfang/Ende", "Doppelte Leerzeichen": "value.trim().replace(/\\s+/, \" \")"
        case "Zeilenumbruch in der Zelle": "value.replace(/\\s*[\\r\\n]+\\s*/, \" \")"
        case "Keine 5-stellige Postleitzahl": "if(isNumeric(value.trim()), value.trim().padLeft(5), value)"
        case "Abweichende Schreibweise": nil
        default: nil
        }
    }

    func close() {
        token?.cancel()
        onClose?()
    }
}

struct ProfileView: View {
    @ObservedObject var model: ProfileModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                header("chart.bar.doc.horizontal", "Spaltenprofil",
                       model.isFiltered ? "\(model.rows.count.formatted()) angezeigte Zeilen (Filter aktiv)"
                                        : "\(model.rows.count.formatted()) Zeilen")
                Spacer()
                Picker("Spalte:", selection: $model.selected) {
                    ForEach(model.columns) { Text($0.title).tag($0.id) }
                }
                .frame(maxWidth: 280)
            }
            Divider()
            ScrollView {
                if let p = model.profile {
                    details(p).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }.padding(40)
                }
            }
            .frame(height: 470)
            HStack {
                Text("Klick auf einen Wert filtert danach, „Zeilen zeigen“ blendet alle anderen aus.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Schließen") { model.close() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 760)
    }

    private func pct(_ n: Int, _ of: Int) -> String {
        of == 0 ? "–" : (Double(n) / Double(of)).formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func num(_ d: Double?) -> String {
        d.map { $0.formatted(.number.precision(.fractionLength(0...4))) } ?? "–"
    }

    @ViewBuilder private func details(_ p: ColumnProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow {
                    stat("Typ", p.kind == .number ? "Zahl" : p.kind == .date ? "Datum" : "Text")
                    stat("Gefüllt", "\(p.filled.formatted()) (\(pct(p.filled, p.rows)))")
                    stat("Leer", "\(p.empty.formatted()) (\(pct(p.empty, p.rows)))")
                    stat("Verschiedene Werte", p.distinct.formatted() + (p.isUnique ? " · alle eindeutig" : ""))
                }
                if p.kind == .number {
                    GridRow {
                        stat("Minimum", num(p.min))
                        stat("Maximum", num(p.max))
                        stat("Summe", num(p.sum))
                        stat("Mittelwert / Median", "\(num(p.mean)) / \(num(p.median))")
                    }
                }
                GridRow {
                    stat("Länge (Zeichen)", "\(p.lengthMin)–\(p.lengthMax), Ø \(p.lengthMean.formatted(.number.precision(.fractionLength(0...1))))")
                    stat("Als Zahl lesbar", pct(Int(p.numberShare * 1000), 1000))
                    stat("Als Datum lesbar", pct(Int(p.dateShare * 1000), 1000))
                    Text("")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Auffälligkeiten").font(.headline)
                if p.issues.isEmpty {
                    Label("Keine gefunden.", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
                ForEach(p.issues) { issue in
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(issue.title) — \(issue.rows.count.formatted()) \(issue.rows.count == 1 ? "Zeile" : "Zeilen")").bold()
                            Text(issue.explanation).font(.caption).foregroundStyle(.secondary)
                            if !issue.examples.isEmpty {
                                Text("z. B. " + issue.examples.map { "„\($0.prefix(40))“" }.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let expr = model.fix(for: issue), let c = model.column {
                            Button("Beheben mit GREL …") { model.onFix?(c.viewCol, expr) }
                        }
                        Button("Zeilen zeigen") {
                            model.onShowRows?(Set(issue.rows), "\(model.column?.title ?? ""): \(issue.title)")
                        }
                    }
                    .controlSize(.small)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.07)))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Häufigste Werte").font(.headline)
                let maxCount = p.top.first?.count ?? 1
                ForEach(Array(p.top.enumerated()), id: \.offset) { _, t in
                    Button {
                        if let c = model.column { model.onFilterValue?(c.id, t.value) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(t.value.isEmpty ? "(leer)" : t.value).lineLimit(1).frame(width: 300, alignment: .leading)
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.35))
                                    .frame(width: max(2, g.size.width * CGFloat(t.count) / CGFloat(maxCount)))
                            }
                            .frame(height: 10)
                            Text("\(t.count.formatted()) · \(pct(t.count, p.filled))").monospacedDigit()
                                .foregroundStyle(.secondary).frame(width: 120, alignment: .trailing)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}
