import AppKit
import CMCore
import CMWikidata
import SwiftUI
import UniformTypeIdentifiers

// MARK: Schema bearbeiten

@MainActor
final class QSSchemaModel: ObservableObject {
    /// Kopierte Referenzen (app-weit, auch in ein anderes Dokument einfügbar).
    private static var referenceClipboard: [QSSnak] = []

    @Published var schema: QSSchema
    @Published private(set) var labels: [String: String] = [:]
    @Published private(set) var clipboardCount = QSSchemaModel.referenceClipboard.count
    let columns: [String]
    let wikidataColumns: [String]
    /// Spaltentitel → Beispielwert (erste nicht leere Zelle, als Text)
    let samples: [String: String]
    /// Breite des Dialogs (passt sich dem Fenster an)
    var width: CGFloat = 1000

    var onSave: ((QSSchema) -> Void)?
    var onExport: ((QSSchema) -> Void)?
    var onClose: (() -> Void)?

    init(schema: QSSchema?, columns: [String], wikidataColumns: [String], samples: [String: String] = [:]) {
        self.columns = columns
        self.wikidataColumns = wikidataColumns
        self.samples = samples
        self.schema = schema ?? QSSchema(itemColumn: wikidataColumns.first ?? columns.first ?? "")
        loadLabels()
    }

    var missingColumns: [String] { schema.columns.filter { !columns.contains($0) } }

    func loadLabels() {
        let ps = schema.properties.filter { labels[$0] == nil }
        guard !ps.isEmpty else { return }
        Task { [weak self] in
            guard let t = try? await WikidataAPI.terms(ps, languages: WikidataPrefs.languages) else { return }
            for (k, v) in t { self?.labels[k] = v.label }
        }
    }

    func remember(_ r: WDEntityRef) { labels[r.id] = r.name }

    func label(_ p: String) -> String { labels[p].map { "\($0) (\(p))" } ?? p }

    var canSave: Bool { problems.isEmpty }

