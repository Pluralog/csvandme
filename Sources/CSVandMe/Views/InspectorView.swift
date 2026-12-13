import CMCore
import SwiftUI

/// Live version of LibreOffice's text import dialog. Every change is adopted debounced
/// (DocumentState → CSVDocument.reinterpret).
struct InspectorView: View {
    @ObservedObject var state: DocumentState
    @ObservedObject var history: HistoryModel

    static let locales = ["de_DE", "de_AT", "de_CH", "en_US", "en_GB", "fr_FR", "it_IT", "es_ES", "nl_NL", "pl_PL"]

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $state.inspectorTab) {
                Text("Import").tag(DocumentState.InspectorTab.importOptions)
                Text("History").tag(DocumentState.InspectorTab.history)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            switch state.inspectorTab {
            case .importOptions: importTab
            case .history: HistoryView(history: history)
            }
        }
    }

    @ViewBuilder private var importTab: some View {
        if state.hasImportOptions {
            options
        } else {
            Form {
                Section("Import") {
                    Text("This table was created in the app, so there are no import options. The format is chosen when saving.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .controlSize(.small)
        }
    }

    private var options: some View {
        Form {
            if state.sheetNames.count > 1 {
                Section("Sheet") {
                    Picker("Sheet", selection: $state.sheet) {
                        ForEach(Array(state.sheetNames.enumerated()), id: \.offset) { i, n in
                            Text(n).tag(i)
                        }
                    }
                    .labelsHidden()
                    Text("Only the chosen sheet is saved and exported.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if state.hasNestedLists {
                Section("Lists in records") {
                    JSONListsPicker(listsAsColumns: $state.dialect.jsonListsAsColumns)
                }
            }

            Section("Import") {
                if state.isText {
                    Picker("Character set", selection: $state.dialect.encoding) {
                        ForEach(TextEncoding.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                Picker("Number & date format", selection: $state.dialect.localeIdentifier) {
                    ForEach(Self.locales, id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                    if !Self.locales.contains(state.dialect.localeIdentifier) {
                        Text(state.dialect.localeIdentifier).tag(state.dialect.localeIdentifier)
                    }
                }
                Stepper("From row: \(state.dialect.fromRow)", value: $state.dialect.fromRow, in: 1...100_000)
                Toggle("First row is header", isOn: $state.dialect.hasHeader)
                if state.dialect.hasHeader {
                    Stepper("Title rows: \(state.dialect.headerRows)", value: $state.dialect.headerRows, in: 1...5)
                        .help(String(localized: "Several rows of titles (e.g. a group row above) are combined into one title per column."))
                }
            }

            if state.isText {
                Section("Separator Options") {
                    Picker("Kind", selection: $state.dialect.mode) {
                        Text("Separated").tag(Dialect.Mode.separated)
                        Text("Fixed width").tag(Dialect.Mode.fixedWidth)
                    }
                    .pickerStyle(.segmented)

                    if state.dialect.mode == .separated {
                        Toggle("Tab", isOn: $state.dialect.tab)
                        Toggle("Comma", isOn: $state.dialect.comma)
                        Toggle("Semicolon", isOn: $state.dialect.semicolon)
                        Toggle("Space", isOn: $state.dialect.space)
                        TextField("Other", text: $state.dialect.other, prompt: Text("e.g. |"))
                        Toggle("Merge delimiters", isOn: $state.dialect.mergeDelimiters)
                        Toggle("Trim spaces", isOn: $state.dialect.trimSpaces)
                        Picker("String delimiter", selection: $state.dialect.quote) {
                            Text("\"").tag(QuoteChar.double)
                            Text("'").tag(QuoteChar.single)
                            Text("None").tag(QuoteChar.none)
                        }
                    } else {
                        TextField("Column breaks", text: breaksBinding, prompt: Text("e.g. 10, 25, 40"))
                        Text("Character positions where a new column begins.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Other Options") {
                if state.isText {
                    Toggle("Quoted fields as text", isOn: $state.dialect.quotedAsText)
                }
                Toggle("Detect special numbers (date/time)", isOn: $state.dialect.detectSpecialNumbers)
                Toggle("Detect scientific notation", isOn: $state.dialect.detectScientific)
                Text("Affects sorting, statistics and the export to XLSX/ODS.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if state.isText {
                Section("When Saving") {
                    LabeledContent("Line ending", value: state.dialect.lineEnding.displayName)
                    LabeledContent("BOM", value: state.dialect.hasBOM ? String(localized: "Yes") : String(localized: "No"))
                    Text("⌘S writes the file back in this format. Other formats via “Save As…” or “Export…”.")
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
