# Contributing

Thanks for your interest in csv|and|me! Bug reports, test files that break an importer,
translations and pull requests are welcome.

## Before you start

- Read [CLAUDE.md](CLAUDE.md) — it explains the architecture and the reasons behind many
  decisions (performance tricks, AppKit workarounds, user requirements). Please keep those
  constraints in mind; several look odd but fix real bugs.
- Bigger changes: open an issue first so we can agree on the approach.

## Conventions

- **Language:** code, identifiers, comments, commit messages and developer docs are in
  English. User-visible text is localized (see below).
- **No third-party dependencies.** CMCore depends on Foundation/Compression only.
- **Logic goes into `CMCore`** with unit tests; the app target is AppKit glue.
- **Performance matters:** the app must stay responsive with 10 million rows. Background
  work uses immutable inputs (`pipelineInput()`, `snapshot()`); `TableModel` is main-thread
  only. Don't reintroduce per-field closures in hot loops.
- **Both variants must build:** Wikidata UI/network code belongs in
  `Sources/CSVandMe/Wikidata/` or `Sources/CMWikidata/`; core files only get short
  `#if WIKIDATA` blocks. The base variant must never contain network code.
- Swift 5 language mode is deliberate (AppKit + GCD without Sendable ceremony).

## User-visible text

- Write UI strings in English with `String(localized:)` (AppKit, models, errors) or as
  SwiftUI string literals (`Text("…")`, `Button("…")`). Don't build sentences from
  fragments; use interpolation (`String(localized: "\(n) rows")`).
- Run `make strings` after changing UI text. It updates
  `Resources/Localizable.xcstrings` and lists keys without a German translation — add
  them (Xcode's catalog editor works well) before submitting.
- Every user-visible change also updates the **in-app help in both languages**
  (`Sources/CSVandMe/Views/Help/HelpContent+en.swift` and `+de.swift`, Wikidata pages in
  `Sources/CSVandMe/Wikidata/WikidataHelp+*.swift`). New GREL functions need a
  description and an example in `GRELLibrary.swift` (English) and `GRELLibrary+de.swift`;
  `GRELTests.testHelpExamples` evaluates every example.

## Checklist for a pull request

```sh
make check   # both variants build
make test    # all tests pass
make strings # catalog in sync, no untranslated keys
```

- Describe what changed and how you tested it (ideally with a sample file).
- Test files must not contain personal data.

## License of contributions

By submitting a pull request you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE), like the rest of the project (section 5 of the license).
Only submit code and texts you wrote yourself or that are compatible with it — and no
text copied from other documentation without its license notice.

## Translations

To add a language, see “Localization” in the [README](README.md).
