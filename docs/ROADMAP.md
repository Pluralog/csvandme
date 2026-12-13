# Roadmap: a universal tool for CSV professionals

Status: 2026-12-12 · based on commit cbd8355 (≈21,500 lines of Swift, 102 tests)

## Why

CSVandMe is a very fast viewer and editor with strong single tools: profile, duplicates,
comparison, GREL, AI instruction, pseudonymization, and Wikidata in CSVandMe+. CSV
professionals (data journalists, data engineers, analysts, archives, public administration)
work **repeatably, with several files, and with broken files**. That is where the app
falls short today:

- Every cleanup is manual: there is no recipe or history to apply to the next delivery.
- Only one file at a time: no join/lookup, no appending of several files, no
  grouping/aggregation.
- Broken files are read silently: nothing reports rows with the wrong field count, unclosed
  quotes, mojibake or mixed line endings.
- Automation only via environment variables (`ConvertCLI`): no real CLI, no
  Shortcuts/App Intents.
- Export only to CSV/TSV/XLSX/ODS. Quoting, line ending and date format can't be chosen.
  No JSON/JSONL/SQL/Markdown.
- Scaling limits: `TableModel.edits` is a `[CellKey: String]` dictionary (GREL over 10 M
  rows = 10 M entries). XLSX/ODS/JSON are loaded completely as `[[String]]`.
- `GridViewController.swift` (2,093 lines, 133 functions) has become the bottleneck for new
  features. The custom-drawn grid is invisible to VoiceOver.
- There is no way to create a new, empty document. `CSVDocument.init()` has no `model`.

Goal: turn the fast editor into a **workbench**: repeatable, able to handle several files,
robust against dirty data, automatable. The core promises stay: no dependencies, no network
in the base variant, byte-exact preservation on save, performance at 10 M rows.

## Principles (all phases)

1. **Performance budget:** the baseline in CLAUDE.md (index 1–2 s, sort 5–7 s, search 8 s
   at 10 M rows) must not regress. New operations run in the background on
   `pipelineInput()`/`snapshot()`, parallel over 32k chunks like `Pipeline`.
2. **Everything new goes into CMCore**, testable without UI. The app layer only presents.
3. **Every operation is a step** (phase 1), so undo, recipes, CLI and Shortcuts come for free.
4. No third-party dependencies. System frameworks and libraries are fine (`libsqlite3`,
   `Compression`, `AppIntents`, Swift Charts).
5. Documentation rule from CLAUDE.md: help in en + de, README and docs/README.de.md in the
   same change.
6. **Sandbox first:** in the base variant every feature must work fully inside the App
   Sandbox. The entitlements stay `files.user-selected.read-write` +
   `files.bookmarks.app-scope`, with no network. Files are accessed only through
   NSOpenPanel/NSSavePanel (folders via `canChooseDirectories`, which grants access to their
   contents), drag & drop or security-scoped bookmarks (`CMCore.Sandbox`). The app never
   writes hidden files next to the original. Every package is verified with
   `make app SANDBOX=1`. Exceptions only in CSVandMe+.

---

## Phase 0 – Foundation and quick wins

