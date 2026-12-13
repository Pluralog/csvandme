import AppIntents
import AppKit
import CMCore
import Foundation
import UniformTypeIdentifiers

// Shortcuts actions (5.1): the automation path of the App Store variant. Shortcuts hands over files
// as `IntentFile` together with the right to read them, so everything works in the sandbox; results
// are returned as files the next action (or “Save File”) receives.

/// Output formats offered in Shortcuts.
enum IntentFormat: String, AppEnum {
    case csv, csvExcel, tsv, xlsx, ods, json, jsonLines, markdown, html, sql

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Table Format" }
    static var caseDisplayRepresentations: [IntentFormat: DisplayRepresentation] {
        [.csv: "CSV", .csvExcel: "CSV for Excel", .tsv: "TSV", .xlsx: "Excel (XLSX)", .ods: "OpenDocument (ODS)",
         .json: "JSON", .jsonLines: "JSON Lines", .markdown: "Markdown", .html: "HTML", .sql: "SQL"]
    }

    var output: OutputFormat { OutputFormat(rawValue: rawValue) ?? .csv }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case unreadable(String)
    case recipe(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unreadable(let m): "The table could not be read: \(m)"
        case .recipe(let m): "The recipe could not be applied: \(m)"
        }
    }
}

/// Shared helpers: an `IntentFile` as a local file (temporary copy) and a result file.
enum IntentIO {
    static func workDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("intents-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func local(_ file: IntentFile, in dir: URL) throws -> URL {
        let name = file.filename.isEmpty ? "table.csv" : file.filename
        let url = dir.appendingPathComponent(name)
        try file.data.write(to: url)
        return url
    }

    static func load(_ url: URL) throws -> (SourceTable, Dialect) {
        do { return try Converter.load(url) } catch { throw IntentFailure.unreadable(error.localizedDescription) }
    }

    static func write(_ model: TableModel, format: OutputFormat, dialect: Dialect, name: String, in dir: URL) throws -> IntentFile {
        let out = dir.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
        try TableWriter.write(model.snapshot(), format: format, dialect: format.dialect(basedOn: dialect), to: out)
        return IntentFile(fileURL: out, filename: out.lastPathComponent, type: UTType(filenameExtension: format.fileExtension))
    }

    /// File name without the (inner) extension: “orders.csv.gz” → “orders”.
    static func baseName(_ file: IntentFile) -> String {
        var u = URL(fileURLWithPath: file.filename.isEmpty ? "table.csv" : file.filename).deletingPathExtension()
        if ["csv", "tsv", "txt"].contains(u.pathExtension.lowercased()) { u = u.deletingPathExtension() }
        return u.lastPathComponent
    }
}

struct ConvertTableIntent: AppIntent {
    static var title: LocalizedStringResource = "Convert Table"
    static var description = IntentDescription("Converts a table (CSV, TSV, XLSX, ODS, XML, JSON, also .gz/.zip) into another format.")

    @Parameter(title: "Table") var file: IntentFile
    @Parameter(title: "Format", default: .xlsx) var format: IntentFormat

    static var parameterSummary: some ParameterSummary { Summary("Convert \(\.$file) to \(\.$format)") }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let dir = try IntentIO.workDir()
        let (src, d) = try IntentIO.load(try IntentIO.local(file, in: dir))
        let model = TableModel(source: src, dialect: d)
        return .result(value: try IntentIO.write(model, format: format.output, dialect: d, name: IntentIO.baseName(file), in: dir))
    }
}

struct ApplyRecipeIntent: AppIntent {
    static var title: LocalizedStringResource = "Apply Recipe"
    static var description = IntentDescription("Applies a csv|and|me recipe (or an OpenRefine operation history) to a table and returns the result.")

    @Parameter(title: "Table") var file: IntentFile
    @Parameter(title: "Recipe") var recipe: IntentFile
    @Parameter(title: "Format", default: .csv) var format: IntentFormat