    /// Warum noch nicht gesichert werden kann.
    var problems: [String] {
        var out: [String] = []
        if schema.itemColumn.isEmpty { out.append("Item-Spalte fehlt") }
        for st in schema.statements {
            let name = st.property.isEmpty ? "Aussage ohne Property" : label(st.property)
            if st.property.isEmpty { out.append("Aussage ohne Property") }
            if st.value.isEmpty { out.append("\(name): Wert fehlt") }
            if st.qualifiers.contains(where: { $0.property.isEmpty }) { out.append("\(name): Qualifikator ohne Property") }
            if st.references.contains(where: { $0.property.isEmpty }) { out.append("\(name): Referenz ohne Property") }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    // MARK: Aussagen

    func addStatement() {
        schema.statements.append(QSStatement(property: "", value: .constant("")))
    }

    func duplicate(_ id: UUID) {
        guard let i = schema.statements.firstIndex(where: { $0.id == id }) else { return }
        let s = schema.statements[i]
        schema.statements.insert(QSStatement(property: s.property, value: s.value, qualifiers: s.qualifiers.map(Self.copy),
                                             references: s.references.map(Self.copy), onlyIfEmpty: s.onlyIfEmpty), at: i + 1)
    }

    func remove(_ id: UUID) { schema.statements.removeAll { $0.id == id } }

    // MARK: Referenzen kopieren/übertragen

    static func copy(_ s: QSSnak) -> QSSnak { QSSnak(property: s.property, value: s.value) }

    func copyReferences(of id: UUID) {
        guard let s = schema.statements.first(where: { $0.id == id }) else { return }
        Self.referenceClipboard = s.references.map(Self.copy)
        clipboardCount = Self.referenceClipboard.count
    }

    func pasteReferences(into id: UUID) {
        guard let i = schema.statements.firstIndex(where: { $0.id == id }) else { return }
        for r in Self.referenceClipboard where !schema.statements[i].references.contains(where: { $0.property == r.property && $0.value == r.value }) {
            schema.statements[i].references.append(Self.copy(r))
        }
    }

    /// Referenzen dieser Aussage bei allen anderen Aussagen setzen (ersetzt deren Referenzen).
    func applyReferencesToAll(from id: UUID) {
        guard let src = schema.statements.first(where: { $0.id == id }) else { return }
        for i in schema.statements.indices where schema.statements[i].id != id {
            schema.statements[i].references = src.references.map(Self.copy)
        }
    }
}

struct QSSchemaView: View {
    @ObservedObject var model: QSSchemaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("list.bullet.rectangle", "QuickStatements-Schema",
                   "Welche Spalten welche Aussagen ergeben — gespeichert neben der Datei (.wikidata.json)")
                .padding(.bottom, 10)
            if !model.missingColumns.isEmpty {
                Label("Fehlende Spalten: " + model.missingColumns.map { "„\($0)“" }.joined(separator: ", "),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
                    .padding(.bottom, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StepSection(1, "Item", "Spalte mit den Wikidata-Items. Bestätigte Zellen bearbeiten das Item, „Neues Item“ legt eines an (gleiche Zellen = ein Item).") {
                        Picker("", selection: $model.schema.itemColumn) {
                            ForEach(model.wikidataColumns + model.columns.filter { !model.wikidataColumns.contains($0) }, id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 300)
                    }
                    StepSection(2, "Bezeichnungen", "Label, Beschreibung und Alias je Sprache.") { termsTable }
                    StepSection(3, "Aussagen", "Property = Wert, darunter Qualifikatoren und Referenzen.") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach($model.schema.statements) { $st in
                                StatementCard(statement: $st, model: model)
                            }
                            Button { model.addStatement() } label: { Label("Aussage hinzufügen", systemImage: "plus") }
                        }
                    }
                }
                .padding(.trailing, 8)
                .padding(.vertical, 4)
            }
            .frame(minHeight: 420, maxHeight: 620)

            Divider().padding(.vertical, 10)
            HStack {
                if let p = model.problems.first {
                    Label(model.problems.count > 1 ? "\(p) (+\(model.problems.count - 1))" : p, systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.orange).lineLimit(1)
                        .help(model.problems.joined(separator: "\n"))
                }
                Spacer()
                Button("Abbrechen") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Sichern") { model.onSave?(model.schema); model.onClose?() }.disabled(!model.canSave)
                Button("Sichern und exportieren …") {
                    model.onSave?(model.schema)
                    model.onClose?()
                    model.onExport?(model.schema)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave || model.schema.statements.isEmpty && model.schema.terms.isEmpty)
            }
        }
        .padding(18)
        .frame(width: model.width)
    }