| # | Change | Why | Where |
|---|---|---|---|
| 0.1 ✅ | Split `GridViewController` into extensions: `+Selection`, `+Editing`, `+Clipboard`, `+Find`, `+Columns`, `+Rows`, `+Tools` | Every new feature lands there. The pattern already exists (`GridViewController+Wikidata.swift`) | `Sources/CSVandMe/Grid/` |
| 0.2 ✅ | **Column overlay** next to cell edits: `TableModel.columnEdits[sourceCol]` (dense UTF-8 arena + offsets). `edits` stays for single cells | Whole-column GREL/AI/replace otherwise creates millions of dictionary entries (memory, undo snapshots) | `TableModel.swift`, readers, `CSVWriter` |
| 0.3 ✅ | **Structure check while indexing:** `RecordIndexer` counts fields per record in the same byte loop → `StructureReport` (deviating field counts, unbalanced quote at EOF, mixed line endings, NUL bytes, invalid UTF-8 on fallback) | Professionals must know *whether* a file is broken before trusting it | `RecordIndexer.swift`, banner + `rowSubset` “Show problem rows” |
| 0.4 ✅ | Performance regression checks: `make bench` with a generated 1 M-row file, thresholds against the baseline | Protects principle 1 | `Tests/CMCoreTests/PerfTests.swift`, `Makefile` |
| 0.5 ✅ | Grid accessibility: accessibility elements for visible cells (`GridCellView`), headers, ruler | App Store quality, public sector/education | `GridCells.swift` |
| 0.6 ✅ | Navigation: “Go to Row/Column…” (⌘J), freeze the left N columns (like `RowRulerView`), jump to a column by name | Wide tables are tedious today | Grid |
| 0.7 ✅ | **New empty document** (⌘N) and **New from Clipboard** (⌥⌘N) | Nothing like this exists. `CSVDocument.init()` has no model (also a crash risk on window restoration). People often copy tables from browsers, Excel or mail | see below |
| 0.8 ✅ | **Appearance settings** (optional; the defaults are the app's own values) | Colors and borders are hard-coded in `Theme` | see below |

### 0.7 in detail: new document / from clipboard

- **CMCore:** `MemoryRowProvider` (the provider protocol from `RowProvider.swift` over
  `[[String]]`, as the spreadsheet workbooks do). An empty document has three columns
  (“A”, “B”, “C”) and no rows. The existing “＋ new row” (`isNewRow`, `appendRow()`) and
  `insertColumns(at:titles:)` make it editable right away.
- **From clipboard:** first `public.utf8-tab-separated-values-text` (Excel, Numbers and
  LibreOffice provide it), then HTML tables (`<table>` from browsers, a small tolerant SAX
  reader), and plain text last. Plain text goes through `DialectSniffer` (separator, header,
  number format). That needs a `TextBuffer` initializer for in-memory `Data`, since today
  only `MappedFile` exists.
- **App:** `CSVDocument.init()` creates an empty model, which also removes the restoration
  crash. New `init(clipboard:)`. File menu: “New” (⌘N) and “New from Clipboard” (⌥⌘N,
  disabled without suitable content). The first ⌘S shows the save panel with format choice
  (`SaveAccessory`); the default is CSV.
- Setting “At launch: Open dialog / empty document / nothing”
  (`applicationShouldOpenUntitledFile`).
- The inspector shows what was detected on paste and allows correcting it (`reinterpret`
  over the in-memory buffer).
- Tests: paste from Excel TSV, from an HTML table, from semicolon CSV; save round trip of an
  empty document.

### 0.8 in detail: appearance settings

A new “Appearance” section in `SettingsView` (`@AppStorage`). `Theme` reads the values
instead of constants and falls back to today's values:

| Setting | Default (today) | Theme value |
|---|---|---|
| Highlight color (selection, edited marker, accent) | ruby red `#CB2C30` (CSVandMe+: emerald `#2C8722`) | `accent`, `selectionFill`, `editedMarker` |
| Selection opacity | 16 % | `selectionFill` |
| Grid lines: on/off, horizontal only/both, width/color | subtle, both | `gridLine` |
| Border of the active cell (color, width) | accent | cursor frame in `GridCellView` |
| Zebra stripes | off | new |
| Comparison mark color | system blue 18 % | `diffFill` |
| Font: monospaced/system, size, row height factor | monospaced digits 12 pt, ×1.75 | `gridFont`, `rowHeight` |

- Color wells with “Use system accent color” and “Reset”. Colors are stored as sRGB hex,
  with light/dark variants where needed (grid lines).
- Changes apply immediately via a notification that makes `GridViewController` redraw
  (`needsDisplay`, `noteHeightOfRows`), as font-size changes do today.
- Help (en + de) gets an “Appearance” section; strings go into the String Catalog.

Phase 0 shipped completely (2026-12-12). Notes on 0.1–0.6: the structure check costs ~3 % of
indexing time (median of 7 runs, 10 M rows); invalid UTF-8 is not detected yet (→ 4.7); `make bench`
compares medians against a per-machine baseline (`scripts/bench.sh`) instead of a unit test;
frozen columns are drawn by the row ruler (no second table view) and cannot be moved or resized
while frozen; VoiceOver reads cells of the table but not frozen cells.

Shipped 0.7/0.8 (2026-12-12). Deviations from the plan: settings are split into tabs
(General, Appearance, Status Bar, Wikidata); zebra stripes were already on and are now a
toggle; a new document's inspector shows a note instead of options.

## Phase 1 – Reproducibility: steps, history, recipes (core piece)

Every data-changing action is described as a serializable, versioned `Step` (`Codable`),
e.g. `.transform(column:, grel:)`, `.split`, `.merge`, `.deleteRows(filter:)`,
`.dedupe(columns:, options:)`, `.sort(keys:)`, `.renameColumn`, `.pseudonymize`,
`.replace(spec:)`. Columns are referenced **by title** (as in the QS schema), rows by filter
expression instead of index.

- 1.1 ✅ `CMCore/Steps/Step.swift` + `StepRunner`, built on `ColumnBuild`/`applyColumnBuild`,
  `Duplicates.find`, `GRELJob`, `TextMatcher`.
- 1.2 ✅ History sidebar: list of steps, click = view the state before it (via the undo stack),
  “Remove from here”.
- 1.3 ✅ **Save/apply recipes** (`.cmrecipe`, JSON) with a preview of missing columns. Possible:
  import the subset of OpenRefine operation JSON we can map (GREL transforms, split, rename),
  a good argument for people switching from OpenRefine.
- 1.4 ✅ Batch processing: apply a recipe to a folder → output folder (same or other format),
  with progress and an error list. Sandbox: input and output folders are each chosen via
  NSOpenPanel; recipes are opened/saved via panels, recent ones kept as bookmarks.
- 1.5 ✅ Row filter as a **GREL expression** (`[Name].length() > 3 && [City] == "Köln"`):
  conditions across columns that AutoFilter can't express. Also a filter type in steps.

Phase 1 shipped (2026-12-12). Deviations from the plan:
- The history is an inspector tab (“Import” / “History”, ⌥⌘Y), not a separate sidebar. One entry
  per undo group; its position is moved by undo actions registered in the same group, so history
  and ⌘Z can't drift apart. Clicking an entry undoes/redoes up to it; there is no separate
  “Remove from here” — like OpenRefine, undone (grey) entries disappear with the next change.
- Steps are recorded by the existing dialogs (the app doesn't run them through `StepRunner`);
  `StepRunner` executes recipes (in the app on a private model copy in the background, adopted
  as one undo step via `TableModel.EditState`) and batch runs. Not repeatable: single cells,
  paste, inserted rows, pseudonyms, AI per-cell answers, Wikidata, selections that aren't whole
  columns, filters by row subset/facets.
- New commands “Delete Visible Rows” / “Keep Only Visible Rows” record row deletion as a filter.
- Expressions record the columns they use (`uses`, `expressionColumns`): `[Title]` of a missing
  column would otherwise parse as a list and match nothing silently.
- OpenRefine import: text-transform, column-addition, rename, removal, reorder, split
  (separator mode); faceted operations are skipped and listed.
- Batch: no bookmarks for recent recipes yet (panels only); subfolders are not processed.

## Phase 2 – Several files

- 2.1 ✅ **Lookup / join:** pick a second file or an open document, pair key columns
  (multi-column, trim/lowercase/fingerprint as in `Duplicates`), take over columns. Modes
  left / inner / anti (“rows without match”). Hash join on key strings, result through
  `ColumnBuild` as one undo step. Reuses the pairing logic from `TableDiff.compare`.
- 2.2 ✅ **Append:** stack files of the same structure (columns matched by title, optional
  “source file” column). Folders via drag & drop. Opens a new document; the large case
  streams directly into an output file.
- 2.3 ✅ **Group & aggregate:** group columns + measures (count, sum, mean, min/max, median,
  distinct count, first/last, joined). Result in a new window; parallel like
  `Pipeline.distinctValues`. Optional cross table.
- 2.4 ✅ Extend comparison (`TableDiff`): export the diff as a table (added/removed/changed +
  old/new values), map columns with different titles.
- 2.5 ✅ Split a file by column value or every N rows into several files (common before uploads
  with size limits). Sandbox: the target folder is chosen via NSOpenPanel.
- Sandbox for 2.1/2.2: second files come from a panel, drag & drop or an already open
  document; folders from a folder panel or a drop.

Phase 2 shipped (2026-12-12). Deviations from the plan:
- One chooser for “the other table” (another open document or a file) serves lookup and compare.
- Lookup modes: add columns / add and delete rows without match / only show rows without match;
  the key pair is guessed from value overlap. Several matches: first or all values joined.
- Append opens the result as a new untitled document (streamed into a temp CSV first, so size is
  not limited by memory); folders are expanded one level; no drag & drop of folders yet.
- Group & aggregate always opens a new document; cross table limited to 500 columns.
- Compare: columns with different titles are paired by hand; the side-by-side export joins the
  existing per-cell report.
- Join/append/split are not recipe steps yet (they involve other files).

## Phase 3 – Queries and analysis

- 3.1 ✅ **SQL console** on `libsqlite3` (system library): a virtual table
  (`sqlite3_create_module`) reads directly from `CellReader`/`snapshot()`, without copying
  10 M rows. Every open document is a table. Result as a new document or as a row subset
  (`rowSubset`).
- 3.2 ✅ Column types & validation: set a type per column (text, integer, decimal, date with
  format, bool, email, URL, regex, value list, required, unique) → mark violations (like
  `diffMarks`), export a report. Import/export as **Frictionless Table Schema** (JSON), an
  open standard in the open-data world. Builds on `ColumnProfiler`.
- 3.3 ✅ Visual profile: histogram/top-values bars, length distribution, date range per column
  in `ProfileView` (Swift Charts).
- 3.4 ✅ Selection statistics (median already exists): min/max, quantiles, distinct count
  (`SelectionStats`).

Phase 3 shipped (2026-12-12). Deviations from the plan:
- SQL is read-only and opens as a sheet per document; the virtual table always scans (no index
  use); numbers are recognized per column from a sample, values with leading zeros stay text.
- Schema rules are not saved with the file (the sandbox forbids sidecar files); export/import the
  schema as Frictionless JSON instead. Schema checks are not recipe steps yet.
- Violations are marked like comparison differences (orange) and shown as a row subset; the report
  has one row per violation.
- Profile charts: histogram, date range, text lengths; the top-values bars existed already.

## Phase 4 – Import/export for professionals

- 4.1 ✅ Export options in `SaveAccessory`: quoting (minimal / all / non-numeric / never),
  escape style (`""` vs `\"`), line ending (LF/CRLF; `Dialect.lineEnding` exists but isn't
  selectable), decimal separator, date format, “visible rows/columns only” (`exportRows`
  exists for duplicates).
- 4.2 ✅ More output formats: **JSON (array of objects), JSON Lines, Markdown table, SQL
  `INSERT`/`CREATE TABLE`, HTML table**, fixed width. Parquet only on demand, as a separate
  spike (Thrift metadata + Snappy/ZSTD would have to be implemented in-house).
- 4.3 ✅ Copy as… (Markdown, JSON, SQL `IN` list, TSV with header) in the context menu.
- 4.4 ✅ Import: combine multi-row Excel headers, fill merged cells, trim empty edge
  rows/columns; compressed files (`.csv.gz`, `.zip` with one CSV; `ZipReader` exists, gzip
  via `Compression`).
- 4.5 Streaming for large XLSX/JSON (shared strings + row offsets instead of `[[String]]`),
  only once users report XLSX files with > ~1 M rows.
- 4.6 ✅ **Watch/reload:** notice when the file changes on disk (`NSFilePresenter`, works in the
  sandbox for the opened file), “Reload”; tail mode for growing log files (index only the
  appended part).
- 4.7 ✅ Repair tools (use 0.3): fix mojibake (`Ã¤` → `ä`, double-decoded UTF-8), normalize
  line endings, merge shifted fields (too many fields), show/remove invisible characters
  (NBSP, zero-width, BOM in the middle of the file).

Phase 4 shipped (2026-12-13) except 4.5 (streaming XLSX/JSON — still waiting for demand) and
Parquet. Deviations from the plan:
- Export-only formats appear in “Export” but not in “Save As” (the document stays a table file).
- The date format is not an export option (dates are written as they are; GREL converts them).
- Title rows are combined in the inspector (“Title rows: n”); empty edge rows/columns of
  spreadsheets are always trimmed, merged cells always filled.
- Following a growing file re-reads and re-indexes it completely (fast enough: 10 M rows in
  1–2 s) instead of indexing only the appended part.
- Mojibake/invisible-character repair are GREL functions, so they are recipe steps; mixed line
  endings are unified by saving (the report says so); merging surplus fields is offered in the
  structure report.

## Phase 5 – Automation and integration

- 5.1 ✅ **App Intents / Shortcuts:** “Convert file”, “Apply recipe”, “Create profile”, “Table
  from text”. This is the automation path of the base variant: Shortcuts pass files as
  `IntentFile` with access rights, so it is fully sandbox-compatible. Uses the same CMCore
  steps as the CLI.
- 5.2 ✗ Quick Look extension for CSV/TSV — built, then removed: macOS keeps its own CSV preview
  (`Office.qlgenerator`) and never asks a third-party extension for CSV.
- 5.3 ✅ Services menu: “Open selected text as table”.

Phase 5 shipped (2026-12-13). Notes:
- No Xcode project: the App Intents metadata is extracted by `scripts/appintents.sh`
  (const values from the compiler + `appintentsmetadataprocessor`); needs full Xcode installed
  for building.
- Shortcuts phrases are English only (no AppShortcuts.xcstrings yet).

## Phase 6 – Comfort and polish (ongoing)

- ✅ Native window tabs (`tabbingMode`), split view of the same file.
- ✅ Conditional formatting (color by rule/value range), colored columns.
- ✅ Cell detail view for long text/JSON (sheet with wrapping, pretty-printed JSON).
- ✅ Row bookmarks, “row as form” (edit one row vertically, invaluable with 80 columns).
- ✅ Fill down/series (⌘D), fill a column with a constant or a running number.

Phase 6 shipped (2026-12-13). Notes:
- Formatting rules, bookmarks and the split are view-only (not saved, not undoable), in line with
  “saved views per file” being deliberately not planned.
- Split view: two `GridViewController`s on one document (`CSVDocument.grids`); the focused pane
  drives the status bar and dialogs. A nested `NSSplitViewController` raised `NSRangeException`
  on window setup, so the panes live in a plain `NSSplitView`.
- Verified in the GUI (test copy): fill series, cell detail with JSON, row form navigation,
  bookmarks, live rule preview, split and unsplit. Found on the way: the hidden find bar's
  `onAppear` took the keyboard focus from the table (fixed).

Follow-ups (2026-12-13): sheet choice when opening a workbook with several sheets (plus a sheet
menu in the status bar); JSON option “Flatten all levels” (one column per list element);
“Open in Excel/LibreOffice” removed (user decision — export covers it, and the temporary copies
in Caches held whole tables).

Release review (2026-12-13): menus regrouped by purpose (Table / Data / Analyze, no duplicates),
toolbar with quick filter, Sort and Analyze menus and optional buttons for most tools, filter chip
in the status bar (every active filter, each removable), status-bar statistics via right-click,
welcome window with a sample table (new launch default), window subtitle with the detected
format, appearance default “system”, help: complete overview, “where to find what”, privacy page,
corrected autosave statement (CSV/TSV/TXT are autosaved in place), number & date format instead of
“language” in the inspector, German help consistently uses “du”.
Still open for the release (needs the developer account): signing/notarization targets,
`PrivacyInfo.xcprivacy` (UserDefaults, file timestamps), `ITSAppUsesNonExemptEncryption`,
version 1.0, App Store metadata and privacy policy URL; decide whether to support macOS 15 by
gating the AI instruction behind `#available`.

French and Spanish localization (2026-12-13): string catalog, help, Wikidata help, GREL docs and
tested examples, sample tables, keywords and the AI column-title heuristic per language; the AI
prompts stay English/German (French and Spanish use the English ones). HTML entities now cover all
of Latin-1 (GREL `unescape`, HTML paste). Open: App Store metadata in four languages; Siri phrases
for the Shortcuts actions are English only.

## Deliberately not planned

- Excel-style formulas and cell references: a different product category. GREL + steps
  cover repeatable computation.
- Network features in the base variant (cloud storage, database connections): they would
  break the privacy promise. If ever, as another plus module following the Wikidata pattern.
- Saved views per file (filter/sort/hidden columns in a sidecar file).
- An Electron/cross-platform version: the performance comes from mmap/AppKit.

## Priorities

| Rank | Package | Value | Effort |
|---|---|---|---|
| 1 | 0.7 New document / from clipboard + 0.8 appearance | high, visible quickly | small |
| 1 | 0.3 Structure check + 4.7 repair | very high (trust) | small–medium |
| 2 | 0.1 Refactor + 0.2 column overlay | prerequisite | medium |
| 3 ✅ | Phase 1 steps/recipes | unique selling point | large |
| 4 ✅ | 2.1 Join + 2.2 append | very high | medium |
| 5 ✅ | 4.1–4.3 Export options/formats/copy as | high, visible quickly | small |
| 6 ✅ | 3.1 SQL console | high for technical users | medium |
| 8 ✅ | 2.3 Grouping, 3.2 schema validation | high for analysis/open data | medium |
| 9 | 0.5/0.6, phase 6 | quality/comfort | ongoing |

Milestones: **0.9** = ranks 1–2 + 5 · **1.0** = phase 1 + 2.1/2.2 (App Store) ·
**1.1** = SQL + CLI · **1.2** = grouping, schema, phase 6.

## Key files

- `Sources/CMCore/Model/TableModel.swift` (overlay, `RowState`, column overlay)
- `Sources/CMCore/Model/Pipeline.swift` (filters, aggregation, expression filter)
- `Sources/CMCore/Model/RowProvider.swift` (`MemoryRowProvider`), `Text/TextBuffer.swift` (in-memory data)
- `Sources/CMCore/Text/RecordIndexer.swift` (structure report)
- `Sources/CMCore/Write/` (formats and options)
- `Sources/CSVandMe/Grid/GridViewController.swift` (split up)
- `Sources/CSVandMe/Document/CSVDocument.swift` (`init()`, `init(clipboard:)`), `SaveAccessory.swift`
- `Sources/CSVandMe/Theme/Theme.swift`, `Views/SettingsView.swift`, `App/MainMenu.swift`
- new: `Sources/CMCore/Steps/`, `Sources/CMCore/Query/` (SQLite virtual table), `Sources/csvandme-cli/`
- `Package.swift` (CLI target, `linkerSettings: .linkedLibrary("sqlite3")`)

## Verification (per package)

- `make check` (both variants) and `make test`; new logic with unit tests in CMCore
  (fixtures for broken files: wrong field count, unclosed quotes, mojibake, CRLF/LF mix).
- `make bench` against the baseline (10 M rows): no regression > 10 %.
- Headless test via the CLI on real files (e.g. a 500k-row file).
- Manually with `make run` / `make run-plus`. **Mandatory per package:** a run with
  `make app SANDBOX=1` (copy with a different bundle ID, see CLAUDE.md) and no sandbox
  denials in Console.app (`sandboxd`).
- Help en + de, README and docs/README.de.md updated (CLAUDE.md rule).
