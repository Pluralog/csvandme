# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

csv|and|me (bundle/process name `CSVandMe`, no punctuation — see tada's lesson) is a native macOS viewer/editor for tabular files optimized for very large CSVs. Reads CSV/TSV/TXT, XLSX, ODS, XML; writes CSV, "CSV (Excel, deutsch)", TSV, XLSX, ODS. UI is German. Plain Swift Package + `Makefile` (pattern from `../tada`), no Xcode project, **no external dependencies** (ZIP is implemented in-house on top of `Compression` + zlib's `crc32`).

## Commands

```sh
swift build              # debug build
make test                # CMCoreTests (needs full Xcode for XCTest)
make app                 # release build + bundle + ad-hoc codesign → build/CSVandMe.app
make run / make install  # open it / replace /Applications/CSVandMe.app
```

Headless conversion/benchmark via **environment variables** (not CLI args — NSApplication treats args as documents): `CSVANDME_CONVERT=in CSVANDME_CONVERT_OUT=out [CSVANDME_CONVERT_FORMAT=csvExcelGerman] [CSVANDME_BENCH=1] build/CSVandMe.app/Contents/MacOS/CSVandMe`. Baseline on 10M rows/830 MB (M-series): index ≈1–2 s, numeric sort ≈5 s, text sort ≈7 s, full-text search ≈8 s.

Package uses `swiftLanguageModes: [.v5]` deliberately (AppKit/NSDocument + GCD background work without Sendable ceremony).

## Architecture

**`CMCore`** (Foundation/Compression only, unit-tested) holds all logic; **`CSVandMe`** is AppKit (`NSDocument`, `NSTableView`) with SwiftUI only for inspector, status bar, filter popover, settings. Deliberately *not* SwiftUI `DocumentGroup`/`Table`: `FileDocument` copies the whole file as `Data` per edit and `Table` can't handle millions of rows.

### Text pipeline (the performance-critical part)