    static var parameterSummary: some ParameterSummary { Summary("Apply \(\.$recipe) to \(\.$file) as \(\.$format)") }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let dir = try IntentIO.workDir()
        let (src, d) = try IntentIO.load(try IntentIO.local(file, in: dir))
        let model = TableModel(source: src, dialect: d)
        do {
            let r = try Recipe.load(recipe.data).recipe
            _ = try StepRunner.apply(r.steps, to: model)
        } catch {
            throw IntentFailure.recipe(error.localizedDescription)
        }
        return .result(value: try IntentIO.write(model, format: format.output, dialect: d, name: IntentIO.baseName(file), in: dir))
    }
}

struct ProfileTableIntent: AppIntent {
    static var title: LocalizedStringResource = "Create Table Profile"
    static var description = IntentDescription("Describes every column of a table: type, filled cells, distinct values, issues — as a table.")

    @Parameter(title: "Table") var file: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let dir = try IntentIO.workDir()
        let (src, d) = try IntentIO.load(try IntentIO.local(file, in: dir))
        let model = TableModel(source: src, dialect: d)
        let input = model.pipelineInput()
        let rows = model.allRowsInOrder
        var out = [[String(localized: "Column"), String(localized: "Type"), String(localized: "Filled"), String(localized: "Empty"),
                    String(localized: "Distinct values"), String(localized: "Minimum"), String(localized: "Maximum"),
                    String(localized: "Issues")]]
        let np = NumberParser(dialect: d)
        for c in model.columnOrder {
            guard let p = ColumnProfiler.profile(input, rows: rows, column: c, title: model.title(forSource: c)) else { continue }
            let kind = p.kind == .number ? String(localized: "Number") : p.kind == .date ? String(localized: "Date") : String(localized: "Text")
            out.append([p.title, kind, String(p.filled), String(p.empty), String(p.distinct),
                        p.min.map(np.format) ?? "", p.max.map(np.format) ?? "",
                        p.issues.map { "\($0.title) (\($0.rows.count))" }.joined(separator: "; ")])
        }
        let profile = TableModel(source: SourceTable(provider: ArrayRowProvider(rows: out), fromRow: 1, hasHeader: true), dialect: d)
        return .result(value: try IntentIO.write(profile, format: .csv, dialect: d,
                                                 name: IntentIO.baseName(file) + " – " + String(localized: "Profile"), in: dir))
    }
}

struct TableFromTextIntent: AppIntent {
    static var title: LocalizedStringResource = "Make Table from Text"
    static var description = IntentDescription("Turns text into a table — tab-separated cells, CSV with any separator, or an HTML table — and returns it as a file.")

    @Parameter(title: "Text") var text: String
    @Parameter(title: "Format", default: .csv) var format: IntentFormat
    @Parameter(title: "Open in csv|and|me", default: false) var open: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Make \(\.$format) table from \(\.$text)") { \.$open }
    }

    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let plain = PastedTable.text(tsv: nil, html: text.contains("<table") ? text : nil, plain: text) ?? text
        let ts = TextSource(data: Data(plain.utf8))
        let d = ts.sniffed
        let model = TableModel(source: SourceTable(provider: ts.provider(for: d), fromRow: d.fromRow, hasHeader: d.hasHeader), dialect: d)
        let dir = try IntentIO.workDir()
        let file = try IntentIO.write(model, format: format.output, dialect: d, name: String(localized: "Table"), in: dir)
        if open, let url = file.fileURL {
            await MainActor.run { NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
        }
        return .result(value: file)
    }
}

struct CSVandMeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ConvertTableIntent(), phrases: ["Convert a table with \(.applicationName)"],
                    shortTitle: "Convert Table", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: ApplyRecipeIntent(), phrases: ["Apply a recipe with \(.applicationName)"],
                    shortTitle: "Apply Recipe", systemImageName: "list.bullet.rectangle")
        AppShortcut(intent: ProfileTableIntent(), phrases: ["Profile a table with \(.applicationName)"],
                    shortTitle: "Table Profile", systemImageName: "chart.bar.doc.horizontal")
        AppShortcut(intent: TableFromTextIntent(), phrases: ["Make a table from text with \(.applicationName)"],
                    shortTitle: "Table from Text", systemImageName: "tablecells")
    }
}
