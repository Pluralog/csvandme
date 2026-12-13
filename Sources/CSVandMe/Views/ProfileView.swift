import CMCore
import Charts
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

    /// Show rows (source rows, description), filter by value (source column, value), fix with GREL
    /// (view column, expression).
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

    /// Matching GREL expression to fix an issue.
    func fix(for issue: ProfileIssue) -> String? {
        switch issue.kind {
        case .edgeSpace, .doubleSpace: "value.trim().replace(/\\s+/, \" \")"
        case .lineBreak: "value.replace(/\\s*[\\r\\n]+\\s*/, \" \")"
        case .postalCode: issue.digits.map { "if(isNumeric(value.trim()), value.trim().padLeft(\($0)), value)" }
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
                header("chart.bar.doc.horizontal", String(localized: "Column Profile"),
                       model.isFiltered ? String(localized: "\(model.rows.count.formatted()) displayed rows (filter active)")
                                        : String(localized: "\(model.rows.count.formatted()) rows"))
                Spacer()
                Picker("Column:", selection: $model.selected) {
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
                Text("Click a value to filter by it; “Show Rows” hides all others.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { model.close() }.keyboardShortcut(.cancelAction)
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
                    stat(String(localized: "Type"), p.kind == .number ? String(localized: "Number") : p.kind == .date ? String(localized: "Date") : String(localized: "Text"))
                    stat(String(localized: "Filled"), "\(p.filled.formatted()) (\(pct(p.filled, p.rows)))")
                    stat(String(localized: "Empty"), "\(p.empty.formatted()) (\(pct(p.empty, p.rows)))")
                    stat(String(localized: "Distinct values"), p.distinct.formatted() + (p.isUnique ? String(localized: " · all unique") : ""))
                }
                if p.kind == .number {
                    GridRow {
                        stat(String(localized: "Minimum"), num(p.min))
                        stat(String(localized: "Maximum"), num(p.max))
                        stat(String(localized: "Sum"), num(p.sum))
                        stat(String(localized: "Mean / median"), "\(num(p.mean)) / \(num(p.median))")
                    }
                }
                GridRow {
                    stat(String(localized: "Length (characters)"), "\(p.lengthMin)–\(p.lengthMax), Ø \(p.lengthMean.formatted(.number.precision(.fractionLength(0...1))))")
                    stat(String(localized: "Readable as number"), pct(Int(p.numberShare * 1000), 1000))
                    stat(String(localized: "Readable as date"), pct(Int(p.dateShare * 1000), 1000))
                    Text("")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Issues").font(.headline)
                if p.issues.isEmpty {
                    Label("None found.", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
                ForEach(p.issues) { issue in
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(issue.title) — rows: \(issue.rows.count.formatted())").bold()
                            Text(issue.explanation).font(.caption).foregroundStyle(.secondary)
                            if !issue.examples.isEmpty {
                                Text(String(localized: "e.g. ") + issue.examples.map { "“\($0.prefix(40))”" }.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let expr = model.fix(for: issue), let c = model.column {
                            Button("Fix with GREL…") { model.onFix?(c.viewCol, expr) }
                        }
                        Button("Show Rows") {
                            model.onShowRows?(Set(issue.rows), "\(model.column?.title ?? ""): \(issue.title)")
                        }
                    }
                    .controlSize(.small)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.07)))
                }
            }

            distributions(p)

            VStack(alignment: .leading, spacing: 4) {
                Text("Most frequent values").font(.headline)
                let maxCount = p.top.first?.count ?? 1
                ForEach(Array(p.top.enumerated()), id: \.offset) { _, t in
                    Button {
                        if let c = model.column { model.onFilterValue?(c.id, t.value) }
                    } label: {
                        HStack(spacing: 8) {
                            Text(t.value.isEmpty ? String(localized: "(empty)") : t.value).lineLimit(1).frame(width: 300, alignment: .leading)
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

    /// Histogram (numbers), date range (dates) and text lengths.
    @ViewBuilder private func distributions(_ p: ColumnProfile) -> some View {
        if !p.histogram.isEmpty {
            chart(String(localized: "Distribution of the values"), p.histogram, caption: String(localized: "Each bar starts at the value below it."))
        }
        if !p.dateHistogram.isEmpty, let lo = p.dateMin, let hi = p.dateMax {
            chart(String(localized: "Date range"), p.dateHistogram,
                  caption: String(localized: "From \(dateText(lo)) to \(dateText(hi))"))
        }
        if p.lengths.count > 1 {
            chart(String(localized: "Length of the values (characters)"), p.lengths, caption: nil)
        }
    }

    private func dateText(_ t: Double) -> String {
        Date(timeIntervalSince1970: t).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: TimeZone(identifier: "UTC")!))
    }

    private func chart(_ title: String, _ bins: [ProfileBin], caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Chart(bins) { b in
                BarMark(x: .value(String(localized: "Range"), b.label), y: .value(String(localized: "Count"), b.count))
                    .foregroundStyle(Color.accentColor.opacity(0.6))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                    AxisValueLabel(collisionResolution: .greedy, orientation: .verticalReversed)
                }
            }
            .frame(height: 150)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}
