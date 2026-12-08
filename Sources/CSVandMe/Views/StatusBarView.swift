import CMCore
import SwiftUI

/// Statusleiste: links Auswahl-Statistik, rechts Zeilen/Fortschritt/Format.
struct StatusBarView: View {
    @ObservedObject var state: DocumentState
    @AppStorage("statsCharacters") private var showChars = true
    @AppStorage("statsWords") private var showWords = true
    @AppStorage("statsSum") private var showSum = true
    @AppStorage("statsMean") private var showMean = true
    @AppStorage("statsMedian") private var showMedian = true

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
            .help("Importoptionen anzeigen (⌥⌘I)")
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var formatText: String {
        if !state.isText, state.sheetNames.count > 1, state.sheet < state.sheetNames.count {
            return state.sheetNames[state.sheet] + " · " + (state.dialect.hasHeader ? "Kopfzeile" : "ohne Kopfzeile")
        }
        if !state.isText { return state.dialect.hasHeader ? "Kopfzeile" : "ohne Kopfzeile" }
        return state.dialect.summary
    }

    private var rowsText: String {
        let f = { (n: Int) in n.formatted(.number.locale(Locale(identifier: "de_DE"))) }
        let cols = "\(f(state.columns)) Spalten" + (state.hiddenColumns > 0 ? " (\(f(state.hiddenColumns)) ausgeblendet)" : "")
        if state.visibleRows != state.totalRows {
            return "\(f(state.visibleRows)) von \(f(state.totalRows)) Zeilen · \(cols)"
        }
        return "\(f(state.totalRows)) Zeilen · \(cols)"
    }

    @ViewBuilder private var statsText: some View {
        if state.statsPending {
            Text("Berechne …").foregroundStyle(.secondary)
        } else if let s = state.stats {
            statsLine(s)
                .foregroundStyle(.primary)
                .help(incompleteHelp(s) ?? "")
        } else {
            Text(" ")
        }
    }

    /// Gefüllte Zellen, die keine Zahl sind, fehlen in Σ/Ø/Median — dann steht
    /// vor jeder Berechnung ein oranges Warnzeichen (leere Zellen ändern nichts).
    private func isIncomplete(_ s: SelectionStats) -> Bool { s.numbers > 0 && s.numbers < s.filled }

    private func incompleteHelp(_ s: SelectionStats) -> String? {
        guard isIncomplete(s) else { return nil }
        let n = s.filled - s.numbers
        let cells = n == 1 ? "1 gefüllte Zelle ist" : "\(n.formatted(.number.locale(Locale.current))) gefüllte Zellen sind"
        return "\(cells) keine Zahl und fehlt in Summe, Durchschnitt und Median. Ist die Sprache im Inspektor (⌥⌘I) richtig?"
    }

    private func statsLine(_ s: SelectionStats) -> Text {
        let loc = Locale.current
        let int = { (n: Int) in n.formatted(.number.locale(loc)) }
        let dbl = { (d: Double) in d.formatted(.number.precision(.fractionLength(0...4)).locale(loc)) }
        let warn = isIncomplete(s)
            ? Text("\(Image(systemName: "exclamationmark.triangle.fill")) ").foregroundStyle(.orange)
            : Text("")
        let calc = { (label: String) in Text("\(warn)\(label)") }
        var parts = [Text("Zellen \(int(s.cells))")]
        if s.filled != s.cells { parts.append(Text("gefüllt \(int(s.filled))")) }
        if showChars { parts.append(Text("Zeichen \(int(s.characters))")) }
        if showWords { parts.append(Text("Wörter \(int(s.words))")) }
        if s.numbers > 0 {
            if s.numbers != s.filled { parts.append(Text("Zahlen \(int(s.numbers))")) }
            if showSum { parts.append(calc("Σ \(dbl(s.sum))")) }
            if showMean, let m = s.mean { parts.append(calc("Ø \(dbl(m))")) }
            if showMedian, let m = s.median { parts.append(calc("Median \(dbl(m))")) }
        }
        return parts.dropFirst().reduce(parts[0]) { Text("\($0)  ·  \($1)") }
    }
}