    private var termsTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.schema.terms.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("Art").font(.caption).foregroundStyle(.secondary)
                        Text("Sprache").font(.caption).foregroundStyle(.secondary)
                        Text("Wert").font(.caption).foregroundStyle(.secondary)
                        Text("")
                    }
                    ForEach($model.schema.terms) { $t in
                        GridRow {
                            Picker("", selection: $t.kind) {
                                ForEach(QSTerm.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 130)
                            TextField("de", text: $t.lang).frame(width: 50)
                            QSSourcePicker(source: $t.source, columns: model.columns, allowToday: false, allowItem: false,
                                           samples: model.samples)
                            Button { model.schema.terms.removeAll { $0.id == t.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack {
                Button {
                    model.schema.terms.append(QSTerm(kind: .label, lang: WikidataPrefs.language,
                                                     source: .column(model.columns.first ?? "")))
                } label: { Label("Bezeichnung hinzufügen", systemImage: "plus") }
                Spacer()
                Toggle("Auch für bestehende Items (sonst nur neue)", isOn: $model.schema.termsForExistingItems)
            }
            .controlSize(.small)
        }
    }
}

/// Eine Aussage als Karte: Kopfzeile Property = Wert, darunter eingerückt
/// Qualifikatoren und Referenzen.
struct StatementCard: View {
    @Binding var statement: QSStatement
    @ObservedObject var model: QSSchemaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                QSPropertyField(property: $statement.property, model: model, placeholder: "Property der Aussage")
                    .frame(width: 270, alignment: .leading)
                Text("=").foregroundStyle(.secondary).padding(.top, 4)
                QSSourcePicker(source: $statement.value, columns: model.columns, allowToday: true, allowItem: true,
                               samples: model.samples)
                Menu {
                    Button("Referenzen kopieren") { model.copyReferences(of: statement.id) }
                        .disabled(statement.references.isEmpty)
                    Button(model.clipboardCount > 0 ? "Referenzen einfügen (\(model.clipboardCount))" : "Referenzen einfügen") {
                        model.pasteReferences(into: statement.id)
                    }
                    .disabled(model.clipboardCount == 0)
                    Button("Referenzen auf alle Aussagen übertragen") { model.applyReferencesToAll(from: statement.id) }
                        .disabled(statement.references.isEmpty || model.schema.statements.count < 2)
                    Divider()
                    Button("Aussage duplizieren") { model.duplicate(statement.id) }
                    Button("Aussage löschen", role: .destructive) { model.remove(statement.id) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            Toggle("Nur einfügen, wenn das Item für diese Property noch keinen Wert hat", isOn: $statement.onlyIfEmpty)
                .controlSize(.small)

            snakList("Qualifikatoren", $statement.qualifiers, placeholder: "Qualifikator, z. B. Startzeitpunkt")
            snakList("Referenzen", $statement.references, placeholder: "Referenz, z. B. Referenz-URL, abgerufen am")

            HStack(spacing: 10) {
                Button { statement.qualifiers.append(QSSnak(property: "", value: .constant(""))) } label: {
                    Label("Qualifikator", systemImage: "plus")
                }
                Button { statement.references.append(QSSnak(property: "", value: .now)) } label: {
                    Label("Referenz", systemImage: "plus")
                }
            }
            .controlSize(.small)
            .padding(.leading, 22)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
    }

    @ViewBuilder
    private func snakList(_ title: String, _ list: Binding<[QSSnak]>, placeholder: String) -> some View {
        if !list.wrappedValue.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(list) { $q in
                    HStack(alignment: .top, spacing: 8) {
                        QSPropertyField(property: $q.property, model: model, placeholder: placeholder)
                            .frame(width: 248, alignment: .leading)
                        Text("=").foregroundStyle(.secondary).padding(.top, 4)
                        QSSourcePicker(source: $q.value, columns: model.columns, allowToday: true, allowItem: true,
                                       samples: model.samples)
                        Button { list.wrappedValue.removeAll { $0.id == q.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).padding(.top, 4)
                    }
                }
            }
            .padding(.leading, 22)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 2).padding(.leading, 8)
            }
        }
    }
}

/// P-Nummer mit Suche; zeigt das Label, sobald bekannt.
struct QSPropertyField: View {
    @Binding var property: String
    @ObservedObject var model: QSSchemaModel
    var placeholder = "Property suchen …"

    var body: some View {
        if property.isEmpty {
            EntitySearchField(kind: .property, placeholder: placeholder) { r in
                model.remember(r)
                property = r.id
            }
        } else {
            EntityChip(ref: WDEntityRef(id: property, name: model.labels[property] ?? property)) { property = "" }
                .padding(.top, 2)
        }
    }
}

/// Fester Wert | Feste Q-ID | Heute | Spalte … — feste Werte zuerst.
struct QSSourcePicker: View {
    @Binding var source: QSSource
    let columns: [String]
    let allowToday: Bool
    var allowItem = true
    /// Spaltentitel → Beispielwert
    var samples: [String: String] = [:]

    private var tag: Binding<String> {
        Binding(get: {
            if source.today == true { return "#today" }
            if source.item != nil { return "#item" }
            if let c = source.column { return "col:" + c }
            return "#const"
        }, set: { v in
            var s = QSSource(lang: source.lang)
            switch v {
            case "#today": s.today = true
            case "#item": s.item = ""
            case "#const": s.constant = source.constant ?? ""
            default: s.column = String(v.dropFirst(4))
            }
            source = s
        })
    }

