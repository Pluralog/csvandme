import AppKit
import CMCore
import CMWikidata
import SwiftUI
import UniformTypeIdentifiers

// MARK: Schema bearbeiten

@MainActor
final class QSSchemaModel: ObservableObject {
    /// Copied references (app-wide, can also be pasted into another document).
    private static var referenceClipboard: [QSSnak] = []

    @Published var schema: QSSchema
    @Published private(set) var labels: [String: String] = [:]
    /// property → Wikidata datatype (e.g. for the language field with monolingual text)
    @Published private(set) var datatypes: [String: String] = [:]
    /// property → constraints (units, qualifiers, reference …), only properties that have such
    @Published private(set) var constraints: [String: WDConstraints] = [:]
    @Published private(set) var clipboardCount = QSSchemaModel.referenceClipboard.count
    let columns: [String]
    let wikidataColumns: [String]
    /// column title → sample value (first non-empty cell, as text)
    let samples: [String: String]
    /// width of the dialog (adapts to the window)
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
        loadDatatypes()
    }

    var missingColumns: [String] { schema.columns.filter { !columns.contains($0) } }

    func loadLabels(_ extra: [String] = []) {
        let ps = Array(Set(schema.properties + extra)).filter { labels[$0] == nil }
        guard !ps.isEmpty else { return }
        Task { [weak self] in
            guard let t = try? await WikidataAPI.terms(ps, languages: WikidataPrefs.languages) else { return }
            for (k, v) in t { self?.labels[k] = v.label }
        }
    }

    func remember(_ r: WDEntityRef) {
        labels[r.id] = r.name
        if WDIDs.isPropertyID(r.id) { loadDatatypes([r.id]) }
    }

    /// Datatypes of the properties (cached on disk, so mostly without network).
    func loadDatatypes(_ extra: [String] = []) {
        let ps = (schema.properties + extra).filter { datatypes[$0] == nil }
        guard !ps.isEmpty else { return }
        Task { [weak self] in
            guard let t = try? await WikidataAPI.datatypes(ps) else { return }
            self?.datatypes.merge(t) { _, b in b }
        }
        loadConstraints(ps)
    }

    /// Constraints of the properties (disk cache) and labels of the qualifiers and units mentioned
    /// in them (units only for manageable lists, see `unitMenuLimit`).
    private func loadConstraints(_ ps: [String]) {
        Task { [weak self] in
            guard let c = try? await WikidataAPI.constraints(ps) else { return }
            self?.constraints.merge(c) { _, b in b }
            let ids = c.values.flatMap { $0.units.prefix(QSSourcePicker.unitMenuLimit) + $0.requiredQualifiers }
            self?.loadLabels(ids)
        }
    }

    func unitWord(_ property: String) -> String { constraints[property]?.isCurrency == true ? String(localized: "Currency") : String(localized: "Unit") }

    /// Notes about constraints that can already be seen from the schema (qualifiers, reference,
    /// scope).
    func hints(_ st: QSStatement) -> [String] {
        QSSchemaHints.hints(for: st, constraints: constraints, label: label)
    }

    /// Whether the source (fixed value or column) needs a unit for this property but has none.
    func lacksUnit(_ property: String, _ source: QSSource) -> Bool {
        datatypes[property] == "quantity" && constraints[property]?.requiresUnit == true
            && source.today != true && source.item == nil && !source.isEmpty && (source.unit ?? "").isEmpty
    }

    func label(_ p: String) -> String { labels[p].map { "\($0) (\(p))" } ?? p }

    var canSave: Bool { problems.isEmpty }

    /// Why it cannot be saved yet.
    var problems: [String] {
        var out: [String] = []
        if schema.itemColumn.isEmpty { out.append(String(localized: "Item column missing")) }
        for st in schema.statements {
            let name = st.property.isEmpty ? String(localized: "Statement without property") : label(st.property)
            if st.property.isEmpty { out.append(String(localized: "Statement without property")) }
            if st.value.isEmpty { out.append(String(localized: "\(name): value missing")) }
            if st.qualifiers.contains(where: { $0.property.isEmpty }) { out.append(String(localized: "\(name): qualifier without property")) }
            if st.references.contains(where: { $0.property.isEmpty }) { out.append(String(localized: "\(name): reference without property")) }
            if lacksUnit(st.property, st.value) { out.append(String(localized: "\(name): \(unitWord(st.property)) missing")) }
            for q in st.qualifiers + st.references where lacksUnit(q.property, q.value) {
                out.append(String(localized: "\(name): \(unitWord(q.property)) for \(label(q.property)) missing"))
            }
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
                                             references: s.references.map(Self.copy), onlyIfEmpty: s.onlyIfEmpty,
                                             distinctQualifiers: s.distinctQualifiers), at: i + 1)
    }

    func remove(_ id: UUID) { schema.statements.removeAll { $0.id == id } }

    // MARK: Copy/apply references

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

    /// Set this statement's references on all other statements (replaces their references).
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
                   String(localized: "Which columns produce which statements — saved next to the file (.wikidata.json)"))
                .padding(.bottom, 10)
            if !model.missingColumns.isEmpty {
                Label(String(localized: "Missing columns: ") + model.missingColumns.map { "“\($0)”" }.joined(separator: ", "),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout)
                    .padding(.bottom, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StepSection(1, String(localized: "Item"), String(localized: "Column with the Wikidata items. Confirmed cells edit the item, “New item” creates one (identical cells = one item).")) {
                        Picker("", selection: $model.schema.itemColumn) {
                            ForEach(model.wikidataColumns + model.columns.filter { !model.wikidataColumns.contains($0) }, id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 300)
                    }
                    StepSection(2, String(localized: "Labels"), String(localized: "Label, description and alias per language.")) { termsTable }
                    StepSection(3, String(localized: "Statements"), String(localized: "Property = value, below it qualifiers and references.")) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach($model.schema.statements) { $st in
                                StatementCard(statement: $st, model: model)
                            }
                            Button { model.addStatement() } label: { Label("Add Statement", systemImage: "plus") }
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
                Button("Cancel") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Save") { model.onSave?(model.schema); model.onClose?() }.disabled(!model.canSave)
                Button("Save and Export…") {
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
                        Text("Kind").font(.caption).foregroundStyle(.secondary)
                        Text("Language").font(.caption).foregroundStyle(.secondary)
                        Text("Value").font(.caption).foregroundStyle(.secondary)
                        Text("")
                    }
                    ForEach($model.schema.terms) { $t in
                        GridRow {
                            Picker("", selection: $t.kind) {
                                ForEach(QSTerm.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden().frame(width: 130)
                            TextField(WikidataPrefs.language, text: $t.lang).frame(width: 50)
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
                } label: { Label("Add Label", systemImage: "plus") }
                Spacer()
                Toggle("Also for existing items (otherwise only new ones)", isOn: $model.schema.termsForExistingItems)
            }
            .controlSize(.small)
        }
    }
}

/// A statement as a card: header line property = value, below it indented qualifiers and
/// references.
struct StatementCard: View {
    @Binding var statement: QSStatement
    @ObservedObject var model: QSSchemaModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                QSPropertyField(property: $statement.property, model: model, placeholder: String(localized: "Property of the statement"))
                    .frame(width: 270, alignment: .leading)
                Text("=").foregroundStyle(.secondary).padding(.top, 4)
                QSSourcePicker(source: $statement.value, columns: model.columns, allowToday: true, allowItem: true,
                               samples: model.samples, datatype: model.datatypes[statement.property],
                               units: model.constraints[statement.property], labels: model.labels)
                Menu {
                    Button("Copy References") { model.copyReferences(of: statement.id) }
                        .disabled(statement.references.isEmpty)
                    Button(model.clipboardCount > 0 ? "Paste References (\(model.clipboardCount))" : "Paste References") {
                        model.pasteReferences(into: statement.id)
                    }
                    .disabled(model.clipboardCount == 0)
                    Button("Apply References to All Statements") { model.applyReferencesToAll(from: statement.id) }
                        .disabled(statement.references.isEmpty || model.schema.statements.count < 2)
                    Divider()
                    Button("Duplicate Statement") { model.duplicate(statement.id) }
                    Button("Delete Statement", role: .destructive) { model.remove(statement.id) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
            }
            Toggle("Only add if the item has no value for this property yet", isOn: $statement.onlyIfEmpty)
                .controlSize(.small)
            distinctToggles
            hintList

            snakList(String(localized: "Qualifiers"), $statement.qualifiers, placeholder: String(localized: "Qualifier, e.g. start time"))
            snakList(String(localized: "References"), $statement.references, placeholder: String(localized: "Reference, e.g. reference URL, retrieved"))

            HStack(spacing: 10) {
                Button { statement.qualifiers.append(QSSnak(property: "", value: .constant(""))) } label: {
                    Label("Qualifier", systemImage: "plus")
                }
                Button { statement.references.append(QSSnak(property: "", value: .now)) } label: {
                    Label("Reference", systemImage: "plus")
                }
            }
            .controlSize(.small)
            .padding(.leading, 22)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
    }

    /// Violations of property constraints that can already be seen from the schema (hint only).
    @ViewBuilder
    private var hintList: some View {
        let hints = model.hints(statement)
        if !hints.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(hints, id: \.self) { h in
                    Label(h, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            .help("Constraints of the property on Wikidata — only a hint, exporting is still possible.")
            .padding(.leading, 22)
        }
    }

    /// Qualifiers of the statement by which “only if no value” can distinguish.
    private var distinctCandidates: [String] {
        var seen = Set<String>()
        return statement.qualifiers.map(\.property).filter { WDIDs.isPropertyID($0) && seen.insert($0).inserted }
    }

    /// “Only if no value” per qualifier value: e.g. donations (P8093) for 2024 despite a value for
    /// 2023.
    @ViewBuilder
    private var distinctToggles: some View {
        if statement.onlyIfEmpty, !distinctCandidates.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Don't count existing values with a different qualifier value:")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(distinctCandidates, id: \.self) { p in
                    Toggle("Distinguish by \(model.label(p))", isOn: Binding(
                        get: { statement.distinctQualifiers.contains(p) },
                        set: { on in
                            statement.distinctQualifiers.removeAll { $0 == p }
                            if on { statement.distinctQualifiers.append(p) }
                        }))
                }
            }
            .controlSize(.small)
            .padding(.leading, 22)
        }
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
                                       samples: model.samples, datatype: model.datatypes[q.property],
                                       units: model.constraints[q.property], labels: model.labels)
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

/// P number with search; shows the label as soon as it is known.
struct QSPropertyField: View {
    @Binding var property: String
    @ObservedObject var model: QSSchemaModel
    var placeholder = String(localized: "Search property…")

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

/// Fixed value | Fixed QID | Today | Column … — fixed values first.
struct QSSourcePicker: View {
    @Binding var source: QSSource
    let columns: [String]
    let allowToday: Bool
    var allowItem = true
    /// Spaltentitel → Beispielwert
    var samples: [String: String] = [:]
    /// datatype of the property; monolingual text asks for the language, quantities for the unit
    var datatype: String? = nil
    /// allowed units of the property (quantities)
    var units: WDConstraints? = nil
    /// QID → label (for the unit menu)
    var labels: [String: String] = [:]

    /// Longer lists of allowed units (e.g. all currencies) only via search
    static let unitMenuLimit = 40

    private var needsLanguage: Bool {
        datatype == "monolingualtext" && source.today != true && source.item == nil
    }

    private var needsUnit: Bool {
        datatype == "quantity" && source.today != true && source.item == nil
    }

    private var tag: Binding<String> {
        Binding(get: {
            if source.today == true { return "#today" }
            if source.item != nil { return "#item" }
            if let c = source.column { return "col:" + c }
            return "#const"
        }, set: { v in
            var s = source.keepingOptions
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
                Text("Fixed value").tag("#const")
                if allowItem { Text("Fixed QID").tag("#item") }
                if allowToday { Text("Today").tag("#today") }
                Divider()
                ForEach(columns, id: \.self) { Text("Column “\($0)”").tag("col:" + $0) }
            }
            .labelsHidden()
            .frame(minWidth: 150, idealWidth: 250, maxWidth: 290)
            .help(source.column.map { "Column “\($0)”" } ?? "")
            .layoutPriority(1)
            if source.today == true {
                Text(WDTime.display(WDTime.today())).foregroundStyle(.secondary).padding(.top, 4)
            } else if let c = source.column {
                sampleText(samples[c])
            } else if let item = source.item {
                if item.isEmpty {
                    EntitySearchField(kind: .entity, placeholder: String(localized: "Search item, e.g. Germany")) { r in
                        var s = source.keepingOptions
                        s.item = r.id
                        s.itemLabel = r.name
                        source = s
                    }
                    .frame(minWidth: 180)
                } else {
                    EntityChip(ref: WDEntityRef(id: item, name: source.itemLabel ?? item)) {
                        var s = source.keepingOptions
                        s.item = ""
                        source = s
                    }
                    .frame(maxWidth: 360, alignment: .leading)
                    .padding(.top, 2)
                }
            } else {
                TextField(needsLanguage ? "Text, e.g. Annual report 2026" : "Text, number, date …",
                          text: Binding(get: { source.constant ?? "" }, set: { source.constant = $0 }))
                    .frame(minWidth: 120, maxWidth: 320)
            }
            if needsLanguage { languageField }
            if needsUnit { unitField }
            Spacer(minLength: 0)
        }
    }

    /// Unit or currency for numbers without their own unit (required if the property only allows
    /// certain units — e.g. donations P8093 only currencies).
    @ViewBuilder
    private var unitField: some View {
        let required = units?.requiresUnit == true
        let currency = units?.isCurrency == true
        let word = currency ? String(localized: "Currency") : String(localized: "Unit")
        let menuUnits = (units?.units ?? []).prefix(Self.unitMenuLimit)
        HStack(alignment: .top, spacing: 4) {
            Text(word).foregroundStyle(.secondary).padding(.top, 4)
            if let u = source.unit, !u.isEmpty {
                EntityChip(ref: WDEntityRef(id: u, name: source.unitLabel ?? labels[u] ?? u)) {
                    source.unit = nil
                    source.unitLabel = nil
                }
                .padding(.top, 2)
            } else {
                EntitySearchField(kind: .entity, placeholder: currency ? String(localized: "e.g. euro") : required ? String(localized: "Required, e.g. metre") : String(localized: "optional, e.g. metre")) { r in
                    source.unit = r.id
                    source.unitLabel = r.name
                }
                .frame(minWidth: 140, maxWidth: 200)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(required ? Color.red : Color.clear))
                .help(required ? "This property needs a \(word) — numbers are exported with it (e.g. 1500U4916 = 1500 euros). Wikidata cells with their own unit keep it."
                               : "Unit for numbers without their own unit")
                if !menuUnits.isEmpty {
                    Menu {
                        ForEach(Array(menuUnits), id: \.self) { u in
                            Button(labels[u].map { "\($0) (\(u))" } ?? u) {
                                source.unit = u
                                source.unitLabel = labels[u]
                            }
                        }
                    } label: { Image(systemName: "list.bullet") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.top, 4)
                        .help(currency ? "Allowed currencies of this property" : "Allowed units of this property")
                }
            }
        }
        .onAppear {
            // exactly one allowed unit: preselect it
            if required, (source.unit ?? "").isEmpty, let only = units?.units.first, units?.units.count == 1 {
                source.unit = only
                source.unitLabel = labels[only]
            }
        }
    }

    /// Language for monolingual text (required; prefilled with the Wikidata language from the
    /// settings).
    private var languageField: some View {
        let valid = QSGenerator.isLanguageCode(source.lang ?? "")
        return HStack(spacing: 4) {
            Text("Language").foregroundStyle(.secondary)
            TextField(WikidataPrefs.language, text: Binding(get: { source.lang ?? "" },
                                         set: { source.lang = $0.trimmingCharacters(in: .whitespaces).lowercased() }))
                .frame(width: 50)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(valid ? Color.clear : Color.red))
                .help(valid ? "Language code of the text (de, en, fr …)" : "Please enter a language code (de, en, fr …)")
        }
        .padding(.top, 2)
        .onAppear { if source.lang == nil { source.lang = WikidataPrefs.language } }
    }

    /// Sample value of the chosen column (first non-empty cell).
    private func sampleText(_ s: String?) -> some View {
        Text(s.map { "e.g. “\($0)”" } ?? "Column is empty")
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
        /// qualifiers/references as (property, value)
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
    /// labels for properties and items in the preview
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
        working = String(localized: "Loading datatypes…")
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
                notes.append(String(localized: "Datatypes of the properties not loaded (\(error.localizedDescription)) — values are converted according to their content."))
            }
            var constraints: [String: WDConstraints] = [:]
            do {
                constraints = try await WikidataAPI.constraints(schema.properties)
            } catch {
                notes.append(String(localized: "Constraints of the properties not loaded (\(error.localizedDescription)) — they are not checked."))
            }
            var existing: [String: Set<String>] = [:]
            var existingQualified: [String: [String: [QSQualifierValues]]] = [:]
            let checkProps = schema.onlyIfEmptyProperties
            let checkQualified = schema.onlyIfEmptyQualified
            if !checkProps.isEmpty || !checkQualified.isEmpty {
                self?.working = String(localized: "Checking existing values on Wikidata…")
                var ids = Set<String>()
                for r in input.rows {
                    if let raw = input.value(r, schema.itemColumn), let c = WDCell.parse(raw), c.status == .matched, c.ids.count == 1 {
                        ids.insert(c.ids[0])
                    }
                }
                do {
                    existing = try await WDExisting.fetch(items: Array(ids), properties: checkProps)
                    existingQualified = try await WDExisting.fetchQualified(items: Array(ids), qualified: checkQualified)
                } catch {
                    // without a check better omit than add twice
                    schema.statements.removeAll { $0.onlyIfEmpty }
                    notes.append(String(localized: "Existing values could not be checked (\(error.localizedDescription)). Statements with “only if no value exists” are therefore missing."))
                }
            }
            if Task.isCancelled { return }
            self?.working = String(localized: "Generating…")
            let s = schema, ex = existing, exq = existingQualified, cs = constraints
            let r = await Task.detached {
                QSGenerator.generate(schema: s, rows: input.rows, value: input.value, datatypes: types,
                                     numbers: numbers, rowLabel: input.rowLabel, existing: ex, existingQualified: exq,
                                     constraints: cs)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.result = r
            self.error = notes.isEmpty ? nil : notes.joined(separator: "\n")
            self.working = nil
            self.loadLabels(schema: s)
        }
    }

    /// Labels of the properties (schema) and of the items/properties in the first 50 commands.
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

    /// “S854” → “P854”, “Q64” → “Q64”; otherwise nil.
    static func entityID(_ token: String) -> String? {
        if WDIDs.isItemID(token) || WDIDs.isPropertyID(token) { return token }
        if token.first == "S", WDIDs.isPropertyID("P" + token.dropFirst()) { return "P" + token.dropFirst() }
        return nil
    }

    /// “country (P17)”, “Germany (Q183)”, “Label (de)” — otherwise unchanged.
    func display(_ token: String) -> String {
        if let id = Self.entityID(token), let l = labels[id] { return "\(l) (\(token))" }
        if token.count >= 2, let k = token.first, "LDA".contains(k), token.dropFirst().allSatisfy({ $0.isLetter || $0 == "-" }),
           token.dropFirst().count <= 12, token != "LAST" {
            let kind = k == "L" ? String(localized: "Label") : k == "D" ? String(localized: "Description") : String(localized: "Alias")
            return "\(kind) (\(token.dropFirst()))"
        }
        return token
    }

    /// First 50 commands as a table.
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
        // timestamp in the name: several exports of the same table don't overwrite each other
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        panel.nameFieldStringValue = "\(baseName)_\(stamp.string(from: Date())).qs.txt"
        let write: (URL) -> Void = { [weak self] url in
            do {
                try Data(r.text.utf8).write(to: url, options: .atomic)
                self?.message = String(localized: "\(r.commands.formatted()) commands saved to “\(url.lastPathComponent)”.")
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
        message = String(localized: "\(r.commands.formatted()) commands copied to the clipboard.")
    }
}

