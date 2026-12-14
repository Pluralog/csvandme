# CSVandMe — Advanced CSV Editor & Viewer

A native macOS viewer and editor for tables, built for **very large CSV files**:
10 million rows (830 MB) are fully indexed in 1–2 seconds and sorted in about 5 seconds.

- **Open:** CSV, TSV, TXT (any separator or fixed width), XLSX, ODS, XML (generic and
  Excel 2003 XML), JSON and JSON Lines — also compressed (`.csv.gz`, `.zip`). Workbooks with
  several sheets ask which one to open; JSON lists inside records are joined or flattened into
  one column per element. Character set,
  separator, quoting, header row and number format are detected automatically; merged
  spreadsheet cells are filled, several title rows can be combined. Files changed by other
  programs reload (“Follow End of File” for growing logs).
- **View:** sort (multiple keys, umlauts sorted next to their base letter), AutoFilter like
  Excel/LibreOffice, a quick filter in the toolbar, find & replace with regular expressions. A
  filter chip in the status bar lists everything that hides rows, each removable on its own.
- **Find your way:** a welcome window with recent files and a sample table, menus ordered by
  purpose (Table, Data, Analyze), an “Analyze” toolbar menu and optional toolbar buttons for
  most tools (View → Customize Toolbar…).
- **New:** an empty table (⌘N) or a table from the clipboard (⌥⌘N) — cells copied from Excel or
  Numbers, an HTML table from the browser, or CSV text.
- **Edit:** cells, rows and columns with full undo; insert, hide, split and merge columns.
  Pasting past the last row or column extends the table. Fill down (⌘D), continue a series
  (numbers, dates, “Item 7”), fill with a value or running numbers.
- **Large tables:** go to row/column (⌘J), freeze columns while scrolling horizontally, split
  the window to see two places of one table, row bookmarks, a row as a form (⇧⌘F), long text
  and indented JSON in a cell detail view (⇧⌘I), conditional formatting and column colors;
  VoiceOver reads the cells.
- **Check:** structure check while reading (rows with a different number of fields, unclosed
  quotes, mixed line endings, NUL bytes), column profile with issues (invalid emails/URLs, postal codes, different
  spellings, stray spaces …), duplicates (exact, fuzzy fingerprint, same sound via Soundex or Cologne phonetics),
  comparison with a second file.
