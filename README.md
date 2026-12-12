# csv|and|me

A native macOS viewer and editor for tables, built for **very large CSV files**:
10 million rows (830 MB) are fully indexed in 1–2 seconds and sorted in about 5 seconds.

- **Open:** CSV, TSV, TXT (any separator or fixed width), XLSX, ODS, XML (generic and
  Excel 2003 XML), JSON and JSON Lines. Character set, separator, quoting, header row and
  number format are detected automatically.
- **View:** sort (multiple keys, umlauts sorted next to their base letter), AutoFilter like
  Excel/LibreOffice, find & replace with regular expressions.
- **Edit:** cells, rows and columns with full undo; insert, hide, split and merge columns.
- **Check:** column profile with issues (invalid emails/URLs, postal codes, different
  spellings, stray spaces …), duplicates (exact, fuzzy fingerprint, Cologne phonetics),
  comparison with a second file.
- **Transform:** [GREL](https://openrefine.org/docs/manual/grelfunctions) expressions as in
  OpenRefine (75 functions, live preview), or an instruction in your own words processed
  by Apple Intelligence **on device**.
- **Pseudonymize:** replace personal data with random IDs and restore them later from a
  key file.
- **Save:** CSV in the detected dialect (unchanged rows are written byte for byte),
  “CSV (Excel, German)”, TSV, XLSX, ODS.

The UI is available in **English and German**. The in-app help (⌘?) documents every
feature with examples.

## Two variants

| | **CSVandMe** | **CSVandME+** |
|---|---|---|
| Purpose | App Store version | power users |
| Network access | none — no network code in the binary | Wikidata only, always user-triggered |
| Wikidata reconciliation, data extension, QuickStatements export | – | ✓ |
| App Sandbox | prepared (`make app SANDBOX=1`) | no |
| Bundle ID | `de.pluralog.csvandme` | `de.pluralog.csvandme.plus` |

Both are built from the same code. `Package.swift` reads `CSVANDME_PLUS=1` to link the
`CMWikidata` target, compile `Sources/CSVandMe/Wikidata/` and define `WIKIDATA`. Files
round-trip between the variants: the base app shows Wikidata cells as plain labels and
saves them unchanged.

CSVandME+ adds OpenRefine-style reconciliation against Wikidata (via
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
make run-plus         # build/CSVandMePlus.app (CSVandME+)
make install          # replace /Applications/CSVandMe.app
make install-plus     # replace /Applications/CSVandMePlus.app
make app SANDBOX=1    # App Store variant signed with the App Sandbox entitlements
make check            # debug build of both variants
make test             # unit tests (CMCore, CMWikidata)
CSVANDME_LIVE=1 make test   # additionally against the real Wikidata services
make strings          # update the String Catalog from the source
```

The app bundles are signed ad hoc for local use. App Store distribution needs your own
signing identity and provisioning.

### Headless conversion

The binary can convert files without UI — handy for testing importers on real files and
for benchmarks. Environment variables are used instead of arguments because AppKit treats
arguments as documents:

```sh
CSVANDME_CONVERT=input.xlsx CSVANDME_CONVERT_OUT=output.csv \
CSVANDME_CONVERT_FORMAT=csvExcelGerman \
  build/CSVandMe.app/Contents/MacOS/CSVandMe
```

Formats: `csv`, `csvExcelGerman`, `tsv`, `xlsx`, `ods`. `CSVANDME_BENCH=1` additionally
prints timings for loading, indexing, sorting and searching. (Not available in a
sandboxed build — the sandbox only grants access to files the user chose.)

## Project layout

```
Sources/CMCore       all logic, Foundation only, unit-tested (parsing, model, writers, GREL, ZIP)
Sources/CMWikidata   network side of Wikidata (CSVandME+ only)
Sources/CSVandMe     AppKit app (NSDocument, NSTableView); SwiftUI for panels and dialogs
  Wikidata/          Wikidata UI — compiled only for CSVandME+
  Views/Help/        in-app help, one file per language
Resources/           Info.plist, entitlements, String Catalog, icons
scripts/             sync-strings.py (String Catalog maintenance)
Tests/               CMCoreTests, CMWikidataTests (fixtures included)
```

[CLAUDE.md](CLAUDE.md) contains detailed architecture notes (text pipeline, model,
document semantics, grid, Wikidata) and the design decisions behind them.

## Localization

English is the development language; German is the first translation.

- UI strings use `String(localized:)` or SwiftUI string literals. They live in
  [`Resources/Localizable.xcstrings`](Resources/Localizable.xcstrings), a String Catalog
  you can edit in Xcode.
- `make strings` rebuilds with `-emit-localized-strings` (the compiler reports every key
  with its exact format specifiers), adds new keys, removes unused ones and lists keys
  that still lack a translation.
- `make app` compiles the catalog into the bundle's `*.lproj` folders.
- Long texts are not in the catalog: the in-app help exists once per language
  (`Sources/CSVandMe/Views/Help/HelpContent+en.swift` / `+de.swift`,
  `Sources/CSVandMe/Wikidata/WikidataHelp+en.swift` / `+de.swift`), as do the GREL
  function descriptions (`GRELLibrary.swift` / `GRELLibrary+de.swift`).

**Adding a language:** add it to `CFBundleLocalizations` in `Resources/Info.plist`, add the
translations to the catalog (in Xcode or by editing the JSON), create
`Resources/<lang>.lproj/InfoPlist.strings`, and add help/GREL texts for the language
(`UILanguage` picks them).

The Apple Intelligence prompts are intentionally German (see `ColumnAI.swift`); English
instructions work too.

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

“Open in Excel/LibreOffice” writes a temporary copy into the app's container; copies
older than one hour are deleted at launch and quit.

## Privacy

Everything stays on the Mac. CSVandMe never connects to the internet. CSVandME+ contacts
Wikidata only when you start a Wikidata action; responses containing cell values are not
cached on disk. Apple Intelligence runs on device.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Copyright 2026 Pluralog. Licensed under the [Apache License, Version 2.0](LICENSE).

The names “csv|and|me”, “CSVandMe” and “CSVandME+” and the app icon are **not** covered by
the license: forks and redistributions must use their own name and icon (see
[NOTICE](NOTICE)). GREL is the expression language of [OpenRefine](https://openrefine.org);
csv|and|me implements it independently and contains no OpenRefine code.
