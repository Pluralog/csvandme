import CMCore
import SwiftUI

/// Live-Fassung des LibreOffice-Textimport-Dialogs. Jede Änderung wird
/// entprellt übernommen (DocumentState → CSVDocument.reinterpret).
struct InspectorView: View {
    @ObservedObject var state: DocumentState

    static let locales = ["de_DE", "de_AT", "de_CH", "en_US", "en_GB", "fr_FR", "it_IT", "es_ES", "nl_NL", "pl_PL"]

    var body: some View {
        Form {
            if state.sheetNames.count > 1 {
                Section("Blatt") {
                    Picker("Blatt", selection: $state.sheet) {
                        ForEach(Array(state.sheetNames.enumerated()), id: \.offset) { i, n in
                            Text(n).tag(i)
                        }
                    }
                    .labelsHidden()
                    Text("Gesichert und exportiert wird nur das gewählte Blatt.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Import") {
                if state.isText {
                    Picker("Zeichensatz", selection: $state.dialect.encoding) {
                        ForEach(TextEncoding.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                Picker("Sprache", selection: $state.dialect.localeIdentifier) {
                    ForEach(Self.locales, id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                    if !Self.locales.contains(state.dialect.localeIdentifier) {
                        Text(state.dialect.localeIdentifier).tag(state.dialect.localeIdentifier)
                    }
                }
                Stepper("Ab Zeile: \(state.dialect.fromRow)", value: $state.dialect.fromRow, in: 1...100_000)
                Toggle("Erste Zeile ist Kopfzeile", isOn: $state.dialect.hasHeader)
            }

            if state.isText {
                Section("Trennoptionen") {
                    Picker("Art", selection: $state.dialect.mode) {
                        Text("Getrennt").tag(Dialect.Mode.separated)
                        Text("Feste Breite").tag(Dialect.Mode.fixedWidth)
                    }
                    .pickerStyle(.segmented)

                    if state.dialect.mode == .separated {
                        Toggle("Tabulator", isOn: $state.dialect.tab)
                        Toggle("Komma", isOn: $state.dialect.comma)
                        Toggle("Semikolon", isOn: $state.dialect.semicolon)
                        Toggle("Leerzeichen", isOn: $state.dialect.space)
                        TextField("Andere", text: $state.dialect.other, prompt: Text("z. B. |"))
                        Toggle("Trennzeichen zusammenfassen", isOn: $state.dialect.mergeDelimiters)
                        Toggle("Leerzeichen entfernen", isOn: $state.dialect.trimSpaces)
                        Picker("Texttrenner", selection: $state.dialect.quote) {
                            Text("\"").tag(QuoteChar.double)
                            Text("'").tag(QuoteChar.single)
                            Text("keiner").tag(QuoteChar.none)
                        }
                    } else {
                        TextField("Spaltengrenzen", text: breaksBinding, prompt: Text("z. B. 10, 25, 40"))
                        Text("Zeichenpositionen, an denen eine neue Spalte beginnt.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Weitere Optionen") {
                if state.isText {
                    Toggle("Felder in Anführung als Text", isOn: $state.dialect.quotedAsText)
                }
                Toggle("Spezielle Zahlen erkennen (Datum/Zeit)", isOn: $state.dialect.detectSpecialNumbers)
                Toggle("Wissenschaftliche Notation erkennen", isOn: $state.dialect.detectScientific)
                Text("Beeinflusst Sortierung, Statistik und den Export nach XLSX/ODS.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if state.isText {
                Section("Beim Sichern") {
                    LabeledContent("Zeilenende", value: state.dialect.lineEnding.displayName)
                    LabeledContent("BOM", value: state.dialect.hasBOM ? "ja" : "nein")
                    Text("⌘S schreibt die Datei in diesem Format zurück. Andere Formate über „Sichern unter …“ oder „Exportieren …“.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .controlSize(.small)
    }

    private var breaksBinding: Binding<String> {
        Binding(
            get: { state.dialect.fixedBreaks.map(String.init).joined(separator: ", ") },
            set: { text in
                let nums = text.split(whereSeparator: { ", ;".contains($0) }).compactMap { Int($0) }.filter { $0 > 0 }
                state.dialect.fixedBreaks = Array(Set(nums)).sorted()
            })
    }
}