    var body: some View {
        HStack(alignment: .top) {
            Picker("", selection: tag) {
                Text("Fester Wert").tag("#const")
                if allowItem { Text("Feste Q-ID").tag("#item") }
                if allowToday { Text("Heute").tag("#today") }
                Divider()
                ForEach(columns, id: \.self) { Text("Spalte „\($0)“").tag("col:" + $0) }
            }
            .labelsHidden()
            .frame(minWidth: 150, idealWidth: 250, maxWidth: 290)
            .help(source.column.map { "Spalte „\($0)“" } ?? "")
            .layoutPriority(1)
            if source.today == true {
                Text(WDTime.display(WDTime.today())).foregroundStyle(.secondary).padding(.top, 4)
            } else if let c = source.column {
                sampleText(samples[c])
            } else if let item = source.item {
                if item.isEmpty {
                    EntitySearchField(kind: .entity, placeholder: "Item suchen, z. B. Deutschland") { r in
                        source = QSSource(item: r.id, itemLabel: r.name, lang: source.lang)
                    }
                    .frame(minWidth: 180)
                } else {
                    EntityChip(ref: WDEntityRef(id: item, name: source.itemLabel ?? item)) {
                        source = QSSource(item: "", lang: source.lang)
                    }
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.top, 2)
                }
            } else {
                TextField("Text, Zahl, Datum …", text: Binding(get: { source.constant ?? "" }, set: { source.constant = $0 }))
                    .frame(minWidth: 120, maxWidth: 320)
            }
            Spacer(minLength: 0)
        }
    }

    /// Beispielwert der gewählten Spalte (erste nicht leere Zelle).
    private func sampleText(_ s: String?) -> some View {
        Text(s.map { "z. B. „\($0)“" } ?? "Spalte ist leer")
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(s ?? "")
            .padding(.top, 4)
    }
}

// MARK: Export

@MainActor
final class QSExportModel: ObservableObject {
    struct PreviewRow: Identifiable {
        let id: Int
        let item: String
        let property: String
        let value: String
        /// Qualifikatoren/Referenzen als (Property, Wert)
        let extraPairs: [(String, String)]
    }

    let schema: QSSchema
    let baseName: String
    private let make: (Bool) -> (rows: [Int32], value: (Int32, String) -> String?, rowLabel: (Int32) -> Int)
    private let numbers: NumberParser

    @Published var onlyVisible = false { didSet { generate() } }
    @Published private(set) var result: QSGenerator.Result?
    @Published private(set) var working: String?
    @Published private(set) var error: String?
    @Published private(set) var message: String?
    /// Labels für Properties und Items in der Vorschau
    @Published private(set) var labels: [String: String] = [:]
    var width: CGFloat = 820

    var onShowRows: ((Set<Int32>, String) -> Void)?
    var onClose: (() -> Void)?
    weak var window: NSWindow?
    private var task: Task<Void, Never>?

    init(schema: QSSchema, baseName: String, numbers: NumberParser,
         make: @escaping (Bool) -> (rows: [Int32], value: (Int32, String) -> String?, rowLabel: (Int32) -> Int)) {
        self.schema = schema
        self.baseName = baseName
        self.numbers = numbers
        self.make = make
        generate()
    }

