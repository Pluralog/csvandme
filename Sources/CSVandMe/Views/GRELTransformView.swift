import CMCore
import SwiftUI

/// Fertige Umwandlungen als GREL-Vorlagen (ersetzen eigene „feste“ Funktionen).
struct GRELTemplate: Identifiable {
    var id: String { title }
    let title: String
    let expression: String

    static let all: [(group: String, items: [GRELTemplate])] = [
        ("Text", [
            GRELTemplate(title: "Leerzeichen bereinigen", expression: "value.trim().replace(/\\s+/, \" \")"),
            GRELTemplate(title: "GROSSBUCHSTABEN", expression: "value.toUppercase()"),
            GRELTemplate(title: "kleinbuchstaben", expression: "value.toLowercase()"),
            GRELTemplate(title: "Wörter Groß Schreiben", expression: "value.toTitlecase()"),
            GRELTemplate(title: "HTML-Entities auflösen (&amp;uuml; → ü)", expression: "value.unescape(\"html\")"),
            GRELTemplate(title: "Nur Ziffern behalten", expression: "value.replace(/\\D/, \"\")"),
            GRELTemplate(title: "Postleitzahl auf 5 Stellen", expression: "value.trim().padLeft(5)"),
        ]),
        ("Datum", [
            GRELTemplate(title: "Datum → 12.03.2024", expression: "value.toDate().toString(\"dd.MM.yyyy\")"),
            GRELTemplate(title: "Datum → 2024-03-12 (ISO)", expression: "value.toDate().toString(\"yyyy-MM-dd\")"),
            GRELTemplate(title: "Datum → Jahr", expression: "value.toDate().datePart(\"years\")"),
            GRELTemplate(title: "Datum → Wochentag", expression: "value.toDate().datePart(\"weekday\")"),
            GRELTemplate(title: "Alter in Jahren", expression: "diff(now(), value.toDate(), \"years\")"),
        ]),
        ("Zahlen", [
            GRELTemplate(title: "Text → Zahl (Dateiformat)", expression: "value.toNumber()"),
            GRELTemplate(title: "Zahl → englisch (1234.56)", expression: "value.toNumber().toString()"),
            GRELTemplate(title: "Zahl → deutsch, 2 Stellen (1.234,56)", expression: "formatNumber(value.toNumber(), 2)"),
            GRELTemplate(title: "Runden auf 2 Stellen", expression: "round(value.toNumber(), 2)"),
        ]),
        ("Teilen & Extrahieren", [
            GRELTemplate(title: "Teil vor dem ersten Komma", expression: "value.split(\",\")[0].trim()"),
            GRELTemplate(title: "Letztes Wort", expression: "value.trim().split(\" \")[-1]"),
            GRELTemplate(title: "Domain aus E-Mail", expression: "value.partition(\"@\")[2]"),
            GRELTemplate(title: "Domain aus URL", expression: "value.replace(/^\\w+:\\/\\/(www\\.)?/, \"\").split(\"/\")[0]"),
            GRELTemplate(title: "Letzter Pfadteil einer URL", expression: "value.chomp(\"/\").split(\"/\")[-1]"),
        ]),
        ("Vergleichen", [
            GRELTemplate(title: "Vergleichsschlüssel (Fingerprint)", expression: "value.fingerprint()"),
            GRELTemplate(title: "Lautschlüssel (Kölner Phonetik)", expression: "value.phonetic(\"cologne\")"),
            GRELTemplate(title: "Leer → „k. A.“", expression: "if(isBlank(value), \"k. A.\", value)"),
        ]),
    ]
}

@MainActor
final class GRELTransformModel: ObservableObject {
    enum OnError: String, CaseIterable, Identifiable {
        case keep, blank, message
        var id: String { rawValue }
        var title: String {
            switch self {
            case .keep: "Originalwert behalten"
            case .blank: "Zelle leeren"
            case .message: "Fehlermeldung eintragen"
            }
        }
    }

    struct Row {
        let before: String
        let after: String
        let isError: Bool
    }

    let targets: [AITarget]
    let columns: [AIColumn]
    let reader: CellReader
    let cellCount: Int

    @Published var expression = "" { didSet { if expression != oldValue { schedule() } } }
    @Published var onError = OnError.keep { didSet { schedule(immediately: true) } }
    @Published var newColumn = false { didSet { schedule(immediately: true) } }
    @Published var newColumnTitle = ""
    @Published private(set) var parseError: String?
    @Published private(set) var preview: [Row] = []
    @Published private(set) var stats: String?
    @Published private(set) var computing = false

    var onApply: (([(row: Int, col: Int, value: String?)], String, String?) -> Void)?
    var onClose: (() -> Void)?
    var onHelp: (() -> Void)?

