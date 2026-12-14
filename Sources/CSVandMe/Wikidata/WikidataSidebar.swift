import AppKit
import CMCore
import SwiftUI

/// State of the Wikidata sidebar (left): facets per Wikidata column.
@MainActor
final class WikidataPanelModel: ObservableObject {
    struct Column: Identifiable, Equatable {
        let id: Int        // Quellspalte
        let title: String
    }

    static let inlineKey = "wikidataInlineCandidates"

    /// Wikidata columns of the table (in view order)
    @Published private(set) var columns: [Column] = []
    /// columns with a visible facet card
    @Published private(set) var shown: [Int] = []
    @Published private(set) var facets: [Int: WDFacet] = [:]
    @Published private(set) var counts: [Int: WDFacetCounts] = [:]
    @Published var cursorColumnTitle: String?
    /// Source column with the cursor — its facet section is highlighted.
    @Published var cursorColumn: Int?
    @Published var inlineCandidates: Bool = UserDefaults.standard.object(forKey: inlineKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(inlineCandidates, forKey: Self.inlineKey)
            grid?.scheduleWikidataStats(delay: 0)
        }
    }
    @Published var inlineDisabledReason: String?
    /// Facet sections the user collapsed.
    @Published var collapsed = Set<Int>()

    weak var grid: GridViewController?
    /// cards removed by the user (not shown again automatically)
    private var removed = Set<Int>()

    var anyActive: Bool { facets.values.contains { $0.isActive } }

    func update(columns: [Column], counts: [Int: WDFacetCounts]) {
        if columns != self.columns { self.columns = columns }
        let ids = Set(columns.map(\.id))
        var s = shown.filter(ids.contains)
        for c in columns where !s.contains(c.id) && !removed.contains(c.id) { s.append(c.id) }
        if s != shown { shown = s }
        self.counts = counts
        // facets of vanished columns are dropped
        let stale = facets.keys.filter { !ids.contains($0) }
        if !stale.isEmpty {
            for k in stale { facets[k] = nil }
            grid?.applyWikidataFacets(facets)
        }
    }

    func title(_ c: Int) -> String { columns.first { $0.id == c }?.title ?? String(localized: "Column") }

    func setFacet(_ c: Int, _ f: WDFacet?) {
        facets[c] = (f?.isActive == true) ? f : nil
        grid?.applyWikidataFacets(facets)
    }

    func resetAll() {
        facets = [:]
        grid?.applyWikidataFacets(facets)
    }

    /// From “Remove All Filters”.
    func clearWithoutApplying() { facets = [:] }

    func remove(_ c: Int) {
        removed.insert(c)
        shown.removeAll { $0 == c }
        if facets[c] != nil { setFacet(c, nil) }
    }

    func add(_ c: Int) {
        removed.remove(c)
        if !shown.contains(c) { shown.append(c) }
    }

    func toggle(_ j: WDFacet.Judgment, in c: Int) {
        var f = facets[c] ?? WDFacet()
        var set = f.judgments ?? []
        if set.contains(j) { set.remove(j) } else { set.insert(j) }
        f.judgments = set.isEmpty ? nil : set
        setFacet(c, f)
    }

    func setScore(_ c: Int, _ range: ClosedRange<Double>?, includeNoScore: Bool) {
        var f = facets[c] ?? WDFacet()
        f.scoreRange = range
        f.includeNoScore = includeNoScore
        setFacet(c, f)
    }

    /// Selects the column in the table and scrolls to it (click on a facet's title).
    func reveal(_ c: Int) {
        guard let grid, let vc = grid.model.viewColumn(forSource: c) else { return }
        grid.setSelection { $0.selectColumns(vc...vc, rowCount: grid.model.rowCount) }
        grid.scrollColumnToVisible(vc)
        grid.view.window?.makeFirstResponder(grid.table)
    }

    /// Action for a specific column (like from the column header's context menu).
    func perform(_ action: (GridViewController) -> (Any?) -> Void, column c: Int?) {
        guard let grid else { return }
        var sender: Any? = nil
        if let c, let vc = grid.model.viewColumn(forSource: c) {
            let item = NSMenuItem()
            item.representedObject = vc
            sender = item
        }
        action(grid)(sender)
    }
}