    func generate() {
        task?.cancel()
        working = "Lade Datentypen …"
        error = nil
        message = nil
        var schema = self.schema
        let numbers = self.numbers
        let input = make(onlyVisible)
        task = Task { [weak self] in
            var types: [String: String] = [:]
            var notes: [String] = []
            do {
                types = try await WikidataAPI.datatypes(schema.properties)
            } catch {
                notes.append("Datentypen der Properties nicht geladen (\(error.localizedDescription)) — Werte werden nach ihrem Inhalt umgewandelt.")
            }
            var existing: [String: Set<String>] = [:]
            let checkProps = schema.onlyIfEmptyProperties
            if !checkProps.isEmpty {
                self?.working = "Prüfe vorhandene Werte auf Wikidata …"
                var ids = Set<String>()
                for r in input.rows {
                    if let raw = input.value(r, schema.itemColumn), let c = WDCell.parse(raw), c.status == .matched, c.ids.count == 1 {
                        ids.insert(c.ids[0])
                    }
                }
                do {
                    existing = try await WDExisting.fetch(items: Array(ids), properties: checkProps)
                } catch {
                    // Ohne Prüfung lieber weglassen als doppelt eintragen
                    schema.statements.removeAll { $0.onlyIfEmpty }
                    notes.append("Vorhandene Werte konnten nicht geprüft werden (\(error.localizedDescription)). Aussagen mit „nur wenn kein Wert vorhanden“ fehlen deshalb.")
                }
            }
            if Task.isCancelled { return }
            self?.working = "Erzeuge …"
            let s = schema, ex = existing
            let r = await Task.detached {
                QSGenerator.generate(schema: s, rows: input.rows, value: input.value, datatypes: types,
                                     numbers: numbers, rowLabel: input.rowLabel, existing: ex)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.result = r
            self.error = notes.isEmpty ? nil : notes.joined(separator: "\n")
            self.working = nil
            self.loadLabels(schema: s)
        }
    }

    /// Labels der Properties (Schema) und der Items/Properties in den ersten 50 Befehlen.
    private func loadLabels(schema: QSSchema) {
        var ids = Set(schema.properties)
        for st in schema.statements {
            for src in [st.value] + st.qualifiers.map(\.value) + st.references.map(\.value) {
                if let id = src.item, !id.isEmpty, let l = src.itemLabel { labels[id] = l }
            }
        }
        for row in previewRows {
            for token in [row.item, row.property, row.value] + row.extraPairs.flatMap({ [$0.0, $0.1] }) {
                if let id = Self.entityID(token) { ids.insert(id) }
            }
        }
        let missing = ids.filter { labels[$0] == nil }
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            guard let t = try? await WikidataAPI.terms(Array(missing), languages: WikidataPrefs.languages) else { return }
            for (k, v) in t { if let l = v.label { self?.labels[k] = l } }
        }
    }

    /// „S854“ → „P854“, „Q64“ → „Q64“; sonst nil.
    static func entityID(_ token: String) -> String? {
        if WDIDs.isItemID(token) || WDIDs.isPropertyID(token) { return token }
        if token.first == "S", WDIDs.isPropertyID("P" + token.dropFirst()) { return "P" + token.dropFirst() }
        return nil
    }

    /// „Staat (P17)“, „Deutschland (Q183)“, „Bezeichnung (de)“ — sonst unverändert.
    func display(_ token: String) -> String {
        if let id = Self.entityID(token), let l = labels[id] { return "\(l) (\(token))" }
        if token.count >= 2, let k = token.first, "LDA".contains(k), token.dropFirst().allSatisfy({ $0.isLetter || $0 == "-" }),
           token.dropFirst().count <= 12, token != "LAST" {
            let kind = k == "L" ? "Bezeichnung" : k == "D" ? "Beschreibung" : "Alias"
            return "\(kind) (\(token.dropFirst()))"
        }
        return token
    }

    /// Erste 50 Befehle als Tabelle.
    var previewRows: [PreviewRow] {
        guard let r = result else { return [] }
        return r.text.split(separator: "\n").prefix(50).enumerated().map { i, line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if f.count == 1 { return PreviewRow(id: i, item: f[0], property: "", value: "", extraPairs: []) }
            var extras: [(String, String)] = []
            var k = 3
            while k + 1 < f.count {
                extras.append((f[k], f[k + 1]))
                k += 2
            }
            return PreviewRow(id: i, item: f[0], property: f.count > 1 ? f[1] : "", value: f.count > 2 ? f[2] : "",
                              extraPairs: extras)
        }
    }

    func save() {
        guard let r = result, !r.text.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(baseName).qs.txt"
        let write: (URL) -> Void = { [weak self] url in
            do {
                try Data(r.text.utf8).write(to: url, options: .atomic)
                self?.message = "\(r.commands.formatted()) Befehle nach „\(url.lastPathComponent)“ gesichert."
            } catch {
                self?.error = error.localizedDescription
            }
        }
        if let window {
            panel.beginSheetModal(for: window) { resp in if resp == .OK, let u = panel.url { write(u) } }
        } else if panel.runModal() == .OK, let u = panel.url {
            write(u)
        }
    }