    private var program: GRELProgram?
    private var work: DispatchWorkItem?
    private var token: CancelToken?
    /// Ergebnis des letzten vollständigen Laufs (für „Übernehmen“).
    private var computed: (key: String, changes: [(row: Int, col: Int, value: String?)])?

    init(targets: [AITarget], columns: [AIColumn], reader: CellReader, expression: String = "") {
        self.targets = targets
        self.columns = columns
        self.reader = reader
        cellCount = targets.reduce(0) { $0 + $1.viewRows.count }
        self.expression = expression
        newColumnTitle = targets.count == 1 ? targets[0].title + " (neu)" : ""
        schedule(immediately: true)
    }

    var canCreateColumn: Bool { targets.count == 1 }
    var canApply: Bool { program != nil && parseError == nil && !computing }

    var scopeText: String {
        let cells = "\(cellCount.formatted()) \(cellCount == 1 ? "Zelle" : "Zellen")"
        if targets.count == 1 { return "Spalte „\(targets[0].title)“ · \(cells)" }
        return "\(targets.count) Spalten · \(cells)"
    }

    var columnTitles: [String] { columns.map(\.title) }

    func insert(_ text: String) {
        expression = expression.isEmpty ? text : expression + text
    }

    private var key: String { "\(expression)|\(onError.rawValue)|\(newColumn)" }

    private func schedule(immediately: Bool = false) {
        work?.cancel()
        token?.cancel()
        computed = nil
        let w = DispatchWorkItem { [weak self] in self?.update() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediately ? 0 : 0.25), execute: w)
    }

    private func update() {
        let src = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        stats = nil
        guard !src.isEmpty else {
            program = nil
            parseError = nil
            preview = []
            return
        }
        do {
            program = try GREL.parse(src, columns: columnTitles)
            parseError = nil
        } catch {
            program = nil
            parseError = error.localizedDescription
            preview = []
            return
        }
        let job = makeJob()
        preview = job.previewRows()
        // Alle Zellen im Hintergrund: Zahl der Änderungen und Fehler
        let token = CancelToken()
        self.token = token
        computing = true
        let key = self.key
        DispatchQueue.global(qos: .userInitiated).async {
            let r = job.run(cancel: token)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.token === token, let r else { return }
                self.computing = false
                self.computed = (key, r.changes)
                var s = "\(r.changes.count.formatted()) von \(self.cellCount.formatted()) Zellen ändern sich"
                if r.errors > 0 {
                    s += " · \(r.errors.formatted()) Fehler"
                    if let m = r.firstError { s += " (z. B. \(m))" }
                }
                self.stats = s
            }
        }
    }

    private func makeJob() -> GRELJob {
        var titles: [String: Int] = [:]
        for c in columns where titles[c.title] == nil { titles[c.title] = c.viewCol }
        return GRELJob(program: program!, targets: targets, titles: titles, reader: reader,
                       onError: onError, newColumn: newColumn && canCreateColumn)
    }

    func apply() {
        guard canApply else { return }
        let name = "GREL: " + (expression.count > 40 ? String(expression.prefix(40)) + "…" : expression)
        let title = newColumn && canCreateColumn ? (newColumnTitle.trimmingCharacters(in: .whitespaces).isEmpty
            ? "Ergebnis" : newColumnTitle.trimmingCharacters(in: .whitespaces)) : nil
        if let c = computed, c.key == key {
            onApply?(c.changes, name, title)
            onClose?()
            return
        }
        computing = true
        let job = makeJob()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = job.run(cancel: nil)
            DispatchQueue.main.async { [weak self] in
                guard let self, let r else { return }
                self.onApply?(r.changes, name, title)
                self.onClose?()
            }
        }
    }

    func close() {
        token?.cancel()
        onClose?()
    }
}

/// Auswertung eines Ausdrucks über die Zielzellen (threadsicher: je Block ein Evaluator).
struct GRELJob: @unchecked Sendable {
    let program: GRELProgram
    let targets: [AITarget]
    let titles: [String: Int]
    let reader: CellReader
    let onError: GRELTransformModel.OnError
    let newColumn: Bool

    /// (neuer Text, Fehlermeldung)
    func evaluate(_ ev: GRELEvaluator, _ r: Int, _ t: AITarget) -> (String, String?) {
        let v = reader.value(r, t.viewCol)
        let reader = self.reader, titles = self.titles
        let ctx = GRELContext(value: v, columnName: t.title, rowIndex: r) { name in
            titles[name].map { reader.value(r, $0) }
        }
        let out = ev.output(ev.evaluate(program, ctx))
        if let text = out.text { return (text, nil) }
        switch onError {
        case .keep: return (newColumn ? "" : v, out.message)
        case .blank: return ("", out.message)
        case .message: return ("#FEHLER: " + (out.message ?? ""), out.message)
        }
    }

