import CMCore
import SwiftUI

/// Einstellungen (⌘,) — Persistenz via @AppStorage, Stil wie in MarkDeck.
struct SettingsView: View {
    @AppStorage("gridFontSize") private var fontSize = 12.0
    @AppStorage("fallbackEncoding") private var fallbackEncoding = TextEncoding.windows1252.rawValue
    @AppStorage("statsCharacters") private var showChars = true
    @AppStorage("statsWords") private var showWords = true
    @AppStorage("statsSum") private var showSum = true
    @AppStorage("statsMean") private var showMean = true
    @AppStorage("statsMedian") private var showMedian = true
    @AppStorage("wikidataLanguage") private var wdLanguage = "de"
    @AppStorage("wikidataEndpoint") private var wdEndpoint = ""
    @AppStorage("wikidataParallel") private var wdParallel = 4

    var body: some View {
        Form {
            Section("Tabelle") {
                Stepper(value: $fontSize, in: 9...24, step: 1) {
                    Text("Schriftgröße: \(Int(fontSize)) pt")
                }
            }
            Section("Öffnen") {
                Picker("Zeichensatz, wenn kein UTF-8", selection: $fallbackEncoding) {
                    ForEach(TextEncoding.allCases.filter { !$0.isUTF16 && $0 != .utf8 }, id: \.rawValue) {
                        Text($0.displayName).tag($0.rawValue)
                    }
                }
                Text("UTF-8 und UTF-16 werden immer automatisch erkannt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Wikidata") {
                TextField("Sprache der Labels", text: $wdLanguage)
                Text("Danach Englisch und „mul“, wenn es kein Label in der Sprache gibt.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Abgleichsdienst", text: $wdEndpoint, prompt: Text("https://wikidata-reconciliation.wmcloud.org"))
                Stepper(value: $wdParallel, in: 1...8) { Text("Parallele Anfragen: \(wdParallel)") }
            }
            Section("Statistik in der Statusleiste") {
                Toggle("Zeichen", isOn: $showChars)
                Toggle("Wörter", isOn: $showWords)
                Toggle("Summe", isOn: $showSum)
                Toggle("Durchschnitt", isOn: $showMean)
                Toggle("Median", isOn: $showMedian)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
