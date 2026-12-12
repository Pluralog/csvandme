import CMCore
import Foundation

/// CSVANDME_CONVERT=in.xlsx CSVANDME_CONVERT_OUT=out.csv [CSVANDME_CONVERT_FORMAT=csvExcel]
/// CSVANDME_BENCH=1 additionally measures loading/indexing/sorting.
enum ConvertCLI {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["CSVANDME_CONVERT"] else { return }
        let inURL = URL(fileURLWithPath: input)
        do {
            if env["CSVANDME_BENCH"] != nil { try bench(inURL) }
            if let out = env["CSVANDME_CONVERT_OUT"] {
                let outURL = URL(fileURLWithPath: out)
                let fmt = env["CSVANDME_CONVERT_FORMAT"].flatMap(OutputFormat.init(name:))
                let t0 = Date()
                try Converter.convert(inURL, to: outURL, format: fmt)
                if env["CSVANDME_BENCH"] != nil { print(String(format: "Writing: %.2f s", Date().timeIntervalSince(t0))) }
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    /// Peak resident memory in bytes.
    static func peakMemory() -> Int {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Int(u.ru_maxrss)  // bytes on macOS
    }

    static func bench(_ url: URL) throws {
        let env = ProcessInfo.processInfo.environment
        var t = Date()
        func lap(_ label: String) {
            print(String(format: "%@: %.2f s", label, Date().timeIntervalSince(t)))
            t = Date()
        }
        let src = try TextSource(url: url)
        lap("Map + detect (\(src.sniffed.summary))")
        let quick = src.provider(for: src.sniffed, quickLimit: 5000)
        _ = quick.fields(0)
        lap("First rows")
        let full = src.provider(for: src.sniffed)
        lap("Fully indexed (\(full.recordCount) records)")
        let table = SourceTable(provider: full, fromRow: 1, hasHeader: src.sniffed.hasHeader)
        let model = TableModel(source: table, dialect: src.sniffed)
        for c in 0..<min(2, table.columnCount) {
            model.sortKeys = [SortKey(column: c, ascending: true)]
            _ = Pipeline.run(model.pipelineInput())
            lap("Sort column \(c + 1)")
        }
        model.sortKeys = []
        model.search = SearchSpec(text: "zzzz-not-present")
        _ = Pipeline.run(model.pipelineInput())
        lap("Full-text search")
        // A whole-column transform (GREL/AI/replace all) ends up as one column overlay.
        let col = min(1, table.columnCount - 1)
        let changes = (0..<model.dataRowCount).map { (row: $0, col: col, value: Optional("x\($0 % 1000)")) }
        t = Date()
        model.applyBulk(changes)
        lap("Edit whole column")
        if env["CSVANDME_BENCH_SINGLE"] != nil {
            // for comparison: the same changes as single cell edits (dictionary)
            let m2 = TableModel(source: table, dialect: src.sniffed)
            t = Date()
            for ch in changes { m2.setSourceValue(ch.row, ch.col, ch.value) }
            lap("Edit whole column (single cells)")
        }
        print(String(format: "Peak memory: %.0f MB", Double(peakMemory()) / 1_048_576))
    }
}