    func previewRows() -> [GRELTransformModel.Row] {
        guard let t = targets.first else { return [] }
        let ev = GRELEvaluator(dialect: reader.dialect)
        return t.viewRows.prefix(8).map { r in
            let (n, err) = evaluate(ev, r, t)
            return GRELTransformModel.Row(before: reader.value(r, t.viewCol), after: err.map { "⚠︎ " + $0 } ?? n, isError: err != nil)
        }
    }

    func run(cancel: CancelToken?) -> (changes: [(row: Int, col: Int, value: String?)], errors: Int, firstError: String?)? {
        typealias Part = (changes: [(row: Int, col: Int, value: String?)], errors: Int, first: String?)
        var jobs: [(Int, Range<Int>)] = []
        let chunk = 16_384
        for (ti, t) in targets.enumerated() {
            var lo = 0
            while lo < t.viewRows.count {
                jobs.append((ti, lo..<min(t.viewRows.count, lo + chunk)))
                lo += chunk
            }
        }
        var parts = [Part](repeating: ([], 0, nil), count: jobs.count)
        parts.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: jobs.count) { ji in
                if cancel?.isCancelled == true { return }
                let (ti, range) = jobs[ji]
                let t = targets[ti]
                let ev = GRELEvaluator(dialect: reader.dialect)
                var part: Part = ([], 0, nil)
                for i in range {
                    if i & 0x3FF == 0 && cancel?.isCancelled == true { return }
                    let r = t.viewRows[i]
                    let (n, err) = evaluate(ev, r, t)
                    if let err {
                        part.errors += 1
                        if part.first == nil { part.first = err }
                    }
                    let old = newColumn ? "" : reader.value(r, t.viewCol)
                    if n != old { part.changes.append((t.sourceRows[i], t.sourceCol, n)) }
                }
                (base + ji).pointee = part
            }
        }
        if cancel?.isCancelled == true { return nil }
        var changes: [(row: Int, col: Int, value: String?)] = []
        var errors = 0
        var first: String?
        for p in parts {
            changes += p.changes
            errors += p.errors
            if first == nil { first = p.first }
        }
        return (changes, errors, first)
    }
}

struct GRELTransformView: View {
    @ObservedObject var model: GRELTransformModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "function")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spalte umwandeln (GREL)").font(.headline)
                    Text(model.scopeText).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                templatesMenu
                Button { model.onHelp?() } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless)
                    .help("GREL-Hilfe: alle Funktionen mit Beispielen")
            }

            TextField("z. B. value.trim().toTitlecase()", text: $model.expression, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .autocorrectionDisabled()
            HStack(spacing: 4) {
                Text("value = Zellwert · [Spalte] = andere Spalte · Text in \"…\" · Regex /…/")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                columnsMenu
            }
            if let e = model.parseError {
                Label(e, systemImage: "xmark.octagon").foregroundStyle(.red).font(.callout)
            }

            HStack(spacing: 16) {
                Picker("Bei Fehler:", selection: $model.onError) {
                    ForEach(GRELTransformModel.OnError.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if model.canCreateColumn {
                    Toggle("In neue Spalte:", isOn: $model.newColumn)
                    TextField("Titel", text: $model.newColumnTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                        .disabled(!model.newColumn)
                }
            }

            if !model.preview.isEmpty { previewTable }
            HStack(spacing: 6) {
                if model.computing { ProgressView().controlSize(.small) }
                if let s = model.stats { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }

            HStack {
                Text("Kompatibel mit OpenRefine-GREL").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen") { model.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Übernehmen") { model.apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canApply)
            }
        }
        .padding(18)
        .frame(width: 620)
        .onAppear { focused = true }
    }

    private var templatesMenu: some View {
        Menu("Vorlagen") {
            ForEach(GRELTemplate.all, id: \.group) { g in
                Section(g.group) {
                    ForEach(g.items) { t in
                        Button(t.title) { model.expression = t.expression }
                    }
                }
            }
        }
        .fixedSize()
    }

    private var columnsMenu: some View {
        Menu("Spalte einfügen") {
            ForEach(model.columnTitles, id: \.self) { t in
                Button(t) { model.insert("[\(t)]") }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    private var previewTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Vorher").font(.caption.bold()).foregroundStyle(.secondary)
                Text("")
                Text(model.newColumn && model.canCreateColumn ? "Neue Spalte" : "Nachher")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            Divider()
            ForEach(Array(model.preview.enumerated()), id: \.offset) { _, row in
                GridRow {
                    cell(row.before).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                    cell(row.after).foregroundStyle(row.isError ? AnyShapeStyle(.red)
                        : row.after == row.before ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
    }

    private func cell(_ s: String) -> some View {
        Text(s.isEmpty ? "–" : s)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.system(.body, design: .monospaced))
    }
}
