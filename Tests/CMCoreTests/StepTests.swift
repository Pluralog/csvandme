import XCTest
@testable import CMCore

final class StepTests: XCTestCase {
    private func model(_ text: String) -> TableModel {
        let ts = TextSource(data: Data(text.utf8))
        var d = ts.sniffed
        d.localeIdentifier = "en_US"
        return TableModel(source: SourceTable(provider: ts.provider(for: d), fromRow: 1, hasHeader: true), dialect: d)
    }

    /// Visible table incl. header as rows of values.
    private func table(_ m: TableModel) -> [[String]] {
        [(0..<m.columnCount).map(m.header)] + (0..<m.rowCount).map { r in (0..<m.columnCount).map { m.value(r, $0) } }
    }

    private let people = """
    Name,City,Age
     Anna ,Köln,34
    Ben,Berlin,28
    Cara,Köln,41
    ben,Berlin,28

    """

    func testTransformAndRename() throws {
        let m = model(people)
        try StepRunner.apply([
            .transform(.init(columns: ["Name"], expression: "value.trim().toUppercase()")),
            .rename(.init(column: "City", to: "Ort")),
        ], to: m)
        XCTAssertEqual(table(m).map { $0[0] }, ["Name", "ANNA", "BEN", "CARA", "BEN"])
        XCTAssertEqual(m.header(1), "Ort")
    }

    func testTransformOnlyFilteredRowsAndNewColumn() throws {
        let m = model(people)
        let spec = RowFilterSpec(filters: [.init(column: "City", filter: ColumnFilter(condition: .equals("Köln")))])
        try StepRunner.apply([
            .transform(.init(columns: ["Age"], expression: "value.toNumber() + 1", rows: spec)),
            .transform(.init(columns: ["Name"], expression: "[City] + \"/\" + value.trim()", newColumn: "Label")),
        ], to: m)
        XCTAssertEqual(table(m).map { $0[3] }, ["Age", "35", "28", "42", "28"])
        XCTAssertEqual(m.header(1), "Label")
        XCTAssertEqual(m.value(1, 1), "Berlin/Ben")
    }

    func testSplitMergeRemoveReorder() throws {
        let m = model("Full,Zip\nAnna Maria Schmidt,50667\nBen Ott,10115\n")
        try StepRunner.apply([
            .split(.init(column: "Full", mode: .whitespace, separator: "", maxParts: 2, removeOriginal: true)),
            .merge(.init(columns: ["Zip", "Full 1"], separator: "-", title: "Key")),
            .removeColumns(.init(columns: ["Zip"])),
            .reorderColumns(.init(columns: ["Key"])),
        ], to: m)
        XCTAssertEqual(table(m), [
            ["Key", "Full 1", "Full 2"],
            ["50667-Anna", "Anna", "Maria Schmidt"],
            ["10115-Ben", "Ben", "Ott"],
        ])
    }

    func testSortDedupeRemoveRows() throws {
        let m = model(people)
        try StepRunner.apply([
            .removeDuplicates(.init(columns: ["Name", "City"], options: DuplicateOptions(ignoreCase: true))),
            .sort(.init(keys: [.init(column: "Age", ascending: false)])),
            .removeRows(.init(filter: RowFilterSpec(expression: "[Age].toNumber() < 30"))),
        ], to: m)
        XCTAssertEqual(table(m).dropFirst().map { $0[0] }, ["Cara", " Anna "])
    }

    func testKeepMatchingRowsAndReplace() throws {
        let m = model(people)
        try StepRunner.apply([
            .removeRows(.init(filter: RowFilterSpec(search: .init(text: "berlin", columns: ["City"])), keepMatching: true)),
            .replace(.init(find: "(\\w)en", replacement: "$1EN", regex: true, columns: ["Name"])),
        ], to: m)
        XCTAssertEqual(table(m).dropFirst().map { $0[0] }, ["BEN", "bEN"])
    }

    func testTransformAllColumns() throws {
        let m = model("a,b\nKÃ¶ln,x\u{00A0}y\n")
        try StepRunner.apply([.transform(.init(columns: [], expression: "value.fixMojibake().cleanInvisible()"))], to: m)
        XCTAssertEqual(table(m)[1], ["Köln", "x y"])
        XCTAssertEqual(Step.transform(.init(columns: [], expression: "value")).requiredColumns, [])
    }

    func testMissingColumnThrows() {
        let m = model(people)
        XCTAssertThrowsError(try StepRunner.apply(.rename(.init(column: "Nope", to: "X")), to: m)) { e in
            XCTAssertEqual(e as? StepError, .missingColumn("Nope"))
        }
    }