- **Transform:** [GREL](https://openrefine.org/docs/manual/grelfunctions) expressions as in
  OpenRefine (77 functions, live preview), or an instruction in your own words processed
  by Apple Intelligence **on device**.
- **Several tables:** look up values in another table (VLOOKUP-style join on one or more
  key columns, exact, fuzzy or by sound), append files with columns matched by title, group &
  aggregate (sum, mean, median, distinct count … and cross tables), split a table into files per
  value or every N rows, compare with column mapping and a side-by-side report.
- **Query & validate:** SQL over the open tables (SQLite virtual tables — nothing is copied), a
  schema check per column (types, required, unique, patterns, allowed values, ranges) that
  imports and exports **Frictionless Table Schema**, charts in the column profile, and
  min/max/quartiles/distinct counts for the selection.
- **Repeat:** every change is listed in the history; the repeatable ones (GREL, split/merge,
  rename, sort, duplicates, replace, rows deleted by a filter — also a GREL row filter) are saved
  as a **recipe** (`.cmrecipe`, JSON) and applied to the next delivery or to a whole folder of
  files. OpenRefine operation histories can be opened as recipes.
- **Automate:** Shortcuts actions (convert, apply recipe, profile, table from text) and a Services
  menu entry that opens the selected text of any app as a table.
- **Look:** follows the system by default, or light, dark, or mixed (dark sidebars, light table); highlight color
  ruby red (emerald green in CSVandMe+), grid lines, font and row height in Settings.
- **Pseudonymize:** replace personal data with random IDs and restore them later from a
  key file.
- **Save:** CSV in the detected dialect (unchanged rows are written byte for byte),
  “CSV for Excel” (UTF-8 with BOM and the list separator of your region), TSV, XLSX, ODS;
  export with quoting/escape/decimal options, and as JSON, JSON Lines, Markdown, HTML, SQL or
  fixed-width text. “Copy As” puts the selection on the clipboard in these formats.
- **Repair:** merge rows with too many fields, fix mojibake (“KÃ¶ln” → “Köln”), remove
  invisible characters, show them in the grid.

The UI is available in **English, German, French and Spanish** — by default the system's language, changeable
in Settings → General → Language (after a restart). Number and date formats follow the
region in System Settings and the file's detected format, never the UI language. The in-app
help (⌘?) documents every feature with examples.

## Download

- **CSVandMe** — Mac App Store (link follows after review).
- **CSVandMe+** — the DMG on the [Releases](../../releases) page (signed and notarized by Apple).

Privacy policy: [docs/PRIVACY.md](docs/PRIVACY.md).

## Two variants

| | **CSVandMe** | **CSVandMe+** |
|---|---|---|
| Purpose | App Store version | power users |
| Network access | none — no network code in the binary | Wikidata only, always user-triggered |
| Wikidata reconciliation, data extension, QuickStatements export | – | ✓ |
| App Sandbox | yes (`make app SANDBOX=1`, always for `make appstore`) | no |
| Distribution | Mac App Store | GitHub Releases (notarized DMG) |
| Bundle ID | `de.pluralog.csvandme` | `de.pluralog.csvandme.plus` |

Both are built from the same code. `Package.swift` reads `CSVANDME_PLUS=1` to link the
`CMWikidata` target, compile `Sources/CSVandMe/Wikidata/` and define `WIKIDATA`. Files
round-trip between the variants: the base app shows Wikidata cells as plain labels and
saves them unchanged.

CSVandMe+ adds OpenRefine-style reconciliation against Wikidata (via
wikidata-reconciliation.wmcloud.org or SPARQL for unique identifiers), facets, inline
candidates, fetching property values, and a QuickStatements schema with constraint checks.
Only the values of the column being reconciled are sent, and only after confirmation.

## Requirements

- macOS 26 or later (Apple Intelligence features need a supported Mac).
- Xcode 26 or later (the build uses the Swift 6.2 toolchain, SwiftUI macros, XCTest and
  `xcstringstool`). Plain Command Line Tools are not enough.
- No third-party dependencies — ZIP is implemented on top of `Compression` and zlib's
  `crc32`.

## Building

```sh
make run              # build/CSVandMe.app (without Wikidata) and open it
make run-plus         # build/CSVandMePlus.app (CSVandMe+)
make install          # replace /Applications/CSVandMe.app
make install-plus     # replace /Applications/CSVandMePlus.app
make app SANDBOX=1    # App Store variant signed with the App Sandbox entitlements
make check            # debug build of both variants
make test             # unit tests (CMCore, CMWikidata)
make bench            # performance check against a per-machine baseline
CSVANDME_LIVE=1 make test   # additionally against the real Wikidata services
make strings          # update the String Catalog from the source
```

The app bundles are signed ad hoc for local use. Release builds (universal, signed with the
developer account) come from `make appstore` (App Store `.pkg`) and `make release-plus`
(notarized CSVandMe+ DMG for GitHub Releases) — see [docs/RELEASE.md](docs/RELEASE.md).

### Headless conversion

The binary can convert files without UI — handy for testing importers on real files and
for benchmarks. Environment variables are used instead of arguments because AppKit treats
arguments as documents:

```sh
CSVANDME_CONVERT=input.xlsx CSVANDME_CONVERT_OUT=output.csv \
CSVANDME_CONVERT_FORMAT=csvExcel \
  build/CSVandMe.app/Contents/MacOS/CSVandMe
```

Formats: `csv`, `csvExcel` (the old name `csvExcelGerman` still works), `tsv`, `xlsx`, `ods`. `CSVANDME_BENCH=1` additionally
prints timings for loading, indexing, sorting and searching. (Not available in a
sandboxed build — the sandbox only grants access to files the user chose.)

## Project layout

```
Sources/CMCore       all logic, Foundation only, unit-tested (parsing, model, writers, GREL, ZIP)
  Steps/             repeatable steps, recipes, StepRunner, batch processing, OpenRefine import
  Query/             SQL over open tables (SQLite virtual table module)
Sources/CMWikidata   network side of Wikidata (CSVandMe+ only)
Sources/CSVandMe     AppKit app (NSDocument, NSTableView); SwiftUI for panels and dialogs
  Wikidata/          Wikidata UI — compiled only for CSVandMe+
  Views/Help/        in-app help, one file per language
Resources/           Info.plist, entitlements, String Catalog, icons
scripts/             sync-strings.py (String Catalog), bench.sh, appintents.sh (Shortcuts metadata)
Tests/               CMCoreTests, CMWikidataTests (fixtures included)
```

[CLAUDE.md](CLAUDE.md) contains detailed architecture notes (text pipeline, model,
document semantics, grid, Wikidata) and the design decisions behind them.

## Localization

English is the development language; German, French and Spanish are translated.

- UI strings use `String(localized:)` or SwiftUI string literals. They live in
  [`Resources/Localizable.xcstrings`](Resources/Localizable.xcstrings), a String Catalog
  you can edit in Xcode.
- `make strings` rebuilds with `-emit-localized-strings` (the compiler reports every key
  with its exact format specifiers), adds new keys, removes unused ones and lists keys
  that still lack a translation.
- `make app` compiles the catalog into the bundle's `*.lproj` folders.
- Long texts are not in the catalog: the in-app help exists once per language
  (`Sources/CSVandMe/Views/Help/HelpContent+en/de/fr/es.swift`,
  `Sources/CSVandMe/Wikidata/WikidataHelp+en/de/fr/es.swift`), as do the GREL
  function descriptions (`GRELLibrary.swift` / `GRELLibrary+de/fr/es.swift`).

Rules that keep the app international:

- **Language ≠ region.** The UI language (`UILanguage`, chosen in Settings or by the
  system) only picks texts. Number/date formats come from the file's detected locale or
  `Dialect.systemLocale` (the region in System Settings); there is no hard-coded `de_DE`
  default. Exports for Excel use the region's list separator (`Dialect.excel()`).
- **Examples belong to their language.** English texts use English examples (names,
  places, number formats), German texts German ones, and so on — including the GREL help
  examples (`GRELLibrary.docs`, `germanExamples`, `frenchExamples`, `spanishExamples`, all
  tested with their locale).
- **Words the heuristics look for** in instructions or column titles (anonymization
  style, key/name/postal-code columns) live per language in `CMCore/Text/Keywords.swift`;
  lookups use all languages, since data and instructions don't always match the UI.

**Adding a language:** add it to `CFBundleLocalizations` in `Resources/Info.plist`, to
`UILanguage.Language` and to `LANGS` in `scripts/sync-strings.py`, add the translations to
the catalog (in Xcode or by editing the JSON), create `Resources/<lang>.lproj/` with
`InfoPlist.strings` and `ServicesMenu.strings` (and list it in the Makefile), add help/GREL
texts and examples for the language (`UILanguage.current` picks them), a sample table
`Resources/Samples/Sample-<lang>.csv`, and its words to `Keywords.swift`.

The Apple Intelligence prompts exist in English and German (`ColumnAI.Prompts`, plus one
`@Generable` type per language because `@Guide` descriptions are static); they follow the
UI language — other languages use the English prompts. With prompts in one language the
small model answers in that language even when told otherwise, so a new UI language needs
its own probed prompt set.

## App Sandbox

The App Store variant is prepared for the App Sandbox
([`Resources/CSVandMe.entitlements`](Resources/CSVandMe.entitlements): user-selected
files read/write and app-scoped bookmarks, **no network**). `make app SANDBOX=1` signs
with these entitlements. What changes inside the sandbox:

- Imported files (XLSX/ODS/XML/JSON) are restored after a relaunch through a
  security-scoped bookmark.
- The QuickStatements sidecar (`‹file›.wikidata.json`) is neither read nor written — the
  sandbox only grants access to the chosen file itself.
- Headless conversion has no file access.

## Privacy

Everything stays on the Mac. CSVandMe never connects to the internet. CSVandMe+ contacts
Wikidata only when you start a Wikidata action; responses containing cell values are not
cached on disk. Apple Intelligence runs on device.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Planned features: [docs/ROADMAP.md](docs/ROADMAP.md).

## License

Copyright 2026 Pluralog. Licensed under the [Apache License, Version 2.0](LICENSE).

The names “CSVandMe” and “CSVandMe+” and the app icon are **not** covered by
the license: forks and redistributions must use their own name and icon (see
[NOTICE](NOTICE)). GREL is the expression language of [OpenRefine](https://openrefine.org);
CSVandMe implements it independently and contains no OpenRefine code.