- `MappedFile.data` (used by `TextSource`, `ZipReader`, `XMLWorkbook`): mmaps an APFS **clone** (`clonefile` into `.itemReplacementDirectory`, unlinked right away) — a plain mmap of the original dies with SIGBUS when another program truncates it. Falls back to mapping the original on non-APFS volumes.
- `TextBuffer`: always UTF-8 with a stable pointer. UTF-8 files are **mmapped** (zero copy, BOM skipped via `start`); UTF-16 and single-byte encodings are transcoded once. Everything downstream works on UTF-8 bytes; separators must be ASCII.
- `RecordIndexer`: one byte loop → `starts: [Int]` (record offsets, `count+1` entries, line endings belong to the record). Quotes open **only at field start** (Excel/LO semantics, so `5" Monitor` is safe). `limit` gives a quick partial index (first 5000 records) so the window appears immediately; `CSVDocument.startFullIndexIfNeeded` finishes in background and swaps via `CSVRowProvider.replaceIndex`. While indexing, row deletion/sort/filter are disabled (`isIndexing`) because `RowState` arrays would miss later rows.
- `CSVRowProvider` caches parsed rows in two generations of 4096 (full → becomes `older`), so scrolling keeps the visible rows.
- `RowParser`: allocation-free `Span` scanning; `field(column:)` decodes only one field (used for sort/filter keys over millions of rows — don't reintroduce per-field closures, that was 5× slower).
- `DialectSniffer`: encoding (BOM, NUL-pattern for UTF-16, UTF-8 validation, fallback from settings), separator by field-count consistency, fixed width by aligned space columns, header (first row unique/non-numeric, differs from body), locale by `1.234,56` vs `1,234.56` patterns.
- `NumberParser` is locale-aware but lenient: in de a single `.` with ≠3 trailing digits is a decimal point (`0.5` from web-analytics exports); `%`, `€`, `$` at the edges are ignored.

### Model

- `SourceTable` = provider records from "Ab Zeile", optional header record. Edits never touch the source: `TableModel` overlays `edits: [CellKey: String]` (source row/col), `headerEdits`, `columns` (visible source columns in view order), `RowState { deleted, order, visible }`.
- New rows: `RowState.added` counts rows appended after the source (`appendRow()` → source index `source.rowCount + k`, appended to `order`/`visible` so they show at the end even when sorted/filtered). Edits address them like any row; readers return "" for indices beyond the source, and `CSVWriter` never raw-copies them. `PipelineInput.rowCount`/`TableModel.dataRowCount` include them — use those, not `source.rowCount`. Appending is blocked while indexing (indices would collide with rows indexed later). In the grid the table has one extra "new row" (`isNewRow`, ruler shows „＋“); every value/selection helper must exclude it (`cellValue`, `selectedCells`, stats clipping).
- Rows inserted mid-table (`TableModel.insertRows`, row-ruler context menu `rowContextMenu`) get new source indices like appended rows, but their position lives in `RowState.manual` (manual base order without deleted rows, nil = source order). `Pipeline` starts from `manualOrder` instead of identity, so filters and „Sortierung aufheben“ keep the position; a new sort reorders them. Keep `manual` in sync in `deleteSourceRows`/`appendRow`.
- `RowState` is snapshotted whole for undo (arrays are CoW). **Sorting is a data change** (it defines the saved row order) → undoable and dirties the document; filter/search are view-only.
- Background work uses immutable inputs (`pipelineInput()`, `snapshot()`, `reader()`); `TableModel` itself is main-thread only. `Pipeline` parallelizes with `concurrentPerform` over 32k-row chunks; single-key sorts use the `(key, row)` pair fast path; text keys lowercase ASCII manually; non-ASCII goes through `accentKey` (lowercase, ß→ss, NFD, combining marks replaced by Plane-15 private-use markers so Ä sorts directly after A: A < Ä < B — a user requirement, don't switch back to diacritic-insensitive folding); full-text search pre-filters raw CSV bytes (ASCII needle, case-insensitive) and only falls back to Foundation for records containing non-ASCII bytes or edited rows.

### Spreadsheets

`XLSXWorkbook`/`ODSWorkbook`/`XMLWorkbook` load one sheet at a time into `[[String]]` (SAX via `XMLParser`, `shouldProcessNamespaces = true`, attributes looked up by local name). Numbers are rendered with the dialect locale's decimal separator (so sorting/stats/CSV export stay consistent); XLSX date styles → ISO dates. ODS `number-*-repeated` padding is only materialized when followed by content (LibreOffice pads to 1,048,576 rows). Generic XML: most frequent repeated element with children/attributes becomes the row; `@attr` and `child/path` become columns.

`ZipReader` treats every header field as hostile: name/offset bounds are checked, and a deflated entry is only allocated if `usize ≤ 2 GiB` and `≤ 1032 × csize` (max deflate ratio) — `RobustnessTests` covers these.

Writers: `CSVWriter` streams; unchanged rows are copied **raw** when separator/quote match the source (keeps original quoting byte-exact — tested). `XLSXWriter`/`ODSWriter` stream into `ZipWriter.DeflateEntry`; strings with leading zeros stay text. ODS needs `mimetype` stored first.

### Document semantics (user requirement)

„In Excel/LibreOffice öffnen“ exports edited tables to `ExternalApp.exportsDirectory` (Caches/de.pluralog.csvandme/<UUID>); `removeOldExports()` deletes copies older than 1 h at launch and quit (they may contain personal data; younger ones may still be open in Excel). CSV formula injection (`=`, `+`, `-`, `@`) is documented in the help, not altered — values are saved verbatim.

⌘S overwrites **only** text files (CSV/TSV/TXT) in their detected dialect. XLSX/ODS/XML are treated as *imported*: `DocumentController.makeDocument` calls `CSVDocument.didOpen`, which sets `fileURL = nil` + keeps `importedName`/`originalURL` (the `init(contentsOf:ofType:)` initializer is a convenience init in Swift and can't be overridden). So ⌘S runs the save panel and autosave never touches the original. `SaveAccessory` replaces NSDocument's format popup (`shouldRunSavePanelWithAccessoryView = false`) and carries format + CSV dialect; `save(to:…)` adopts them after "Sichern unter". Writes are async: `write(to:…)` snapshots the model *before* `unblockUserInteraction()`.

Changing import options (inspector → `DocumentState` debounce → `CSVDocument.reinterpret`) rebuilds the model; with edits present it asks first and clears undo.

### Grid

`GridTableView` disables NSTableView row selection and forwards mouse/keys to `GridViewController`, which owns a cell-rectangle `GridSelection`. `GridCellView` draws text directly (no NSTextField per cell). ⌘A: `GridTableView` forwards `selectAll:` to the controller *and* overrides `validateUserInterfaceItem` — NSTableView disables selectAll without `allowsMultipleSelection`. Row numbers are an `NSRulerView` (`RowRulerView`) so they stay fixed while scrolling horizontally; clicking/dragging/⇧/⌘ on them selects whole rows. On macOS 26 the clip view extends *under* the ruler, so `table.visibleRect.minX` is negative (≈ −ruler width) — hit-test rows with an x inside the table (`max(0, visibleRect.minX) + 1`), otherwise `row(at:)` returns −1. Header: `GridHeaderCell` draws sort arrow + filter chevron; `GridHeaderView` routes clicks in the chevron to the AutoFilter popover (`showColumnMenu(viewColumn:)`). The popover's size is fixed **before** `show` (`sizingOptions = []`, `contentSize = sizeThatFits`): with the SwiftUI content growing afterwards (value list loads), NSPopover jumped to the window's top edge. It is anchored to the table just below the header, not to the header view. Column identifiers are `"c<sourceColumn>"`; dragging columns updates the model asynchronously (rebuilding columns inside the move notification is unsafe). Editing uses a single overlay `NSTextField`. Selection stats are computed synchronously ≤ 20k cells, otherwise in background (cancellable).

### KI-Anweisung (Apple Intelligence)

`csvAITransform:` (⌥⌘K) opens `AITransformView` as a sheet over exactly the selected cells (any shape, one `AITarget` per column; targets resolved to source coordinates on the main thread). `ColumnAI` (FoundationModels, on-device; reason for raising the deployment target to macOS 26) only **plans**: guided generation into `PlannedOperation` → `CMCore.ColumnOperation`, executed deterministically by `ColumnTransformer` (index-seeded randomness, so the 8-row preview equals the result). Only `perCell` (translate, correct …) calls the model per distinct value (batches of 12, fresh session each, fallback one-by-one if counts mismatch, cap 10,000 = `AITransformView.perCellLimit`). Learned from probing the ~3B model: it picks "mask" for every anonymization → style comes from `AnonymizeStyle.requested(in:)`/`suggested(for:)` instead; it reads "zufällig" as unique → only honored with explicit words; long lists stop early → value lists in rounds of 20; regexes are often wrong → verified against `expectedFirstResult`, else fallback to `perCell`. Dates/numbers are unreliable even per cell — the preview is the safeguard.

Other columns as input: `mentionedColumns(in:titles:)` finds column titles named in the instruction (whole word); those are the only inputs. Only when none is named may the model pick one via `inputColumns` (it otherwise adds unrelated ones like `lastmod`). `AIJob.input` = single input's raw value, or "Titel: Wert | …" for several (also the `mapping` key). Naming the selected column itself switches to "Ergebnis in neue Spalte": `TableModel.reserveColumn()` hands out a source index beyond the source (never reused; readers/writers already return "" there), `CSVDocument.insertColumn` + `setCells` inside one undo group. Don't put free-text title fields into the `@Generable` schema — `resultTitle` ran away until the token cap ("Veranstaltungen | Veranstaltungen …", 70 s); the title comes from `suggestedColumnTitle(from:excluding:)`. Every `respond` has `maximumResponseTokens`; context is 4096 tokens.

### Columns: hide, insert, split/merge; row subset

`TableModel.columnOrder` is the saved order incl. hidden columns; `columns` (everything view-related) = `columnOrder` minus `hiddenColumns` (view-only, not undoable, not dirtying). `restoreColumns(visible)` keeps hidden ones behind the visible column they followed; `snapshot()`/`headerTitles` use `columnOrder` (hidden columns are saved) — for exports of *visible* columns build headers via `header(viewCol)` (`exportRows`). `rowSubset`/`rowSubsetTitle` (in `PipelineInput.rowSubset`) show only given source rows — used by profile issues and file compare; status bar shows the title, `clearFilters` removes it. `CSVDocument.insertColumns(at:titles:)`; split/merge build a `ColumnBuild` from `model.snapshot()` + `allRowsInOrder` (all rows, incl. filtered-out) and apply it in one undo group (`applyColumnBuild`). `ColumnMerge.join` trims values (found in UI test: „ Ringweg  7“).

### Profile, compare

`ColumnProfiler.profile` (two parallel passes: counts/type, then issue rows) — PLZ-like columns are typed text (no sum/mean). `TableDiff.compare` pairs rows by key (duplicates paired in order) or position; compares same-titled columns; grid shows `diffMarks` (blue fill + tooltip with the other value). Help: `AppHelpView` (`AppHelpWindow.show(section)`), content in `HelpContent.pages`, GREL pages generated from `GRELLibrary.docs`. Menu selectors are `csv…` — `showHelp:` is NSApplication's own and showed „keine Hilfe verfügbar“.

### GREL (OpenRefine expressions)

`CMCore/GREL`: `GRELParser` (recursive descent over characters → `GNode`; `x.f(a)` ≡ `f(x, a)`; `/regex/i` literal only in primary position, so `/` elsewhere is division; `[Title]` is the csv|and|me column shorthand **only if the text up to `]` is a column title** — otherwise an array literal), `GRELEvaluator` (one per thread: DateFormatter cache; `if/with/forEach/filter/forEachIndex/forRange/isError/coalesce` get unevaluated args; errors are values that propagate; caches DateFormatter/NumberFormatter), `GRELLibrary` (75 functions, each with German doc + example + expected result — `GRELTests.testHelpExamples` evaluates every example, so the help can't lie), `TextKeys` (fingerprint, n-gram, Kölner Phonetik, Soundex). Limits (evaluation recurses on 512 KB GCD stacks): parser nesting ≤ 100, syntax-tree depth ≤ 200 (`exceedsDepth`, budget-bounded recursion) — release survives ~500, debug crashes already at ~100 call chains, so don't raise it; `padLeft/padRight` ≤ 100,000 chars, `forRange` ≤ 100,000 steps. Deliberate deviations: empty cell = "" not null; all numbers Double (7/2 = 3,5); `toNumber()` and output use the file's number locale, `toString(n)` always "."; extensions flagged `isExtension`. `fingerprint` has an ASCII/Latin table fast path (8 s → 0.4 s on 500k rows; also used by fuzzy duplicates). UI: `GRELTransformView` (debounced parse, 8-row preview, background `GRELJob.run` counts changes/errors and caches the result for „Übernehmen“), `GRELHelpView` in its own window (`GRELHelpWindow`), templates `GRELTemplate.all` replace the planned fixed conversions. The AI plan's `expression` kind replaced `regexReplace`: the model writes GREL, verified on the first sample (`sameResult` compares numbers numerically); unverified expressions are still offered via „Im GREL-Editor bearbeiten“. Probed: date reformat now correct (regex era got it wrong); the model sometimes invents functions (`shift()`).

### Durch IDs ersetzen / IDs auflösen (pseudonymization)

`CMCore.Pseudonyms` + `PseudonymKey`: one random ID per *value combination* of the chosen columns (user decision), format `ID-` + 8 chars from an alphabet without 0/O/1/I (letters so Excel doesn't reformat; random, never sequential or unsalted hashes — both leak). Values are taken verbatim (no trim) so resolving returns them byte-exact; all-empty combos get no ID. The key file is a plain CSV (user decision: no encryption, it stays next to the original): first column = ID column title, then the original titles; always UTF-8+BOM with header. `GridViewController.csvPseudonymize` computes in background, then runs the save panel, and **applies to the table only after the key file was written** (otherwise the mapping would be lost); the ID title is fixed via `uniqueColumnTitle` *before* building the key so key and table agree. „Bestehende fortführen“ loads a key, maps columns by title and reuses IDs. `csvResolveIDs` finds the ID column by title, else by `matchCount` on the content; lookup trims and uppercases; rows with unknown IDs keep the ID column and can be shown via `rowSubset`. Both go through `applyColumnBuild` (one undo step).

### Duplicates

`CMCore.Duplicates.find` builds one key per row (selected source columns joined by U+001F, optional trim/lowercase, all-empty rows skipped) in parallel chunks, then counts sequentially; first occurrence in table order is kept. Result: `repeats` (to delete via `TableModel.deleteSourceRows` / `CSVDocument.deleteSourceRows`, one undo step), `members` (export), `largest` groups. ~1 s for ZER_enriched.csv (500k rows). Export (`GridViewController.exportRows`) writes a `TableSnapshot` with an explicit row list; format from the save panel's extension.

### AutoFilter value list

`Pipeline.distinctValues` caps the list (20,000, most frequent kept). Therefore "Keine" must not build an exclusion list of the shown values (bug: ZER_enriched.csv, column Ort, 13,199 values with the old cap of 5,000 → 34,589 rows stayed visible). Without a search query, "Keine" switches `ColumnFilter` to an include list (`included = []`, ticks add to it) and "Alle" back to exclusion; with a query both act only on the matches. `ColumnFilter.hide(_:)` respects the mode (context menu „… ausblenden“).

### Find & Replace

`FindBarView`/`FindModel` (SwiftUI) sits in an `NSStackView` above the scroll view in `GridViewController` (hidden → collapses). Matching is `CMCore.TextMatcher` (`SearchSpec`: regex via `NSRegularExpression` with `$1` templates, plain = substring, case-insensitive implies diacritic-insensitive). "Nur Auswahl" freezes the selection into `findScope` (navigating moves the cursor/selection, so the live selection can't be the scope). Find-next and replace-all scan in background on a `CellReader`; replace-all resolves source coordinates on the main thread first and commits via one `setCells` (one undo step). The "only matching rows" toggle sets `TableModel.search` and runs the pipeline (raw-byte fast path only for plain, case-insensitive, all-column search). A debounced background pass counts hits (occurrences and cells) for the bar; it reruns on search, data and model changes. "Nur Auswahl" is never switched on automatically (a header click selects a whole column, which made auto-scoping confusing). Header double-click sorts (text ascending, number/date descending, repeat toggles) via `GridHeaderView.mouseDown` (`clickCount == 2`, not within 5 pt of a divider); divider double-click is NSTableView's own `sizeToFitWidthOfColumn` delegate, which measures only the ~30 longest values (background above 100k rows). Action selectors are prefixed `csv…` (`csvShowFind:` etc.) — a plain `showFind:` was swallowed by AppKit earlier in the responder chain and never reached the controller.

## Packaging

`make app` copies binary, `Resources/Info.plist`, `AppIcon.icns`, `de.lproj` (makes AppKit's own strings — NSDocument alerts, "Zurück zu" menu — German). Keep `CFBundleIdentifier` `de.pluralog.csvandme` stable (TCC). `NSDocumentClass` is `CSVDocument` via `@objc(CSVDocument)`. Icon: `Resources/AppIcon-original.png` is the user-provided artwork (since 2026-11-29: 4 rows of gems, small–long–small per row like a table, transparent background with a noisy glow fringe that `Resources/compose-icon.py` masks away); `AppIcon-source.png` is that artwork composited by `python3 Resources/compose-icon.py Resources/AppIcon-original.png Resources/AppIcon-source.png` onto a dark rounded square in the 824/1024 macOS icon grid. Regenerate `.icns` with `sips`/`iconutil` as in tada.

Tests: `Tests/CMCoreTests/Fixtures/libreoffice.{xlsx,ods}` were produced by real LibreOffice (`soffice --headless --convert-to`); don't use pre-1900 dates in fixtures (Excel can't store them, LO uses Julian dates before 1582).
