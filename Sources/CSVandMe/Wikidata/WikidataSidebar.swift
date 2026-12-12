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
    @Published var inlineCandidates: Bool = UserDefaults.standard.object(forKey: inlineKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(inlineCandidates, forKey: Self.inlineKey)
            grid?.scheduleWikidataStats(delay: 0)
        }
    }
    @Published var inlineDisabledReason: String?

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

struct WikidataSidebarView: View {
    @ObservedObject var model: WikidataPanelModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Label("Wikidata", systemImage: "globe").font(.headline)

                section(String(localized: "Reconcile")) {
                    if let t = model.cursorColumnTitle {
                        Text("Column: \(t)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    action(String(localized: "Reconcile Column…"), "magnifyingglass") { model.perform(GridViewController.csvWikidataReconcile, column: nil) }
                    action(String(localized: "Reconcile via Identifier…"), "number") { model.perform(GridViewController.csvWikidataQuickReconcile, column: nil) }
                    action(String(localized: "Use Column with QIDs"), "q.circle") { model.perform(GridViewController.csvWikidataFromIDs, column: nil) }
                    action(String(localized: "Add Values…"), "plus.rectangle.on.rectangle") { model.perform(GridViewController.csvWikidataExtend, column: nil) }
                }

                section(String(localized: "Selected Cells")) {
                    action(String(localized: "Confirm Best Candidate"), "checkmark") { model.perform(GridViewController.csvWikidataConfirmBest, column: nil) }
                    action(String(localized: "Mark as New Item"), "plus.square") { model.perform(GridViewController.csvWikidataMarkNew, column: nil) }
                    action(String(localized: "Reset Reconciliation"), "arrow.uturn.backward") { model.perform(GridViewController.csvWikidataReset, column: nil) }
                    action(String(localized: "All Unconfirmed in Column as New Item"), "plus.square.on.square") { model.perform(GridViewController.csvWikidataMarkUnconfirmedNew, column: nil) }
                }

                section("QuickStatements") {
                    action(String(localized: "Schema…"), "list.bullet.rectangle") { model.perform(GridViewController.csvQuickStatementsSchema, column: nil) }
                    action(String(localized: "Export…"), "square.and.arrow.up") { model.perform(GridViewController.csvQuickStatementsExport, column: nil) }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Show candidates in the table", isOn: $model.inlineCandidates)
                        .controlSize(.small)
                    if let r = model.inlineDisabledReason {
                        Text(r).font(.caption2).foregroundStyle(.secondary)
                    }
                }

                Divider()
                HStack {
                    Text("Facets").font(.subheadline.bold())
                    Spacer()
                    if model.anyActive {
                        Button("Reset All") { model.resetAll() }.controlSize(.small)
                    }
                }
                if model.columns.isEmpty {
                    Text("No Wikidata column yet. Reconcile a column, then facets by judgment and score appear here.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.shown, id: \.self) { c in
                    FacetCard(model: model, column: c)
                }
                let addable = model.columns.filter { !model.shown.contains($0.id) }
                if !addable.isEmpty {
                    Menu("Add Facet") {
                        ForEach(addable) { c in Button(c.title) { model.add(c.id) } }
                    }
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            .padding(12)
        }
        .frame(minWidth: 240)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            content()
        }
    }

    private func action(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}

/// Card per column: judgment (status) and score (histogram + range).
struct FacetCard: View {
    @ObservedObject var model: WikidataPanelModel
    let column: Int
    @State private var lo: Double = 0
    @State private var hi: Double = 100
    @State private var includeNoScore = true
    @State private var expanded = true

    private var facet: WDFacet { model.facets[column] ?? WDFacet() }
    private var counts: WDFacetCounts { model.counts[column] ?? WDFacetCounts() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 10)
                }
                .buttonStyle(.plain)
                Text(model.title(column)).font(.callout.bold()).lineLimit(1)
                Spacer(minLength: 0)
                if facet.isActive {
                    Button("Reset") {
                        lo = 0; hi = 100; includeNoScore = true
                        model.setFacet(column, nil)
                    }
                    .buttonStyle(.link).font(.caption)
                }
                Menu {
                    Button("Continue Reconciliation…") { model.perform(GridViewController.csvWikidataReconcile, column: column) }
                    Button("Add Values…") { model.perform(GridViewController.csvWikidataExtend, column: column) }
                    Button("Show Unconfirmed") { model.perform(GridViewController.csvWikidataShowUnconfirmed, column: column) }
                    Button("All Unconfirmed as New Item") { model.perform(GridViewController.csvWikidataMarkUnconfirmedNew, column: column) }
                    Button("As Text (QID, Label)") { model.perform(GridViewController.csvWikidataAsText, column: column) }
                    Divider()
                    Button("Remove Facet") { model.remove(column) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            if expanded {
                judgmentList
                scoreFacet
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(facet.isActive ? Color.accentColor : Color(nsColor: .separatorColor)))
        .onAppear(perform: syncFromFacet)
        .onChange(of: model.facets[column]) { _, _ in syncFromFacet() }
    }

    private func syncFromFacet() {
        lo = facet.scoreRange?.lowerBound ?? 0
        hi = facet.scoreRange?.upperBound ?? 100
        includeNoScore = facet.includeNoScore
    }

    private var judgmentList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Judgment").font(.caption).foregroundStyle(.secondary)
            ForEach(WDFacet.Judgment.allCases) { j in
                let n = counts.judgments[j] ?? 0
                let selected = facet.judgments?.contains(j) == true
                if n > 0 || selected {
                    Button { model.toggle(j, in: column) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: selected ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                            if let st = j.status {
                                Circle().fill(Color(nsColor: WDColors.color(st))).frame(width: 7, height: 7)
                            } else {
                                Circle().stroke(Color.secondary).frame(width: 7, height: 7)
                            }
                            Text(j.title)
                            Spacer()
                            Text(n.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            }
        }
    }

    @ViewBuilder
    private var scoreFacet: some View {
        let total = counts.histogram.reduce(0, +)
        VStack(alignment: .leading, spacing: 4) {
            Text("Score of the best candidate").font(.caption).foregroundStyle(.secondary)
            if total == 0 {
                Text("No candidates with a score.").font(.caption).foregroundStyle(.tertiary)
            } else {
                Histogram(bins: counts.histogram, lo: lo, hi: hi)
                    .frame(height: 46)
                HStack {
                    Text("\(Int(lo)) – \(Int(hi))").font(.caption.monospacedDigit())
                    Spacer()
                    Text("\(selectedCount.formatted()) cells").font(.caption).foregroundStyle(.secondary)
                }
                Slider(value: $lo, in: 0...100, step: 1) { editing in if !editing { applyScore() } }
                    .controlSize(.mini)
                Slider(value: $hi, in: 0...100, step: 1) { editing in if !editing { applyScore() } }
                    .controlSize(.mini)
                Toggle("Without score (\(counts.noScore.formatted()))", isOn: $includeNoScore)
                    .controlSize(.small)
                    .onChange(of: includeNoScore) { _, _ in applyScore() }
            }
        }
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

/// Bar per score (0…100), chosen range in the accent color.
struct Histogram: View {
    let bins: [Int]
    let lo: Double
    let hi: Double

    var body: some View {
        Canvas { ctx, size in
            let maxN = max(1, bins.max() ?? 1)
            let w = size.width / CGFloat(bins.count)
            for (i, n) in bins.enumerated() where n > 0 {
                // square-root scale: single outliers stay visible
                let h = max(1, size.height * CGFloat((Double(n) / Double(maxN)).squareRoot()))
                let r = CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w - 0.5), height: h)
                let inside = Double(i) >= min(lo, hi) && Double(i) <= max(lo, hi)
                ctx.fill(Path(r), with: .color(inside ? .accentColor : .secondary.opacity(0.35)))
            }
            ctx.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.3)), lineWidth: 0.5)
        }
    }
}
