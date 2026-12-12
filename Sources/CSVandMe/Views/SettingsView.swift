import CMCore
import SwiftUI

/// Settings (⌘,) — persisted via @AppStorage.
struct SettingsView: View {
    @AppStorage("gridFontSize") private var fontSize = 12.0
    @AppStorage("fallbackEncoding") private var fallbackEncoding = TextEncoding.windows1252.rawValue
    @AppStorage("statsCharacters") private var showChars = true
    @AppStorage("statsWords") private var showWords = true
    @AppStorage("statsSum") private var showSum = true
    @AppStorage("statsMean") private var showMean = true
    @AppStorage("statsMedian") private var showMedian = true
    #if WIKIDATA
    @AppStorage("wikidataLanguage") private var wdLanguage = "de"
    @AppStorage("wikidataEndpoint") private var wdEndpoint = ""
    @AppStorage("wikidataParallel") private var wdParallel = 4
    #endif

    var body: some View {
        Form {
            Section("Table") {
                Stepper(value: $fontSize, in: 9...24, step: 1) {
                    Text("Font size: \(Int(fontSize)) pt")
                }
            }
            Section("Opening") {
                Picker("Character set if not UTF-8", selection: $fallbackEncoding) {
                    ForEach(TextEncoding.allCases.filter { !$0.isUTF16 && $0 != .utf8 }, id: \.rawValue) {
                        Text($0.displayName).tag($0.rawValue)
                    }
                }
                Text("UTF-8 and UTF-16 are always detected automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #if WIKIDATA
            Section("Wikidata") {
                TextField("Label language", text: $wdLanguage)
                Text("Then English and “mul” if there is no label in that language.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Reconciliation service", text: $wdEndpoint, prompt: Text("https://wikidata-reconciliation.wmcloud.org"))
                Stepper(value: $wdParallel, in: 1...8) { Text("Parallel requests: \(wdParallel)") }
            }
            #endif
            Section("Statistics in the status bar") {
                Toggle("Characters", isOn: $showChars)
                Toggle("Words", isOn: $showWords)
                Toggle("Sum", isOn: $showSum)
                Toggle("Average", isOn: $showMean)
                Toggle("Median", isOn: $showMedian)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}