    func testExpressionColumnsMustExist() {
        let m = model("X,Y\n1,2\n")
        let spec = RowFilterSpec(expression: "[City] == \"Berlin\"", expressionColumns: ["City"])
        XCTAssertThrowsError(try StepRunner.apply(.removeRows(.init(filter: spec)), to: m)) { e in
            XCTAssertEqual(e as? StepError, .missingColumn("City"))
        }
        XCTAssertThrowsError(try StepRunner.apply(.transform(.init(columns: ["X"], expression: "[City]", uses: ["City"])), to: m))
        XCTAssertEqual(Recipe(steps: [.removeRows(.init(filter: spec))]).missingColumns(in: ["X", "Y"]), [["City"]])
    }

    func testRecipeRoundTripAndJSONShape() throws {
        let steps: [Step] = [
            .transform(.init(columns: ["Name"], expression: "value.trim()", onError: .blank,
                             rows: RowFilterSpec(filters: [.init(column: "Age", filter: ColumnFilter(excluded: ["28"], condition: .greater(3)))]))),
            .addColumn(.init(title: "New", after: "Name")),
            .split(.init(column: "City", mode: .regex, separator: "[,;]")),
            .merge(.init(columns: ["A", "B"], separator: " ", title: "AB")),
            .rename(.init(column: "A", to: "B")),
            .removeColumns(.init(columns: ["X"])),
            .reorderColumns(.init(columns: ["B", "A"])),
            .sort(.init(keys: [.init(column: "Age", ascending: true)])),
            .removeRows(.init(filter: RowFilterSpec(expression: "isBlank([Name])"), keepMatching: true)),
            .removeDuplicates(.init(columns: ["Name"], options: DuplicateOptions(match: .fingerprint))),
            .replace(.init(find: "a", replacement: "b", columns: nil)),
        ]
        let data = try Recipe(steps: steps).encoded()
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"op\" : \"transform\""))
        XCTAssertTrue(json.contains("\"format\" : \"csvandme-recipe\""))
        let (back, skipped) = try Recipe.load(data)
        XCTAssertEqual(back.steps, steps)
        XCTAssertTrue(skipped.isEmpty)
    }

    func testUnknownOpAndNewerVersion() {
        let unknown = #"{"format":"csvandme-recipe","version":1,"steps":[{"op":"teleport"}]}"#
        XCTAssertThrowsError(try Recipe.load(Data(unknown.utf8)))
        let newer = #"{"format":"csvandme-recipe","version":99,"steps":[]}"#
        XCTAssertThrowsError(try Recipe.load(Data(newer.utf8))) { e in
            if case Recipe.LoadError.newerVersion(99) = e {} else { XCTFail("\(e)") }
        }
    }

    func testMissingColumnsSimulatesRenames() {
        let r = Recipe(steps: [
            .rename(.init(column: "City", to: "Ort")),
            .transform(.init(columns: ["Ort"], expression: "value")),
            .split(.init(column: "Name", mode: .text, separator: " ")),
            .transform(.init(columns: ["Name 2", "Missing"], expression: "value")),
        ])
        XCTAssertEqual(r.missingColumns(in: ["Name", "City"]), [[], [], [], ["Missing"]])
    }

    func testOpenRefineImport() throws {
        let json = """
        [
          {"op":"core/text-transform","engineConfig":{"facets":[],"mode":"row-based"},"columnName":"Name","expression":"grel:value.trim()","onError":"keep-original","repeat":false,"repeatCount":10,"description":"Text transform on cells in column Name"},
          {"op":"core/column-rename","oldColumnName":"City","newColumnName":"Ort","description":"Rename"},
          {"op":"core/text-transform","engineConfig":{"facets":[{"type":"list"}],"mode":"row-based"},"columnName":"Name","expression":"grel:value","onError":"keep-original","repeat":false},
          {"op":"core/column-addition","engineConfig":{"facets":[],"mode":"row-based"},"baseColumnName":"Name","expression":"grel:value.length()","onError":"set-to-blank","newColumnName":"Len","columnInsertIndex":1},
          {"op":"core/column-split","engineConfig":{"facets":[],"mode":"row-based"},"columnName":"Ort","guessCellType":true,"removeOriginalColumn":true,"mode":"separator","separator":",","regex":false,"maxColumns":0},
          {"op":"core/mass-edit","columnName":"Name","expression":"value","edits":[]}
        ]
        """
        let (r, skipped) = try Recipe.load(Data(json.utf8))
        XCTAssertEqual(r.steps.count, 4)
        XCTAssertEqual(skipped.count, 2)
        XCTAssertEqual(r.steps[0], .transform(.init(columns: ["Name"], expression: "value.trim()")))
        XCTAssertEqual(r.steps[2], .transform(.init(columns: ["Name"], expression: "value.length()", onError: .blank, newColumn: "Len")))
        let m = model(people)
        try StepRunner.apply(r.steps, to: m)
        // one part only (no comma): like the dialog, nothing is split
        XCTAssertEqual(table(m)[0], ["Name", "Len", "Ort", "Age"])
        XCTAssertEqual(table(m)[1], ["Anna", "4", "Köln", "34"])
    }

    func testExpressionFilterInPipeline() throws {
        let m = model(people)
        m.rowExpression = try RowExpression("[City] == \"Köln\" && [Age].toNumber() > 35",
                                            columns: m.columnOrder.map { (m.title(forSource: $0), $0) })
        let r = Pipeline.run(m.pipelineInput())!
        m.applyPipeline(order: r.order, visible: r.visible)
        XCTAssertEqual(m.rowCount, 1)
        XCTAssertEqual(m.value(0, 0), "Cara")
        XCTAssertThrowsError(try RowExpression("[City] ==", columns: [("City", 1)]))
    }

    /// The examples of the help page “Filter”.
    func testHelpFilterExamples() throws {
        let m = model("City,Employees,Email\nBoston,60,a@b.org\nBoston,10,\nKöln,99,none\n")
        let cols = m.columnOrder.map { (m.title(forSource: $0), $0) }
        let snap = m.snapshot()
        let a = try RowExpression("[City] == \"Boston\" && [Employees].toNumber() > 50", columns: cols)
        XCTAssertEqual((0..<3).map { a.matches(snap, row: $0).0 }, [true, false, false])
        let b = try RowExpression("isBlank([Email]) || [Email].contains(\"@\") == false", columns: cols)
        XCTAssertEqual((0..<3).map { b.matches(snap, row: $0).0 }, [false, true, true])
    }

    func testCurrentFilterSpecFromModel() {
        let m = model(people)
        XCTAssertNil(RowFilterSpec.current(of: m).spec)
        m.filters[1] = ColumnFilter(included: ["Köln"])
        m.search = SearchSpec(text: "a", columns: [0])
        let (spec, ok) = RowFilterSpec.current(of: m)
        XCTAssertTrue(ok)
        XCTAssertEqual(spec?.filters.first?.column, "City")
        XCTAssertEqual(spec?.search?.columns, ["Name"])
        m.rowSubset = [0]
        XCTAssertFalse(RowFilterSpec.current(of: m).repeatable)
    }

    func testEditStateRestore() throws {
        let m = model(people)
        let before = m.editState
        try StepRunner.apply([.removeColumns(.init(columns: ["Age"])), .rename(.init(column: "Name", to: "N")),
                              .transform(.init(columns: ["City"], expression: "value.toLowercase()")),
                              .sort(.init(keys: [.init(column: "City", ascending: true)]))], to: m)
        XCTAssertEqual(m.columnCount, 2)
        m.restore(before)
        XCTAssertEqual(table(m), table(model(people)))
    }

    func testBatch() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let inDir = dir.appendingPathComponent("in"), outDir = dir.appendingPathComponent("out")
        try fm.createDirectory(at: inDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try "a;b\n1;x\n2;y\n".write(to: inDir.appendingPathComponent("one.csv"), atomically: true, encoding: .utf8)
        try "a;c\n3;z\n".write(to: inDir.appendingPathComponent("two.csv"), atomically: true, encoding: .utf8)
        try "ignored".write(to: inDir.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        let recipe = Recipe(steps: [.transform(.init(columns: ["b"], expression: "value.toUppercase()"))])
        let files = RecipeBatch.inputFiles(in: inDir)
        XCTAssertEqual(files.map(\.lastPathComponent), ["one.csv", "two.csv"])
        var results: [RecipeBatch.FileResult] = []
        RecipeBatch.run(files: files, recipe: recipe, outputFolder: outDir, format: nil, overwrite: false) { results.append($0) }
        XCTAssertNil(results[0].error)
        XCTAssertEqual(results[1].error, StepError.missingColumn("b").errorDescription)
        XCTAssertEqual(try String(contentsOf: outDir.appendingPathComponent("one.csv"), encoding: .utf8), "a;b\n1;X\n2;Y\n")
        // existing output is not overwritten
        results = []
        RecipeBatch.run(files: Array(files.prefix(1)), recipe: recipe, outputFolder: outDir, format: .tsv, overwrite: false) { results.append($0) }
        XCTAssertNil(results[0].error)
        results = []
        RecipeBatch.run(files: Array(files.prefix(1)), recipe: recipe, outputFolder: outDir, format: nil, overwrite: false) { results.append($0) }
        XCTAssertNotNil(results[0].error)
        // never onto the input
        results = []
        RecipeBatch.run(files: Array(files.prefix(1)), recipe: recipe, outputFolder: inDir, format: nil, overwrite: true) { results.append($0) }
        XCTAssertNotNil(results[0].error)
    }
}
