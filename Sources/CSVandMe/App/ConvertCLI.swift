import CMCore
import Foundation

/// CSVANDME_CONVERT=in.xlsx CSVANDME_CONVERT_OUT=out.csv [CSVANDME_CONVERT_FORMAT=csvExcelGerman]
/// CSVANDME_BENCH=1 misst zusätzlich Laden/Indizieren/Sortieren.
enum ConvertCLI {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["CSVANDME_CONVERT"] else { return }
        let inURL = URL(fileURLWithPath: input)
        do {
            if env["CSVANDME_BENCH"] != nil { try bench(inURL) }
            if let out = env["CSVANDME_CONVERT_OUT"] {
                let outURL = URL(fileURLWithPath: out)
                let fmt = env["CSVANDME_CONVERT_FORMAT"].flatMap(OutputFormat.init(rawValue:))
                let t0 = Date()
                try Converter.convert(inURL, to: outURL, format: fmt)
                if env["CSVANDME_BENCH"] != nil { print(String(format: "Schreiben: %.2f s", Date().timeIntervalSince(t0))) }
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("Fehler: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func bench(_ url: URL) throws {
        var t = Date()
        func lap(_ label: String) {
            print(String(format: "%@: %.2f s", label, Date().timeIntervalSince(t)))
            t = Date()
        }
        let src = try TextSource(url: url)
        lap("Mappen + Erkennen (\(src.sniffed.summary))")
        let quick = src.provider(for: src.sniffed, quickLimit: 5000)
        _ = quick.fields(0)
        lap("Erste Zeilen")
        let full = src.provider(for: src.sniffed)
        lap("Vollständig indiziert (\(full.recordCount) Datensätze)")
        let table = SourceTable(provider: full, fromRow: 1, hasHeader: src.sniffed.hasHeader)
        let model = TableModel(source: table, dialect: src.sniffed)
        for c in 0..<min(2, table.columnCount) {
            model.sortKeys = [SortKey(column: c, ascending: true)]
            _ = Pipeline.run(model.pipelineInput())
            lap("Sortieren Spalte \(c + 1)")
        }
        model.sortKeys = []
        model.search = SearchSpec(text: "zzzz-nicht-vorhanden")
        _ = Pipeline.run(model.pipelineInput())
        lap("Volltextsuche")
    }
}