/// The Wikidata sidebar (CSVandMe+): a standard source-list sidebar like Finder or Mail — the
/// commands in one “Actions” menu at the top, below it one collapsible section per Wikidata
/// column with its facets. Colors follow the app's highlight color (`Theme.accentSwiftUI`).
struct WikidataSidebarView: View {
    @ObservedObject var model: WikidataPanelModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                actionsMenu
                Spacer(minLength: 0)
                if model.anyActive {
                    Button("Reset All") { model.resetAll() }
                        .buttonStyle(.link)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.columns.isEmpty {
                        Text("No Wikidata column yet. Reconcile a column, then facets by judgment and score appear here.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.shown, id: \.self) { c in
                        FacetCard(model: model, column: c, expanded: expandedBinding(c))
                    }
                    let addable = model.columns.filter { !model.shown.contains($0.id) }
                    if !addable.isEmpty {
                        Menu("Add Facet") {
                            ForEach(addable) { c in Button(c.title) { model.add(c.id) } }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Options").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        Toggle("Show candidates in the table", isOn: $model.inlineCandidates)
                            .toggleStyle(.checkbox)
                        if let r = model.inlineDisabledReason {
                            Text(r).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .tint(Theme.accentSwiftUI)
        .frame(minWidth: 240)
    }

    private func expandedBinding(_ c: Int) -> Binding<Bool> {
        Binding(get: { !model.collapsed.contains(c) },
                set: { if $0 { model.collapsed.remove(c) } else { model.collapsed.insert(c) } })
    }

    /// All commands of the sidebar in one menu — they act on the column with the cursor.
    private var actionsMenu: some View {
        Menu {
            Section(model.cursorColumnTitle.map { String(localized: "Column “\($0)”") } ?? String(localized: "Reconcile")) {
                Button("Reconcile Column…") { model.perform(GridViewController.csvWikidataReconcile, column: nil) }
                Button("Reconcile via Identifier…") { model.perform(GridViewController.csvWikidataQuickReconcile, column: nil) }
                Button("Use Column with QIDs") { model.perform(GridViewController.csvWikidataFromIDs, column: nil) }
                Button("Add Values…") { model.perform(GridViewController.csvWikidataExtend, column: nil) }
            }
            Section("Selected Cells") {
                Button("Confirm Best Candidate") { model.perform(GridViewController.csvWikidataConfirmBest, column: nil) }
                Button("Mark as New Item") { model.perform(GridViewController.csvWikidataMarkNew, column: nil) }
                Button("Reset Reconciliation") { model.perform(GridViewController.csvWikidataReset, column: nil) }
                Button("All Unconfirmed in Column as New Item") { model.perform(GridViewController.csvWikidataMarkUnconfirmedNew, column: nil) }
            }
            Section("QuickStatements") {
                Button("QuickStatements Schema…") { model.perform(GridViewController.csvQuickStatementsSchema, column: nil) }
                Button("Export QuickStatements…") { model.perform(GridViewController.csvQuickStatementsExport, column: nil) }
            }
        } label: {
            Label("Actions", systemImage: "globe")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

/// One facet per Wikidata column on its own darker card: header, judgment checkboxes, score.
/// An active facet gets a border in the highlight color.
struct FacetCard: View {
    @ObservedObject var model: WikidataPanelModel
    let column: Int
    @Binding var expanded: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let active = model.facets[column]?.isActive == true
        VStack(alignment: .leading, spacing: 8) {
            FacetHeader(model: model, column: column, expanded: $expanded)
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    FacetRows(model: model, column: column)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(Color.black.opacity(scheme == .dark ? 0.24 : 0.055)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(active ? Theme.accentSwiftUI : Color.primary.opacity(0.08), lineWidth: active ? 1.5 : 1))
    }
}

/// Section header of a facet: column title (click = go to the column), active mark, menu with the
/// column's commands, and below it the same status bar as in the table's column header — so
/// several Wikidata columns can be told apart and matched to the table. The section of the column
/// with the cursor is marked in the highlight color.
struct FacetHeader: View {
    @ObservedObject var model: WikidataPanelModel
    let column: Int
    @Binding var expanded: Bool

    var body: some View {
        let active = model.facets[column]?.isActive == true
        let current = model.cursorColumn == column
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 12)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(current ? Theme.accentSwiftUI : Color.clear)
                    .frame(width: 3, height: 14)
                Button { model.reveal(column) } label: {
                    Text(model.title(column))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(current ? Theme.accentSwiftUI : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("Go to Column")
                if active {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(Theme.accentSwiftUI)
                        .help("Filtered")
                }
                Spacer(minLength: 4)
                Menu {
                    if active {
                        Button("Reset") { model.setFacet(column, nil) }
                        Divider()
                    }
                    Button("Go to Column") { model.reveal(column) }
                    Button("Continue Reconciliation…") { model.perform(GridViewController.csvWikidataReconcile, column: column) }
                    Button("Add Values…") { model.perform(GridViewController.csvWikidataExtend, column: column) }
                    Button("Show Unconfirmed") { model.perform(GridViewController.csvWikidataShowUnconfirmed, column: column) }
                    Button("All Unconfirmed as New Item") { model.perform(GridViewController.csvWikidataMarkUnconfirmedNew, column: column) }
                    Button("As Text (QID, Label)") { model.perform(GridViewController.csvWikidataAsText, column: column) }
                    Divider()
                    Button("Remove Facet") { model.remove(column) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            StatusProportionBar(counts: model.counts[column] ?? WDFacetCounts())
                .frame(height: 3)
        }
    }
}

/// Share of the statuses in a column — the same bar and order as in the table's column header.
struct StatusProportionBar: View {
    let counts: WDFacetCounts

    var body: some View {
        let parts: [(Int, WDCell.Status)] = [
            (counts.judgments[.matched] ?? 0, .matched), (counts.judgments[.new] ?? 0, .new),
            (counts.judgments[.candidates] ?? 0, .candidates), (counts.judgments[.pending] ?? 0, .pending),
            (counts.judgments[.none] ?? 0, .none),
        ]
        let total = parts.reduce(0) { $0 + $1.0 }
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    if p.0 > 0, total > 0 {
                        Rectangle()
                            .fill(Color(nsColor: WDColors.color(p.1)))
                            .frame(width: geo.size.width * CGFloat(p.0) / CGFloat(total))
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .quaternaryLabelColor))
            .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
    }
}

/// Rows of a facet section: one checkbox per judgment, then the score histogram.
struct FacetRows: View {
    @ObservedObject var model: WikidataPanelModel
    let column: Int
    @State private var lo: Double = 0
    @State private var hi: Double = 100
    @State private var includeNoScore = true

    private var facet: WDFacet { model.facets[column] ?? WDFacet() }
    private var counts: WDFacetCounts { model.counts[column] ?? WDFacetCounts() }

    var body: some View {
        Group {
            ForEach(WDFacet.Judgment.allCases) { j in
                let n = counts.judgments[j] ?? 0
                let selected = facet.judgments?.contains(j) == true
                if n > 0 || selected {
                    Toggle(isOn: Binding(get: { selected }, set: { _ in model.toggle(j, in: column) })) {
                        HStack(spacing: 6) {
                            statusDot(j)
                            Text(j.title)
                            Spacer(minLength: 4)
                            Text(n.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            scoreRow
        }
        .onAppear(perform: syncFromFacet)
        .onChange(of: model.facets[column]) { _, _ in syncFromFacet() }
    }

    @ViewBuilder private func statusDot(_ j: WDFacet.Judgment) -> some View {
        if let st = j.status {
            Circle().fill(Color(nsColor: WDColors.color(st))).frame(width: 7, height: 7)
        } else {
            Circle().stroke(Color.secondary).frame(width: 7, height: 7)
        }
    }

    @ViewBuilder private var scoreRow: some View {
        let total = counts.histogram.reduce(0, +)
        VStack(alignment: .leading, spacing: 6) {
            Text("Score of the best candidate").font(.callout).foregroundStyle(.secondary)
            if total == 0 {
                Text("No candidates with a score.").font(.callout).foregroundStyle(.tertiary)
            } else {
                Histogram(bins: counts.histogram, lo: lo, hi: hi) { a, b, done in
                    lo = a; hi = b
                    if done { applyScore() }
                }
                .frame(height: 44)
                .help("Drag across the bars to choose a range; double-click for all.")
                HStack {
                    Text("\(Int(min(lo, hi))) – \(Int(max(lo, hi)))").monospacedDigit()
                    Spacer()
                    Text(selectedCount == 1 ? String(localized: "1 cell") : String(localized: "\(selectedCount.formatted()) cells"))
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                Toggle("Without score (\(counts.noScore.formatted()))", isOn: $includeNoScore)
                    .toggleStyle(.checkbox)
                    .onChange(of: includeNoScore) { _, _ in applyScore() }
            }
        }
        .padding(.vertical, 2)
    }

    private func syncFromFacet() {
        lo = facet.scoreRange?.lowerBound ?? 0
        hi = facet.scoreRange?.upperBound ?? 100
        includeNoScore = facet.includeNoScore
    }

    private var selectedCount: Int {
        let a = Int(min(lo, hi)), b = Int(max(lo, hi))
        return counts.histogram[a...b].reduce(0, +)
    }

    private func applyScore() {
        if lo > hi { swap(&lo, &hi) }
        let full = lo <= 0 && hi >= 100
        model.setScore(column, full && includeNoScore ? nil : lo...hi, includeNoScore: includeNoScore)
    }
}

/// Bar per score (0…100), the chosen range in the highlight color. Dragging across the bars
/// chooses a range, a double-click selects everything.
struct Histogram: View {
    let bins: [Int]
    let lo: Double
    let hi: Double
    /// New range while dragging (`done` = false) and at the end (`done` = true).
    var onRange: ((Double, Double, Bool) -> Void)? = nil
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let maxN = max(1, bins.max() ?? 1)
                let w = size.width / CGFloat(bins.count)
                let a = min(lo, hi), b = max(lo, hi)
                if a > 0 || b < 100 {
                    let band = CGRect(x: CGFloat(a) * w, y: 0, width: CGFloat(b - a + 1) * w, height: size.height)
                    ctx.fill(Path(band), with: .color(Theme.accentSwiftUI.opacity(0.10)))
                }
                for (i, n) in bins.enumerated() where n > 0 {
                    // square-root scale: single outliers stay visible
                    let h = max(1, size.height * CGFloat((Double(n) / Double(maxN)).squareRoot()))
                    let r = CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w - 0.5), height: h)
                    let inside = Double(i) >= a && Double(i) <= b
                    ctx.fill(Path(r), with: .color(inside ? Theme.accentSwiftUI : .secondary.opacity(0.35)))
                }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let start = dragStart ?? score(g.startLocation.x, geo.size.width)
                    dragStart = start
                    let now = score(g.location.x, geo.size.width)
                    onRange?(min(start, now), max(start, now), false)
                }
                .onEnded { g in
                    let start = dragStart ?? score(g.startLocation.x, geo.size.width)
                    let now = score(g.location.x, geo.size.width)
                    dragStart = nil
                    onRange?(min(start, now), max(start, now), true)
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { onRange?(0, 100, true) })
        }
    }

    private func score(_ x: CGFloat, _ width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(Int(min(max(x / width, 0), 1) * 100))
    }
}
