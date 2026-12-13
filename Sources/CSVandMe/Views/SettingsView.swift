import CMCore
import SwiftUI

/// Settings (⌘,) — persisted via @AppStorage.
struct SettingsView: View {
    @AppStorage(Theme.Key.fontSize) private var fontSize = 12.0
    @AppStorage("launchAction") private var launchAction = AppDelegate.LaunchAction.openPanel.rawValue
    @AppStorage(Theme.Key.accent) private var accent = ""
    @AppStorage(Theme.Key.selectionOpacity) private var selectionOpacity = Theme.defaultSelectionOpacity
    @AppStorage(Theme.Key.cursorWidth) private var cursorWidth = Theme.defaultCursorWidth
    @AppStorage(Theme.Key.gridLines) private var gridLines = Theme.GridLines.both.rawValue
    @AppStorage(Theme.Key.zebra) private var zebra = true
    @AppStorage(Theme.Key.diffColor) private var diffColor = ""
    @AppStorage(Theme.Key.fontStyle) private var fontStyle = Theme.FontStyle.digits.rawValue
    @AppStorage(Theme.Key.rowHeightFactor) private var rowHeightFactor = Theme.defaultRowHeightFactor
    @AppStorage("fallbackEncoding") private var fallbackEncoding = TextEncoding.windows1252.rawValue
    @AppStorage("statsCharacters") private var showChars = true
    @AppStorage("statsWords") private var showWords = true
    @AppStorage("statsSum") private var showSum = true
    @AppStorage("statsMean") private var showMean = true
    @AppStorage("statsMedian") private var showMedian = true
    @AppStorage("statsMinMax") private var showMinMax = false
    @AppStorage("statsQuartiles") private var showQuartiles = false
    @AppStorage("statsDistinct") private var showDistinct = false
    #if WIKIDATA
    @AppStorage("wikidataLanguage") private var wdLanguage = ""
    @AppStorage("wikidataEndpoint") private var wdEndpoint = ""
    @AppStorage("wikidataParallel") private var wdParallel = 4
    #endif
    @State private var language = AppLanguage.choice

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            appearance.tabItem { Label("Appearance", systemImage: "paintbrush") }
            statusBar.tabItem { Label("Status Bar", systemImage: "sum") }
            #if WIKIDATA
            wikidata.tabItem { Label("Wikidata", systemImage: "globe") }
            #endif
        }
        .frame(width: 480)
        .fixedSize()
    }

    private var general: some View {
        Form {
            Section("Language") {
                Picker("App language", selection: $language) {
                    Text("System (\(AppLanguage.autonym(AppLanguage.resolved(""))))").tag("")
                    ForEach(AppLanguage.available, id: \.self) { Text(verbatim: AppLanguage.autonym($0)).tag($0) }
                }
                .onChange(of: language) { _, new in AppLanguage.choice = new }
                if AppLanguage.resolved(language) != AppLanguage.launched {
                    HStack {
                        Text("The new language applies after a restart.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart Now") { AppLanguage.restart() }
                    }
                } else {
                    Text("Number and date formats follow the region in System Settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Opening") {
                Picker("At launch", selection: $launchAction) {
                    Text("Show the open dialog").tag(AppDelegate.LaunchAction.openPanel.rawValue)
                    Text("Create an empty document").tag(AppDelegate.LaunchAction.newDocument.rawValue)
                    Text("Do nothing").tag(AppDelegate.LaunchAction.nothing.rawValue)
                }
                Picker("Character set if not UTF-8", selection: $fallbackEncoding) {
                    ForEach(TextEncoding.allCases.filter { !$0.isUTF16 && $0 != .utf8 }, id: \.rawValue) {
                        Text($0.displayName).tag($0.rawValue)
                    }
                }
                Text("UTF-8 and UTF-16 are always detected automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var appearance: some View {
        Form {
            Section("Table") {
                Stepper(value: $fontSize, in: 9...24, step: 1) {
                    Text("Font size: \(Int(fontSize)) pt")
                }
                Picker("Font", selection: $fontStyle) {
                    Text("System, digits of equal width").tag(Theme.FontStyle.digits.rawValue)
                    Text("System").tag(Theme.FontStyle.system.rawValue)
                    Text("Monospaced").tag(Theme.FontStyle.monospaced.rawValue)
                }
                LabeledContent("Row height") {
                    Slider(value: $rowHeightFactor, in: 1.3...2.5)
                        .frame(width: 160)
                }
                Picker("Grid lines", selection: $gridLines) {
                    Text("Horizontal and vertical").tag(Theme.GridLines.both.rawValue)
                    Text("Horizontal only").tag(Theme.GridLines.horizontal.rawValue)
                    Text("Vertical only").tag(Theme.GridLines.vertical.rawValue)
                    Text("None").tag(Theme.GridLines.none.rawValue)
                }
                Toggle("Alternating row colors", isOn: $zebra)
            }
            Section("Highlighting") {
                Picker("Highlight color", selection: accentMode) {
                    Text("Pluralog red").tag("")
                    Text("System accent color").tag("system")
                    Text("Custom").tag("custom")
                }
                if accentMode.wrappedValue == "custom" {
                    ColorPicker("Custom color", selection: hexColor($accent, fallback: Theme.pluralogAccent),
                                supportsOpacity: false)
                }
                LabeledContent("Selection opacity: \(Int(selectionOpacity)) %") {
                    Slider(value: $selectionOpacity, in: 4...50)
                        .frame(width: 160)
                }
                Picker("Border of the active cell", selection: $cursorWidth) {
                    Text("None").tag(0.0)
                    Text("Thin").tag(1.0)
                    Text("Medium").tag(2.0)
                    Text("Thick").tag(3.0)
                }
                Toggle("Custom color for comparison marks", isOn: customDiff)
                if !diffColor.isEmpty {
                    ColorPicker("Comparison marks", selection: hexColor($diffColor, fallback: Theme.defaultDiffColor),
                                supportsOpacity: false)
                }
            }
            Section {
                Button("Reset Appearance") { Theme.resetToDefaults() }
            }
        }
        .formStyle(.grouped)
    }

    private var statusBar: some View {
        Form {
            Section("Statistics in the status bar") {
                Toggle("Characters", isOn: $showChars)
                Toggle("Words", isOn: $showWords)
                Toggle("Sum", isOn: $showSum)
                Toggle("Average", isOn: $showMean)
                Toggle("Median", isOn: $showMedian)
                Toggle("Minimum and maximum", isOn: $showMinMax)
                Toggle("Quartiles (Q1, Q3)", isOn: $showQuartiles)
                Toggle("Number of different values", isOn: $showDistinct)
            }
        }
        .formStyle(.grouped)
    }

    #if WIKIDATA
    private var wikidata: some View {
        Form {
            Section("Wikidata") {
                TextField("Label language", text: $wdLanguage, prompt: Text(verbatim: WikidataPrefs.systemLanguage))
                Text("Then English and “mul” if there is no label in that language.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Reconciliation service", text: $wdEndpoint, prompt: Text("https://wikidata-reconciliation.wmcloud.org"))
                Stepper(value: $wdParallel, in: 1...8) { Text("Parallel requests: \(wdParallel)") }
            }
        }
        .formStyle(.grouped)
    }
    #endif

    /// "" (Pluralog), "system" or "custom" (any stored hex value).
    private var accentMode: Binding<String> {
        Binding(
            get: { accent == "" || accent == "system" ? accent : "custom" },
            set: { mode in
                switch mode {
                case "custom": if accent == "" || accent == "system" { accent = Theme.pluralogAccent.hexString }
                default: accent = mode
                }
            })
    }

    private var customDiff: Binding<Bool> {
        Binding(get: { !diffColor.isEmpty },
                set: { diffColor = $0 ? Theme.defaultDiffColor.hexString : "" })
    }

    /// A color stored as “#RRGGBB”.
    private func hexColor(_ hex: Binding<String>, fallback: NSColor) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hexString: hex.wrappedValue) ?? fallback) },
            set: { hex.wrappedValue = NSColor($0).hexString })
    }
}
