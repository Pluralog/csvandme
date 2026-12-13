import Foundation

/// Applies a recipe to every table file of a folder and writes the results into another folder
/// (“Apply Recipe to Folder…”). Each file gets a private `TableModel`; nothing is shared with open
/// documents. Files are processed one after another (each step parallelizes internally).
public enum RecipeBatch {
    /// nil = same as the input: text files keep their dialect (CSV), XLSX/ODS stay XLSX/ODS,
    /// XML/JSON become CSV.
    public typealias Format = OutputFormat?

    public struct FileResult: Sendable, Identifiable {
        public let id = UUID()
        public let input: URL
        public let output: URL?
        /// nil = success
        public let error: String?
        public let rows: Int
    }

    static let inputExtensions: Set<String> = ["csv", "tsv", "tab", "txt", "xlsx", "xlsm", "ods", "xml", "json", "jsonl", "ndjson", "gz", "zip"]

    /// Table files directly in the folder (not in subfolders), sorted by name.
    public static func inputFiles(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return urls.filter { inputExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public static func outputURL(for input: URL, in folder: URL, format: Format) -> URL {
        if CompressedFile.isCompressed(input) {
            // orders.csv.gz → orders.csv
            let inner = input.deletingPathExtension()
            let ext = format?.fileExtension ?? (inner.pathExtension.isEmpty ? "csv" : inner.pathExtension)
            return folder.appendingPathComponent(inner.deletingPathExtension().lastPathComponent).appendingPathExtension(ext)
        }
        let base = input.deletingPathExtension().lastPathComponent
        let ext: String
        if let format { ext = format.fileExtension } else {
            switch InputKind.detect(input) {
            case .text: ext = input.pathExtension.isEmpty ? "csv" : input.pathExtension
            case .xlsx: ext = "xlsx"
            case .ods: ext = "ods"
            default: ext = "csv"
            }
        }
        return folder.appendingPathComponent(base).appendingPathExtension(ext)
    }

    /// One file: load, apply the steps, write. Returns the number of rows written.
    public static func process(_ input: URL, recipe: Recipe, to output: URL, format: Format,
                               cancel: CancelToken? = nil) throws -> Int {
        let (src, d) = try Converter.load(input)
        let model = TableModel(source: src, dialect: d)
        _ = try StepRunner.apply(recipe.steps, to: model, cancel: cancel)
        let fmt: OutputFormat
        let dialect: Dialect
        if let format {
            fmt = format
            dialect = format.dialect(basedOn: d)
        } else {
            // “same as input”: the format of the written file follows its name (compressed: the inner file)
            switch OutputFormat.from(extension: output.pathExtension).map({ $0 == .xlsx ? InputKind.xlsx : $0 == .ods ? .ods : .text }) ?? .text {
            case .text: fmt = .csv; dialect = d
            case .xlsx: fmt = .xlsx; dialect = OutputFormat.xlsx.dialect(basedOn: d)
            case .ods: fmt = .ods; dialect = OutputFormat.ods.dialect(basedOn: d)
            default: fmt = .csv; dialect = OutputFormat.csv.dialect(basedOn: d)
            }
        }
        let snap = model.snapshot()
        try TableWriter.write(snap, format: fmt, dialect: dialect, to: output)
        return snap.rowCount
    }

    /// All files; `progress(done, total)` and `result` are called on the calling thread.
    public static func run(files: [URL], recipe: Recipe, outputFolder: URL, format: Format, overwrite: Bool,
                           cancel: CancelToken? = nil, progress: ((Int, Int) -> Void)? = nil,
                           result: (FileResult) -> Void) {
        for (i, f) in files.enumerated() {
            if cancel?.isCancelled == true { return }
            progress?(i, files.count)
            let out = outputURL(for: f, in: outputFolder, format: format)
            if out.standardizedFileURL == f.standardizedFileURL {
                result(FileResult(input: f, output: nil, error: String(localized: "Would overwrite the input file — choose another output folder."), rows: 0))
                continue
            }
            if !overwrite && FileManager.default.fileExists(atPath: out.path) {
                result(FileResult(input: f, output: nil, error: String(localized: "“\(out.lastPathComponent)” already exists."), rows: 0))
                continue
            }
            do {
                let n = try process(f, recipe: recipe, to: out, format: format, cancel: cancel)
                result(FileResult(input: f, output: out, error: nil, rows: n))
            } catch StepError.cancelled {
                return
            } catch {
                result(FileResult(input: f, output: nil, error: error.localizedDescription, rows: 0))
            }
        }
        progress?(files.count, files.count)
    }
}