    func copyToClipboard() {
        guard let r = result, !r.text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.text, forType: .string)
        message = "\(r.commands.formatted()) Befehle in die Zwischenablage kopiert."
    }
}

struct QSExportView: View {
    @ObservedObject var model: QSExportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("square.and.arrow.up", "QuickStatements exportieren",
                   "Datei für quickstatements.toolforge.org (Format v1)")
            Toggle("Nur sichtbare Zeilen (Filter, Facetten und Suche beachten)", isOn: $model.onlyVisible)
            if let w = model.working {
                HStack { ProgressView().controlSize(.small); Text(w).foregroundStyle(.secondary) }
            }
            if let e = model.error {
                Label(e, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let r = model.result {
                HStack(spacing: 10) {
                    stat("Befehle", r.commands, .accentColor)
                    stat("Items", r.items, .green)
                    stat("Neue Items", r.newItems, .blue)
                    if r.alreadySet > 0 { stat("Schon vorhanden", r.alreadySet, .secondary) }
                }
                if !r.skipped.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(QSGenerator.SkipReason.allCases, id: \.self) { reason in
                            if let rows = r.skipped[reason], !rows.isEmpty {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                    Text(reason == .invalidValue
                                         ? "\(rows.count.formatted()) Zeilen mit ungültigen Werten (diese Werte fehlen)"
                                         : "\(rows.count.formatted()) Zeilen übersprungen: \(reason.rawValue)")
                                    Spacer()
                                    Button("Zeilen zeigen") { model.onShowRows?(Set(rows), "QuickStatements: \(reason.rawValue)") }
                                        .controlSize(.small)
                                }
                                .font(.callout)
                            }
                        }
                    }
                }
                if !r.warnings.isEmpty {
                    DisclosureGroup("Hinweise (\(r.warnings.count))") {
                        ScrollView {
                            Text(r.warnings.joined(separator: "\n"))
                                .font(.caption.monospaced()).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 100)
                    }
                }
                previewTable(total: r.commands)
            }
            if let m = model.message {
                Label(m, systemImage: "checkmark.circle").foregroundStyle(.green)
            }
            HStack {
                Spacer()
                Button("Schließen") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Kopieren") { model.copyToClipboard() }.disabled(model.result?.text.isEmpty ?? true)
                Button("Als QuickStatements-Datei sichern …") { model.save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.result?.text.isEmpty ?? true)
            }
        }
        .padding(18)
        .frame(width: model.width)
    }

    private func previewTable(total: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(total > 50 ? "Vorschau (erste 50 von \(total.formatted()) Befehlen)" : "Vorschau")
                .font(.caption.bold()).foregroundStyle(.secondary)
            ScrollView {
                if model.previewRows.isEmpty {
                    Text("Keine Befehle.").foregroundStyle(.secondary).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("Item"); Text("Property"); Text("Wert"); Text("Qualifikatoren / Referenzen")
                        }
                        .font(.caption.bold()).foregroundStyle(.secondary)
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(model.previewRows) { row in
                            GridRow(alignment: .top) {
                                Text(model.display(row.item)).foregroundStyle(row.item == "CREATE" ? .blue : .primary)
                                    .lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                                Text(model.display(row.property)).lineLimit(1).frame(maxWidth: 200, alignment: .leading)
                                Text(model.display(row.value)).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(row.extraPairs.enumerated()), id: \.offset) { _, p in
                                        Text("\(model.display(p.0)) = \(model.display(p.1))").lineLimit(1)
                                    }
                                }
                                .foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            .help(row.extraPairs.map { "\($0.0) \($0.1)" }.joined(separator: "\n"))
                        }
                    }
                    .padding(8)
                    .textSelection(.enabled)
                }
            }
            .frame(height: 240)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        }
    }

    private func stat(_ title: String, _ n: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(n.formatted()).font(.title2.monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
    }
}
