import CMCore
import SwiftUI

/// Status bar: selection statistics on the left, rows/progress/format on the right.
struct StatusBarView: View {
    @ObservedObject var state: DocumentState
    @AppStorage("statsCharacters") private var showChars = true
    @AppStorage("statsWords") private var showWords = true
    @AppStorage("statsSum") private var showSum = true
    @AppStorage("statsMean") private var showMean = true
    @AppStorage("statsMedian") private var showMedian = true
    @AppStorage("statsMinMax") private var showMinMax = false
    @AppStorage("statsQuartiles") private var showQuartiles = false
    @AppStorage("statsDistinct") private var showDistinct = false

    var body: some View {
        HStack(spacing: 12) {
            statsText
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if let busy = state.busy {
                HStack(spacing: 6) {
                    if let p = state.progress {
                        ProgressView(value: p).progressViewStyle(.linear).frame(width: 80)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                    Text(busy)
                }
                .foregroundStyle(.secondary)
            }
            if state.changedOnDisk {
                Button {
                    state.reloadFromDisk?()
                } label: {
                    Label("Changed on disk — Reload", systemImage: "arrow.clockwise.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Another program changed the file. Reloading discards the changes in this window.")
            }
            if let s = state.structure, s.hasIssues {
                Button {
                    state.showStructure?()
                } label: {
                    Label("Structure problems", systemImage: "exclamationmark.triangle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
                .help("Rows with a different number of fields, an unclosed quote, mixed line endings or NUL bytes — click for details.")
            }
            if let note = state.filterNote {
                Text(note).foregroundStyle(Theme.accentSwiftUI).lineLimit(1)
            }
            Text(rowsText)
                .foregroundStyle(state.hasActiveFilter ? Theme.accentSwiftUI : .secondary)
                .monospacedDigit()
            Button {
                state.toggleInspector?()
            } label: {
                Text(formatText)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show import options (⌥⌘I)")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var formatText: String {
        if !state.isText, state.sheetNames.count > 1, state.sheet < state.sheetNames.count {
            return state.sheetNames[state.sheet] + " · " + (state.dialect.hasHeader ? String(localized: "Header row") : String(localized: "no header row"))
        }
        if !state.isText { return state.dialect.hasHeader ? String(localized: "Header row") : String(localized: "no header row") }
        return state.dialect.summary
    }

    private var rowsText: String {
        let f = { (n: Int) in n.formatted(.number.locale(Locale.current)) }
        let cols = String(localized: "\(f(state.columns)) columns") + (state.hiddenColumns > 0 ? String(localized: " (\(f(state.hiddenColumns)) hidden)") : "")
        if state.visibleRows != state.totalRows {
            return String(localized: "\(f(state.visibleRows)) of \(f(state.totalRows)) rows · \(cols)")
        }
        return String(localized: "\(f(state.totalRows)) rows · \(cols)")
    }

    @ViewBuilder private var statsText: some View {
        if state.statsPending {
            Text("Calculating…").foregroundStyle(.secondary)
        } else if let s = state.stats {
            statsLine(s)
                .foregroundStyle(.primary)
                .help(incompleteHelp(s) ?? "")
        } else {
            Text(" ")
        }
    }

    /// Filled cells that are not numbers are missing from Σ/Ø/median — then an orange warning sign
    /// precedes each calculation (empty cells change nothing).
    private func isIncomplete(_ s: SelectionStats) -> Bool { s.numbers > 0 && s.numbers < s.filled }

    private func incompleteHelp(_ s: SelectionStats) -> String? {
        guard isIncomplete(s) else { return nil }
        let n = s.filled - s.numbers
        let cells = n == 1 ? String(localized: "1 filled cell is") : String(localized: "\(n.formatted(.number.locale(Locale.current))) filled cells are")
        return String(localized: "\(cells) not a number and missing from sum, average and median. Is the language in the inspector (⌥⌘I) correct?")
    }

    private func statsLine(_ s: SelectionStats) -> Text {
        let loc = Locale.current
        let int = { (n: Int) in n.formatted(.number.locale(loc)) }
        let dbl = { (d: Double) in d.formatted(.number.precision(.fractionLength(0...4)).locale(loc)) }
        let warn = isIncomplete(s)
            ? Text("\(Image(systemName: "exclamationmark.triangle.fill")) ").foregroundStyle(.orange)
            : Text("")
        let calc = { (label: String) in Text("\(warn)\(label)") }
        var parts = [Text("Cells \(int(s.cells))")]
        if s.filled != s.cells { parts.append(Text("filled \(int(s.filled))")) }
        if showChars { parts.append(Text("Characters \(int(s.characters))")) }
        if showWords { parts.append(Text("Words \(int(s.words))")) }
        if showDistinct, s.filled > 0 {
            parts.append(Text(s.distinctCapped ? "Different ≥ \(int(s.distinct))" : "Different \(int(s.distinct))"))
        }
        if s.numbers > 0 {
            if s.numbers != s.filled { parts.append(Text("Numbers \(int(s.numbers))")) }
            if showSum { parts.append(calc("Σ \(dbl(s.sum))")) }
            if showMean, let m = s.mean { parts.append(calc("Ø \(dbl(m))")) }
            if showMedian, let m = s.median { parts.append(calc(String(localized: "Median \(dbl(m))"))) }
            if showMinMax, let lo = s.min, let hi = s.max { parts.append(calc(String(localized: "Min \(dbl(lo)) · Max \(dbl(hi))"))) }
            if showQuartiles, let a = s.q1, let b = s.q3 { parts.append(calc(String(localized: "Q1 \(dbl(a)) · Q3 \(dbl(b))"))) }
        }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0)  ·  \($1)") }
    }
}