struct QSExportView: View {
    @ObservedObject var model: QSExportModel
    @State private var violationsExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("square.and.arrow.up", String(localized: "Export QuickStatements"),
                   String(localized: "File for quickstatements.toolforge.org (format v1)"))
            Toggle("Only visible rows (respect filters, facets and search)", isOn: $model.onlyVisible)
            if let w = model.working {
                HStack { ProgressView().controlSize(.small); Text(w).foregroundStyle(.secondary) }
            }
            if let e = model.error {
                Label(e, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let r = model.result {
                HStack(spacing: 10) {
                    stat(String(localized: "Commands"), r.commands, .accentColor)
                    stat(String(localized: "Items"), r.items, .green)
                    stat(String(localized: "New items"), r.newItems, .blue)
                    if r.alreadySet > 0 { stat(String(localized: "Already present"), r.alreadySet, .secondary) }
                }
                if !r.skipped.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(QSGenerator.SkipReason.allCases, id: \.self) { reason in
                            if let rows = r.skipped[reason], !rows.isEmpty {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                    Text(reason == .invalidValue
                                         ? "\(rows.count.formatted()) rows with invalid values (these values are missing)"
                                         : "\(rows.count.formatted()) rows skipped: \(reason.title)")
                                    Spacer()
                                    Button("Show Rows") { model.onShowRows?(Set(rows), "QuickStatements: \(reason.title)") }
                                        .controlSize(.small)
                                }
                                .font(.callout)
                            }
                        }
                    }
                }
                if !r.violations.isEmpty { violationList(r.violations) }
                if !r.warnings.isEmpty {
                    DisclosureGroup("Notes (\(r.warnings.count))") {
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
                Button("Close") { model.onClose?() }.keyboardShortcut(.cancelAction)
                Button("Copy") { model.copyToClipboard() }.disabled(model.result?.text.isEmpty ?? true)
                Button("Save as QuickStatements File…") { model.save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.result?.text.isEmpty ?? true)
            }
        }
        .padding(18)
        .frame(width: model.width)
    }

    /// Violations of property constraints — like the “issues” in OpenRefine, warnings only.
    private func violationList(_ vs: [QSViolation]) -> some View {
        DisclosureGroup(isExpanded: $violationsExpanded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(vs) { v in
                        HStack(alignment: .top) {
                            Image(systemName: v.mandatory ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                                .foregroundStyle(v.mandatory ? .orange : .yellow)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(v.kind.title) · \(model.display(v.property))\(v.context.map { " (\($0))" } ?? ""): \(v.message)")
                                Text("\(v.rows.count.formatted()) rows — \(v.example)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    .help(v.example)
                            }
                            Spacer()
                            Button("Show Rows") {
                                model.onShowRows?(Set(v.rows), String(localized: "Constraint: \(v.kind.title) \(v.property)"))
                            }
                            .controlSize(.small)
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
        } label: {
            Label("Constraints violated (\(vs.count)) — the commands are included anyway", systemImage: "checklist")
                .font(.callout)
                .help("Checked like in OpenRefine: format, unit, range, allowed values, qualifiers, reference, scope, single value and distinct value within this export. Filled symbols = mandatory constraint.")
        }
    }

    private func previewTable(total: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(total > 50 ? "Preview (first 50 of \(total.formatted()) commands)" : "Preview")
                .font(.caption.bold()).foregroundStyle(.secondary)
            ScrollView {
                if model.previewRows.isEmpty {
                    Text("No commands.").foregroundStyle(.secondary).padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                        GridRow {
                            Text("Item"); Text("Property"); Text("Value"); Text("Qualifiers / References")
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
