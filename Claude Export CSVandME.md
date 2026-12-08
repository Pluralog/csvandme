# csv|and|me für Windows – vollständige Bauanleitung

> **Für das LLM, das diese App baut:** Dieses Dokument ist die einzige Spezifikation. Es beschreibt die
> bestehende macOS-App *csv|and|me* (Swift/AppKit) so genau, dass du sie als native Windows-App neu
> bauen kannst – ohne den Swift-Code zu sehen. Halte dich an Algorithmen, Konstanten, Texte und
> Verhalten, wie sie hier stehen. Wo Windows anders tickt als macOS, steht ausdrücklich, was zu tun ist
> (Markierung **[Windows]**). Wo eine Entscheidung offen ist, steht **[Entscheidung]** mit Empfehlung.
> Arbeite die Meilensteine in Kapitel 18 der Reihe nach ab und lass nach jedem Meilenstein die Tests
> laufen. Die UI-Sprache ist **Deutsch**.

---

## Inhalt

1. Produkt in einem Absatz
2. Leitprinzipien (nicht verhandelbar)
3. Technologie für Windows
4. Projektstruktur
5. Architektur und Threading
6. Text-Pipeline (Laden großer CSV-Dateien)
7. Zahlen und Datumswerte erkennen
8. Tabellenmodell (Bearbeiten ohne die Quelle anzufassen)
9. Pipeline: Sortieren, Filtern, Suchen
10. Schreiben: CSV, TSV, XLSX, ODS, ZIP
11. Tabellenkalkulationen und XML lesen
12. Fachfunktionen im Kern (Statistik, Teilen/Zusammenführen, Duplikate, Vergleich, Profil, IDs, Anonymisieren)
13. GREL – die Ausdruckssprache
14. App-Schicht: Dokument, Fenster, Raster, Dialoge
15. KI-Anweisung unter Windows
16. Begriffe, Texte, Tastenkürzel (Windows-Deutsch)
17. Tests und Testdaten
18. Bau-Reihenfolge (Meilensteine mit Abnahme)
19. Fallstricke und gelernte Lektionen
20. Anhang: Konstanten, Farben, Fehlermeldungen

---

## 1. Produkt in einem Absatz

**csv|and|me** ist ein schneller Betrachter und Editor für Tabellendateien, optimiert für **sehr große
CSV-Dateien** (Referenz: 10 Mio. Zeilen / 830 MB, vollständig indiziert in 1–2 s auf einem Apple-M-Rechner).
Er öffnet CSV/TSV/TXT (beliebiges Trennzeichen oder feste Breite), XLSX, ODS und XML (generisch und
Excel-2003-XML) und speichert CSV, „CSV (Excel, deutsch)“, TSV, XLSX und ODS. Zeichensatz, Trennzeichen,
Texttrenner, feste Breite, Kopfzeile und Zahlenformat (1.234,56 vs. 1,234.56) werden automatisch erkannt;
die Datei ist sofort sichtbar. Dazu kommen: Sortieren (umlautrichtig), AutoFilter wie in LibreOffice,
Suchen & Ersetzen (auch Regex), Bearbeiten mit unbegrenztem Widerrufen, Zeilen/Spalten einfügen, löschen,
ausblenden, Spalten teilen/zusammenführen, Spaltenprofil mit Auffälligkeiten, Duplikatsuche (genau,
unscharf, phonetisch), Dateivergleich, Pseudonymisierung mit Schlüsseldatei, Spaltenumwandlung mit
**GREL** (OpenRefine-Ausdruckssprache, 75 Funktionen) und eine **KI-Anweisung**, die lokal läuft.

Zielgruppe: Menschen, die mit Exporten aus Webanalyse, CRM, Verwaltung arbeiten – oft deutsche
Excel-Dateien, Windows-1252, Semikolon, Dezimalkomma, personenbezogene Daten.

---

## 2. Leitprinzipien (nicht verhandelbar)

1. **Sofort sichtbar, egal wie groß.** Das Fenster erscheint nach dem Indizieren der ersten 5.000
   Datensätze; der Rest wird im Hintergrund indiziert. Nie die ganze Datei als `string` laden, nie pro
   Zelle Objekte für alle Zeilen anlegen.
2. **Die Quelle wird nie verändert.** Bearbeitungen liegen als Overlay über der (gemappten) Datei.
   Unveränderte Zeilen werden beim Speichern **byte-genau** übernommen, wenn Trenner/Texttrenner gleich
   bleiben.
3. **Alles, was lange dauert, läuft im Hintergrund und ist abbrechbar.** Hintergrundarbeit bekommt
   unveränderliche Schnappschüsse, nie das veränderliche Modell.
4. **Jede Datenänderung ist widerrufbar.** Mehrteilige Aktionen sind **ein** Widerrufen-Schritt.
   Sortieren ist eine Datenänderung (bestimmt die gespeicherte Reihenfolge), Filtern/Suchen nicht.
5. **Keine externen Bibliotheken.** Nur die .NET-Klassenbibliothek (BCL) und Windows-APIs. Testframework
   ist die einzige NuGet-Abhängigkeit (nur im Testprojekt).
6. **Datenschutz.** Keine Netzwerkzugriffe (Ausnahme: optionale lokale KI über `localhost`, Kap. 15).
   Temporäre Exporte werden nach 1 h gelöscht. Werte werden verbatim gespeichert (keine
   „Formel-Injection-Entschärfung“ – das steht in der Hilfe, nicht im Code).
7. **Deutsche UI**, deutsche Fehlermeldungen, deutsches Zahlenformat in der Anzeige.
8. **Logik in einer UI-freien Bibliothek** (`CsvAndMe.Core`), vollständig unit-getestet.

---

## 3. Technologie für Windows

| Thema | Empfehlung | Begründung |
|---|---|---|
| Sprache/Runtime | **C# 13+, .NET 10 (LTS)** | aktuelle LTS, `Span<T>`, `SearchValues`, `MemoryMappedFile`, `Parallel.For` |
| UI | **WPF** mit eigenem, selbst gezeichnetem Raster-Control | WPF ist stabil, gut für Custom-Drawing; `DataGrid` schafft keine Millionen Zeilen flüssig |
| Theme | WPF-Fluent-Theme mit `ThemeMode="System"` (hell/dunkel folgt Windows) | ab .NET 9 enthalten (ggf. Warnung WPF0001 unterdrücken) |
| ZIP | `System.IO.Compression` (BCL) **plus eigene Plausibilitätsprüfungen** (Kap. 10.6) | BCL ist keine externe Abhängigkeit |
| XML | `System.Xml.XmlReader` (SAX-artig, streamend) | entspricht `XMLParser` |
| Codepages | `System.Text.Encoding.CodePages` (Teil von .NET), `Encoding.RegisterProvider(CodePagesEncodingProvider.Instance)` beim Start | Windows-1252, ISO-8859-15, DOS 850, Mac Roman |
| Hashes | `System.Security.Cryptography.MD5/SHA1` | GREL `md5`, `sha1` |
| Tests | xUnit oder MSTest | |
| Ziel-OS | Windows 10 22H2 und Windows 11, x64 und ARM64 | |
| Auslieferung | `dotnet publish -r win-x64 --self-contained -p:PublishSingleFile=true` (dazu ARM64); MSIX optional später | |
| Unsafe | `AllowUnsafeBlocks=true` in Core | Zeigerschleifen über gemappten Speicher |

**[Entscheidung] UI-Framework:** WPF wird empfohlen. WinUI 3 wäre moderner, braucht aber das Windows
App SDK (NuGet) und hat ein schwächeres Custom-Drawing-Modell. Avalonia wäre plattformübergreifend, ist
aber eine externe Bibliothek.

### 3.1 Begriffs-Mapping macOS → Windows

| macOS (Original) | Windows (Nachbau) |
|---|---|
| `NSDocument` (Lesen/Schreiben/Dirty/Autosave) | eigene Klasse `CsvDocument` (Kap. 14.2) |
| `NSUndoManager` | eigener `UndoManager` mit Gruppen und Aktionsnamen (Kap. 14.3) |
| `NSTableView` + `NSRulerView` | eigenes `GridControl` (Kap. 14.5) |
| SwiftUI-Inspektor rechts | einklappbares Seitenpanel rechts |
| `NSPopover` (AutoFilter) | WPF `Popup` (StaysOpen=false), unter dem Spaltenkopf verankert |
| Sheets (modale Dialoge am Fenster) | modale `Window`s mit Owner = Dokumentfenster |
| `UserDefaults`/`@AppStorage` | `%APPDATA%\CSVandMe\settings.json` |
| Caches-Verzeichnis | `%LOCALAPPDATA%\CSVandMe\Exports\` |
| `clonefile` + `mmap` | `MemoryMappedFile` mit `FileShare.ReadWrite | FileShare.Delete` (Kap. 6.1) |
| Apple Intelligence (FoundationModels) | lokales Modell über Ollama oder Windows AI (Kap. 15) |
| `GCD concurrentPerform` | `Parallel.For` über Blöcke |
| `CancelToken` (eigene Klasse) | `CancellationToken` oder eigene schlanke Klasse mit `volatile bool` |
| Menü „Ablage“, „Darstellung“, ⌘-Kürzel | „Datei“, „Ansicht“, Strg-Kürzel (Kap. 16) |

---

## 4. Projektstruktur

```
CsvAndMe.sln
├─ src/
│  ├─ CsvAndMe.Core/            Klassenbibliothek, keine WPF-Referenz, AllowUnsafeBlocks
│  │  ├─ Load/       MappedFile, InputKind, TextSource, WorkbookSource, Converter
│  │  ├─ Text/       TextEncoding, TextBuffer, Dialect, RecordIndexer, RowParser,
│  │  │              DialectSniffer, NumberParser, DateParser
│  │  ├─ Model/      RowProvider(s), SourceTable, TableModel, TableSnapshot, CellReader,
│  │  │              Pipeline, ColumnTyper, FilterMatcher, RawSearch, TextMatcher,
│  │  │              SelectionStats, ColumnSplitter/ColumnMerge, Duplicates, TableDiff,
│  │  │              ColumnProfiler, Pseudonyms, ColumnTransformer, AnonymizeStyle
│  │  ├─ Spreadsheet/ XlsxWorkbook, OdsWorkbook, XmlWorkbook
│  │  ├─ Write/      OutputFormat, OutputSink, CsvWriter, XlsxWriter, OdsWriter, TableWriter
│  │  ├─ Zip/        SafeZipReader (Prüfungen), Zip-Schreiben
│  │  └─ Grel/       GrelParser, GrelEvaluator, GrelLibrary, TextKeys
│  ├─ CsvAndMe.App/             WPF-Anwendung (WinExe)
│  │  ├─ App/        App.xaml, Einstieg, Einzelinstanz, Menü, Einstellungen
│  │  ├─ Document/   CsvDocument, UndoManager, DocumentState, SaveOptionsDialog
│  │  ├─ Grid/       GridControl, GridSelection, Header, RowHeader, Zellzeichnung
│  │  ├─ Views/      Inspector, StatusBar, FindBar, FilterPopup, Dialoge (Kap. 14.8)
│  │  ├─ AI/         IColumnPlanner, Provider (Kap. 15)
│  │  ├─ Help/       Hilfefenster und Inhalte
│  │  └─ Theme/      Farben, Schriften
│  └─ CsvAndMe.Cli/             Konsolen-EXE für Konvertierung/Benchmark (Kap. 14.12)
└─ tests/
   └─ CsvAndMe.Core.Tests/      inkl. Fixtures/ (Kap. 17)
```

Namensregel: Produktname im UI **„csv|and|me“**, technischer Name (EXE, Ordner, AppUserModelID)
**`CSVandMe`** ohne Sonderzeichen. AppUserModelID/Identity: `Pluralog.CSVandMe` (stabil halten).

---

## 5. Architektur und Threading

```
 Datei ──► MappedFile ──► TextBuffer (UTF-8) ──► RecordIndexer ──► CsvRowProvider ─┐
 XLSX/ODS/XML ──► Workbook ──► string[][] ──────────────────────► ArrayRowProvider ─┤
                                                                                   ▼
                                                                  SourceTable (ab Zeile, Kopfzeile)
                                                                                   ▼
             Edits/Spalten/Zeilenzustand ──────────────────────────► TableModel (nur UI-Thread)
                                                                     │  pipelineInput(), snapshot(), reader()
                                                                     ▼
                                     Hintergrund: Pipeline, Writer, Profil, Duplikate, GREL, Suche …
```

Regeln:

- `TableModel` ist **nur auf dem UI-Thread** gültig. Hintergrundarbeit bekommt unveränderliche
  Schnappschüsse: `PipelineInput` (für Sortieren/Filtern/Profil/Duplikate/IDs), `TableSnapshot` (zum
  Schreiben, Teilen/Zusammenführen, Vergleich), `CellReader` (Werte in Ansichtskoordinaten: Statistik,
  Suche, GREL, KI).
- Collections in den Schnappschüssen werden beim Erzeugen kopiert oder sind unveränderlich
  (`ImmutableDictionary`/Arrays, die nicht mehr verändert werden). Das Original nutzt Copy-on-Write –
  in C# musst du **explizit kopieren** (z. B. `edits` als `Dictionary` kopieren oder eine persistente
  Struktur verwenden). Bei vielen Edits: kopieren ist O(n) pro Aktion – akzeptabel; alternativ
  `ImmutableDictionary`.
- Jeder Hintergrundlauf bekommt ein Abbruch-Token. Ein neuer Lauf derselben Art bricht den alten ab.
  Ergebnisse werden nur übernommen, wenn (a) das Token noch das aktuelle ist und (b) das Modell noch
  dasselbe Objekt ist (nach Neu-Einlesen gibt es ein neues Modell → altes Ergebnis verwerfen).
- Parallelisierung: Blöcke à **32.768 Zeilen** (`Pipeline.chunk = 1 << 15`), `Parallel.For` über die
  Blöcke, jeder Block schreibt in sein eigenes Teilergebnis, danach sequenziell zusammenführen.
  Abbruch alle 4.096 Zeilen prüfen.
- Die CSV-Datei wird für Hintergrundläufe **ohne Cache** gelesen (`ValueReader`, direkt über den
  Index), damit es kein Lock-Gerangel mit dem Anzeige-Cache gibt.

Statt `CancelToken` kann `CancellationToken` verwendet werden; im Original ist es eine Klasse mit
`IsCancelled`/`Cancel()` (thread-sicher).

---

## 6. Text-Pipeline (Laden großer CSV-Dateien)

### 6.1 MappedFile **[Windows]**

Original: macOS mappt einen APFS-Klon der Datei (sofort, kein Platzbedarf), weil eine gemappte Datei,
die ein anderes Programm kürzt, den Prozess mit SIGBUS beendet. Unter Windows gilt stattdessen:

- Windows erlaubt kein Kürzen einer Datei mit offener Mapping-Sicht (`ERROR_USER_MAPPED_FILE`) → kein
  Absturz, aber andere Programme könnten beim Speichern scheitern.
- Lösung: Datei öffnen mit
  `new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)` und
  `MemoryMappedFile.CreateFromFile(fs, null, 0, MemoryMappedFileAccess.Read, HandleInheritability.None, leaveOpen: false)`.
  Mit `FileShare.Delete` können Excel/Editoren die Datei per „temporär schreiben + umbenennen“ ersetzen;
  unsere Sicht behält die alten Daten (das Dateiobjekt lebt weiter, bis wir es schließen).
- Zeiger: `view.SafeMemoryMappedViewHandle.AcquirePointer(ref byte* p)` (und `ReleasePointer` beim
  Dispose). Länge = Dateigröße (nicht `view.Capacity`, die ist auf Seiten aufgerundet).
- Leere Datei: nicht mappen (Mapping einer 0-Byte-Datei wirft) → leerer Puffer.
- **Eigenes Speichern (Strg+S) über dieselbe Datei:** in eine temporäre Datei **im selben Ordner**
  schreiben (der Writer liest dabei ggf. roh aus dem Mapping), danach `File.Replace(temp, ziel, null)`
  bzw. `File.Move(temp, ziel, overwrite: true)`. Das klappt, weil unser Handle `FileShare.Delete` hat.
  Das Modell zeigt danach weiter auf die alten (identischen) Bytes – genau wie im Original.
  Schlägt das Ersetzen fehl (Netzlaufwerk, FAT): Mapping freigeben, ersetzen, Datei neu laden
  (Edits sind dann gespeichert, also nichts verloren) – dieser Fallback muss getestet werden.
- Netzlaufwerke: Mapping funktioniert, ist aber langsam; kein Sonderfall nötig.

### 6.2 TextEncoding

Unterstützte Zeichensätze (Reihenfolge = Reihenfolge in allen Auswahllisten):

| Kennung | Anzeige (Inspektor) | Kurzname (Statusleiste) | .NET |
|---|---|---|---|
| utf8 | Unicode (UTF-8) | UTF-8 | 65001 |
| utf16LE | Unicode (UTF-16 LE) | UTF-16 | 1200 |
| utf16BE | Unicode (UTF-16 BE) | UTF-16 | 1201 |
| windows1252 | Westeuropäisch (Windows-1252) | Windows-1252 | 1252 |
| isoLatin1 | Westeuropäisch (ISO-8859-1) | ISO-8859-1 | 28591 |
| isoLatin9 | Westeuropäisch (ISO-8859-15) | ISO-8859-15 | 28605 |
| macRoman | Westeuropäisch (Mac Roman) | Mac Roman | 10000 |
| dos850 | Westeuropäisch (DOS 850) | DOS 850 | 850 |

BOM beim Schreiben: UTF-8 `EF BB BF`, UTF-16LE `FF FE`, UTF-16BE `FE FF`, sonst keine
(`supportsBOM` nur für diese drei).

### 6.3 TextBuffer

Intern ist **alles UTF-8**, mit stabilem Zeiger, `start` (erstes Byte nach BOM) und `end`.

- **UTF-8:** Kein Kopieren. Puffer = Mapping; wenn die ersten 3 Bytes die BOM sind, `start = 3`.
- **UTF-16 LE/BE:** Einmal komplett nach UTF-8 umkodieren (eigene Schleife, BOM überspringen,
  Surrogatpaare zusammensetzen, ungepaarte Surrogate → U+FFFD; ungerade letzte Byte ignorieren). In
  1-MB-Blöcken in einen nativen Puffer schreiben.
- **Einbyte-Zeichensätze:** Tabelle `byte → UTF-8-Bytefolge` einmal über die .NET-Encoding ableiten
  (undefinierte Bytes → U+FFFD), dann linear übersetzen (Bytes < 0x80 direkt).
- `String(from, to)`: UTF-8 fehlertolerant dekodieren (`Encoding.UTF8.GetString(byte*, len)` ersetzt
  ungültige Sequenzen durch U+FFFD – gewünscht).
- Separatoren und Texttrenner müssen ASCII sein; alles danach arbeitet auf Bytes.

Wird im Inspektor der Zeichensatz geändert, wird der Puffer aus den Rohbytes neu erzeugt.

### 6.4 Dialect – alle Import- und Schreiboptionen

Ein Wertobjekt (record struct/class mit Wertgleichheit) mit diesen Feldern und Vorgaben:

| Feld | Typ | Vorgabe | Bedeutung |
|---|---|---|---|
| Encoding | TextEncoding | utf8 | |
| HasBOM | bool | false | beim Schreiben BOM voranstellen |
| Mode | separated / fixedWidth | separated | |
| Tab, Comma, Semicolon, Space | bool | Comma = true, Rest false | Trennzeichen |
| Other | string | "" | weitere Trennzeichen (nur ASCII-Zeichen zählen) |
| MergeDelimiters | bool | false | mehrere Trenner hintereinander = einer |
| TrimSpaces | bool | false | Felder trimmen |
| Quote | `"` / `'` / keiner | `"` | Texttrenner |
| FixedBreaks | int[] | [] | Spaltengrenzen (Zeichenpositionen) bei fester Breite |
| FromRow | int | 1 | „Ab Zeile“ (1-basiert wie LibreOffice) |
| HasHeader | bool | true | erste (verwendete) Zeile ist Kopfzeile |
| LocaleIdentifier | string | "de_DE" | Zahlen-/Datumsformat |
| QuotedAsText | bool | false | Felder in Anführung gelten nicht als Zahl (Statistik) |
| DetectSpecialNumbers | bool | true | Datum/Zeit erkennen (Spaltentyp) |
| DetectScientific | bool | true | „1,5e3“ als Zahl |
| LineEnding | lf / crlf / cr | lf | beim Schreiben |

Abgeleitet:

- `SeparatorBytes`: in dieser Reihenfolge Tab(0x09), Komma(0x2C), Semikolon(0x3B), Leerzeichen(0x20),
  dann jedes ASCII-Byte aus `Other`, das noch nicht enthalten ist.
- `PrimarySeparator` = erstes aus `SeparatorBytes`, sonst Komma (zum Schreiben).
- `SeparatorTable`: `bool[256]`.
- `SeparatorName`: „Feste Breite“; sonst Namen mit „+“ verbunden: „Tab“, „Komma“, „Semikolon“,
  „Leerzeichen“, sonst `„x“`; leer → „ohne Trennzeichen“.
- `Summary` (Statusleiste): `"<Kurzname Encoding> · <SeparatorName>[ · Kopfzeile][ · ab Zeile N]"`,
  z. B. „UTF-16 · Tab · Kopfzeile“.
- `NeedsReindex(other)`: Encoding, Mode, Quote oder SeparatorBytes verschieden.
- Zeilenende-Anzeigenamen: „LF (macOS/Unix)“, „CRLF (Windows)“, „CR (klassisch)“.

Vorlagen:

- `Csv` = Vorgabe.
- `ExcelGerman` = Semikolon statt Komma, HasBOM = true, LineEnding = crlf, Locale de_DE, UTF-8.
  (Öffnet per Doppelklick sauber in einem deutschen Excel.)
- `Tsv` = nur Tab.

### 6.5 RecordIndexer – ein Byte-Durchlauf

Ergebnis `RecordIndex { long[] Starts; int MaxFields; bool IsComplete }`. `Starts` hat **einen Eintrag
mehr** als Datensätze (Ende des letzten); das Zeilenende gehört zum Datensatz. `Count = Starts.Length - 1`.

Algorithmus (exakt so, er bestimmt das Verhalten bei kaputten Dateien):

```
starts = [buffer.start]
fixed  = mode == fixedWidth
q      = fixed ? -1 : quoteByte (oder -1)
maxFields = fixed ? fixedBreaks.Count + 1 : 1
fields = 1; atFieldStart = true; inQuotes = false
i = buffer.start
while i < end:
  b = p[i]
  if inQuotes:
     if b == q:
        if i+1 < end && p[i+1] == q: i += 2; continue      // "" = maskiertes Anführungszeichen
        inQuotes = false
     i++; continue
  if b == '\n' or b == '\r':
     if b == '\r' && i+1 < end && p[i+1] == '\n': i++
     i++
     starts.Add(i)
     maxFields = max(maxFields, fields); fields = 1; atFieldStart = true
     if starts.Count > limit: break                        // Schnellindex (limit = 5000)
     alle 16 MB: Abbruch prüfen (break), Fortschritt melden
     continue
  if !fixed && sepTable[b]: fields++; atFieldStart = true
  else if atFieldStart && b == q: inQuotes = true; atFieldStart = false
  else if b != ' ': atFieldStart = false
  i++
complete = i >= end
if complete && starts.Last < end: starts.Add(end); maxFields = max(maxFields, fields)
if buffer leer: maxFields = 0
```

Wichtig: **Anführungszeichen öffnen nur am Feldanfang** (Leerzeichen davor erlaubt) – wie Excel und
LibreOffice. `5" Monitor` mitten im Feld bricht nichts.

**[Windows] Performance:** Die Schleife ist der Kern des Ladens. Nutze außerhalb von Anführungszeichen
`span.IndexOfAny(SearchValues<byte>)` über `\n`, `\r`, Trenner und Quote, um Läufe normaler Bytes zu
überspringen (`atFieldStart` muss dabei korrekt auf `false` gesetzt werden, sobald ein Nicht-Leerzeichen
übersprungen wurde). Ziel: 830 MB in ≤ 2–3 s.

### 6.6 RowParser – Felder eines Datensatzes

Eingabe: Byte-Bereich `[start, end)` eines Datensatzes. Zuerst Zeilenende abschneiden (alle `\r`/`\n`
am Ende entfernen). Feste Breite → Kap. 6.6.1.

Ein Feld ab Position `i` lesen (`NextField`), ohne Allokation, als „Span“:

```
k = i
while k < e && p[k] == ' ' && !sep[' ']: k++          // Leerzeichen vor öffnendem Quote tolerieren
if k < e && p[k] == q:
   j = k+1; span.start = j; quoted = true; escaped = false; closed = false
   while j < e:
      if p[j] == q:
         if j+1 < e && p[j+1] == q: escaped = true; j += 2; continue
         closed = true; break
      j++
   span.end = j
   if closed: j++
   span.tailStart = j                                   // Text nach dem schließenden Quote
   while j < e && !sep[p[j]]: j++
   span.tailEnd = j
else:
   j = i; while j < e && !sep[p[j]]: j++
   span = [i, j), tail leer, quoted = false
if j >= e: return null (letztes Feld)
j++                                                     // Trenner
if merge: while j < e && sep[p[j]]: j++; if j >= e: return null
return j
```

Dekodieren: bei `escaped` die `""`-Paare zu `"` zusammenziehen, sonst direkt UTF-8 dekodieren; dann
Tail anhängen (z. B. `"abc"def` → `abcdef`); bei `TrimSpaces` an beiden Enden Leerzeichen/Tabs
entfernen (nicht Zeilenumbrüche).

Zwei Einstiege:

- `Parse(start, end, out bool[] quoted)` → alle Felder (+ welche in Anführung standen).
- `Field(start, end, column)` → **nur ein Feld** dekodieren, die anderen nur überspringen. Das ist der
  Pfad für Sortier-/Filterschlüssel über Millionen Zeilen. **Keine Closures/Lambdas pro Feld** in dieser
  Schleife (im Original war das 5× langsamer). Fehlt die Spalte → `""`.

#### 6.6.1 Feste Breite

Zeile als Zeichenkette (Zeichen = Unicode-Zeichen, nicht Bytes), Grenzen sortiert plus „unendlich“;
jedes Stück `[prev, b)` (geclampt auf Zeilenlänge) wird getrimmt. Ergibt `FixedBreaks.Count + 1` Felder.

Test: `fixed.txt` → Grenzen `[10, 20]`, Zeile 2 = `["Bert", "Hamburg", "345"]`, Zeile 3 Spalte 2 = „Köln“.

### 6.7 DialectSniffer – automatische Erkennung

Liest die ersten **64 KB** (`sampleSize = 65536`).

**Zeichensatz** (`DetectEncoding(sample, isTruncated, fallback)`):

1. BOM `EF BB BF` → UTF-8 mit BOM; `FF FE` → UTF-16LE mit BOM; `FE FF` → UTF-16BE mit BOM.
2. Ab 4 Bytes: über die ersten `min(len, 4096)` Bytes (gerade Anzahl) Nullbytes an geraden (`evenZero`)
   und ungeraden (`oddZero`) Positionen zählen, `pairs = m/2`.
   `oddZero > pairs/3 && evenZero < pairs/20` → UTF-16LE ohne BOM;
   `evenZero > pairs/3 && oddZero < pairs/20` → UTF-16BE ohne BOM. (Matomo-Exporte!)
3. UTF-8 validieren. Ist die Probe abgeschnitten (Datei > 64 KB), zuerst bis zu 3 Fortsetzungsbytes
   (`10xxxxxx`) am Ende und dann ein evtl. Startbyte (≥ 0xC0) entfernen. Gültig → UTF-8.
4. Sonst der Fallback aus den Einstellungen (Vorgabe Windows-1252; ist der Fallback UTF-8/16 → 1252).

**Zeilenende:** erstes `\n` → LF; erstes `\r` → CRLF, wenn der Text irgendwo `\r\n` enthält, sonst CR.
Kein Umbruch → LF.

**Struktur** (`SniffStructure(text, ref dialect)`; auch für eingefügten Text nutzbar):

1. `SampleLines(text, max: 200)`: Zeichenweise; jedes `"` schaltet „in Anführung“ um; außerhalb trennen
   `\n`, `\r\n` (als **ein** Umbruch), `\r`. Bei 200 Zeilen stoppen. Die letzte, evtl. abgeschnittene
   Zeile wird nur übernommen, wenn bisher weniger als 2 Zeilen gefunden wurden. Leere/nur-Leerzeichen-
   Zeilen am Ende entfernen.
2. Texttrenner: `dq` = Anzahl aller `"` im Text; `sq` = Anzahl `'`, die direkt neben `,`, `;`, Tab oder
   Zeilenrand stehen. `'` wenn `sq > 4 && sq > dq * 2`, sonst `"`.
3. Trennzeichen-Kandidaten **in dieser Reihenfolge**: Tab, `;`, `,`, `|`, `:`. Für jeden: Feldanzahl je
   Zeile (`FieldCount` mit derselben Quote-Regel: Quote öffnet nur am Feldanfang, Leerzeichen am
   Feldanfang ignorieren), Modus (häufigster Wert; bei Gleichstand der größere Wert) und dessen
   Häufigkeit. Nur wenn Modus > 1: `consistency = freq / Zeilen`,
   `score = consistency * 100 + min(modus, 50) * 0.1`. Akzeptiert, wenn `consistency >= 0.5` und
   `score` **strikt größer** als der bisher beste (früherer Kandidat gewinnt Gleichstände).
4. Alle Trenner zurücksetzen (`Tab/Comma/Semicolon/Space = false`, `Other = ""`, `Merge = false`), dann:
   - Bester gefunden → `Mode = separated`, entsprechendes Flag (bei `|` oder `:` → `Other`).
   - Sonst **feste Breite**, wenn `FixedWidthBreaks(lines)` etwas liefert (siehe unten).
   - Sonst, wenn eine Zeile ein Leerzeichen enthält und es > 1 Zeile gibt: Wortanzahl je Zeile (an
     Leerzeichen, leere Teile ignorieren); Modus > 1 und Anteil ≥ 0.8 → `Space = true,
     MergeDelimiters = true`; sonst Komma.
   - Sonst Komma.
5. `FixedWidthBreaks`: nicht-leere Zeilen als Zeichenarrays; braucht ≥ 3 Zeilen und Breite > 2. Für
   jede Spalte `col` in `1..<breite`: ok, wenn **keine** Zeile an `col-1` **und** `col` beide
   Nicht-Leerzeichen hat (fehlende Zeichen gelten als Leerzeichen); `starts` = Zeilen mit Leerzeichen
   an `col-1` und Nicht-Leerzeichen an `col`. Grenze, wenn ok und `starts >= zeilen / 2` (Ganzzahldivision).
6. Die ersten 50 Zeilen mit dem gefundenen Dialekt parsen →
   `HasHeader = DetectHeader(rows)`; `DetectLocale(rows, separatorIsComma)` setzt die Locale, falls eindeutig.

**DetectHeader(rows, dialect)** (öffentlich, auch für XLSX/ODS genutzt):

- Weniger als 2 Zeilen → false.
- Erste Zeile: mindestens `max(1, (anzahl*3)/4)` nicht-leere (getrimmte) Felder, sonst false.
- Enthält ein Feld der ersten Zeile eine Zahl (`NumberParser`) oder ein Datum (`DateParser`) → false.
- Doppelte nicht-leere Werte in der ersten Zeile → false.
- Gibt es eine Spalte, in der unter der ersten Zeile **mehr als die Hälfte** der nicht-leeren Werte Zahl
  oder Datum sind → true.
- Sonst (nur Textspalten): false, wenn ein Titel in seiner Spalte weiter unten wieder vorkommt; sonst true.

Tests: `[["a","b"],["1","2"]]` → true; `[["1","2"],["3","4"]]` → false; `[["x","y"],["x","z"]]` → false.

**DetectLocale(rows, separatorIsComma)** – Dezimalkomma vs. -punkt anhand **eindeutiger** Muster
(Kopfzeile überspringen; Werte vorher an den Rändern von Leerzeichen, `€`, `$`, `%`, NBSP befreien):

```
de: ^-?\d{1,3}(\.\d{3})+,\d+$ | ^-?\d{1,3}(\.\d{3}){2,}$ | ^-?\d+,(\d{1,2}|\d{4,})$ | ^-?(\d{4,}|0),\d{3}$
en: ^-?\d{1,3}(,\d{3})+\.\d+$ | ^-?\d{1,3}(,\d{3}){2,}$ | ^-?\d+\.(\d{1,2}|\d{4,})$ | ^-?(\d{4,}|0)\.\d{3}$
```

`de` wird nur gezählt, wenn das Trennzeichen **nicht** Komma ist; `en` immer. Mehr de → „de_DE“, mehr
en → „en_US“, Gleichstand → unverändert (Vorgabe = Systemlocale, normalisiert auf `sprache_REGION`).
„18.992“ oder „1,234“ (eine Dreiergruppe) sind mehrdeutig und zählen bewusst nicht – sonst kippt eine
deutsche Datei mit Tausenderpunkten nach en_US.

Test: Tab-Datei mit `1.118.604,18`, `18.992`, `58,90 €` … → Tab + de_DE. `"a\tb\tc\nx\t1,234\t1,234,567\ny\t2,345\t12.5\nz\t3,456\t$7.25\n"` (Vorgabe de_DE) → en_US.

### 6.8 RowProvider und SourceTable

`IRowProvider`: `RecordCount`, `ColumnCount`, `Fields(record)`, `Field(record, col)`, `IsQuoted(record, col)`.

**CsvRowProvider** (Buffer, Dialect, Index):

- Index austauschbar (`ReplaceIndex`, unter Lock, leert die Caches).
- `ColumnCount = max(1, index.MaxFields)`.
- Zeilen-Cache in **zwei Generationen à 4.096 Zeilen**: Ist `cache` voll, wird er zu `older` und ein
  neuer, leerer `cache` beginnt; ein Treffer in `older` wird nach `cache` übernommen. So bleiben beim
  Scrollen die gerade sichtbaren Zeilen erhalten (vollständiges Leeren ließ sie verschwinden).
- `Field(r, c)`: Cache-Treffer → Feld daraus; sonst nur dieses Feld parsen (nicht cachen).
- `FieldUncached(starts, r, c)` für Hintergrundläufe.

**ArrayRowProvider**: vollständig geladene Zeilen (`string[][]`), `ColumnCount = max(1, längste Zeile)`,
fehlende Felder `""`, `IsQuoted` immer false.

**SourceTable** (Provider, FromRow, HasHeader):

- `FirstRecord = max(0, FromRow - 1)`; `DataStart = FirstRecord + (HasHeader ? 1 : 0)`.
- `RowCount = max(0, RecordCount - DataStart)`.
- `ColumnCount = max(provider.ColumnCount, headers.Length, 1)`.
- `Headers` = Felder des `FirstRecord`, wenn Kopfzeile.
- Datenzeile `r` ↔ Datensatz `DataStart + r`.
- `ColumnLetter(i)`: A … Z, AA, AB … (wie Tabellenkalkulationen; 0 → „A“, 26 → „AA“).

Zeilen oberhalb von „Ab Zeile“ werden – wie in LibreOffice – **nicht mitgespeichert**.

### 6.9 Laden (InputKind, TextSource, WorkbookSource, Converter)

`InputKind.Detect(path)`: Endung `xlsx`/`xlsm` → xlsx, `ods` → ods, `xml` → xml,
`csv`/`tsv`/`tab`/`txt` → text. Sonst die ersten 4 KB lesen: ZIP-Signatur `50 4B 03 04` → „ods“, wenn
der Kopf `opendocument` enthält, sonst xlsx; beginnt der (getrimmte) Anfang mit `<?xml` → xml; sonst
text. Nur **text** wird beim Speichern überschrieben (`IsOverwritable`).

`TextSource(path, fallbackEncoding)`: Mapping, `Sniffed = DialectSniffer.Sniff(raw, fallback)`, Puffer
für die erkannte Kodierung. `Provider(dialect, quickLimit)`: Puffer bei anderem Encoding neu bauen,
dann indizieren (mit Limit 5.000 für die Sofortanzeige). `CompleteIndex(provider, cancel, progress)`
indiziert vollständig.

`WorkbookSource(path, kind)`: XLSX/ODS/XML-Arbeitsmappe; `SheetNames`; `Rows(sheet, numberParser)`
mit Cache pro Blatt, Cache verwerfen, wenn sich der Dezimaltrenner ändert;
`FirstNonEmptySheet()`; `Dialect(sheet, base)`: `HasHeader = DetectHeader(erste 50 Zeilen)`, bei
generischem XML immer `true` (erste Zeile = Spaltennamen).

`Converter.Load(path, sheet?)` → `(SourceTable, Dialect)` synchron (Tests, CLI, Vergleich,
Schlüsseldatei). Für Arbeitsmappen: Basis-Dialekt mit Systemlocale.
`Converter.Convert(in, out, format?)`: Laden, `TableModel`, schreiben im Format nach Endung
(`csv`/`txt` → csv, `tsv`/`tab` → tsv, `xlsx`, `ods`) bzw. explizit, mit `format.DialectBasedOn(src)`.

---

## 7. Zahlen und Datumswerte erkennen

### 7.1 NumberParser (locale-bewusst, tolerant)

`decimal` = `,` wenn die Locale ein Dezimalkomma hat, sonst `.`; `grouping` = das jeweils andere.
`allowExponent = Dialect.DetectScientific`.

Parse auf UTF-8-Bytes (allokationsfrei):

1. Ränder abschneiden: vorne Leerzeichen, Tab, `$`, NBSP (`C2 A0`), `€` (`E2 82 AC`);
   hinten Leerzeichen, Tab, `%`, `$`, NBSP, `€`. Leer oder > 60 Bytes → keine Zahl.
2. Optional `+`/`-`.
3. Ziffern sammeln. `groupRun` = Ziffern seit dem letzten Gruppentrenner (−1 = keiner).
   - Dezimaltrenner (nur einmal): wenn `groupRun >= 0 && groupRun != 3` → keine Zahl; wenn noch keine
     Ziffer und das nächste Zeichen keine Ziffer ist → keine Zahl. Danach `groupRun = -1`.
   - Gruppentrenner (nur vor dem Dezimaltrenner und nach mind. einer Ziffer): vorherige Gruppe muss 3
     Ziffern haben (falls es eine gab); `groupings++`, `groupRun = 0`.
   - `e`/`E` (wenn erlaubt, nach Ziffern): Gruppe vorher prüfen, optional Vorzeichen, mind. eine Ziffer,
     danach muss der Text zu Ende sein.
   - Jedes andere Zeichen → keine Zahl.
4. Keine Ziffer → keine Zahl.
5. **Toleranz:** Endet die Zahl mit einer Gruppe ≠ 3 Ziffern, ist das nur erlaubt, wenn der
   Gruppentrenner `.` ist, es genau **eine** Gruppierung gab, kein Dezimaltrenner und kein Exponent →
   dann war der Punkt doch ein Dezimalpunkt (`0.5`, `12.75` aus Webanalyse in deutscher Locale).
   Sonst keine Zahl.
6. Mit `.` als Dezimalpunkt an `strtod`/`double.Parse(Invariant)` übergeben.

Tests (de_DE): `1.234,56`→1234.56, `1.234.567`→1234567, `0.5`→0.5, `-3`, `45%`→45, `1,5e3`→1500,
`12 €`→12, `abc`/`1.2.3`/`""` → keine Zahl. en_US: `1,234.56`→1234.56, `1,5` → keine Zahl.

**Format(double)** (Anzeige von Zahlen aus XLSX/ODS, GREL-Ausgabe): NaN → `""`; ganzzahlig und
|v| < 1e15 → als `long`; sonst wie C `%.15g` (15 signifikante Stellen; **[Windows]** `ToString("G15",
Invariant)` liefert `E+20` – auf `e+20` umbauen), bei Nicht-Exponent nachfolgende Nullen und einen
nackten Punkt entfernen; Dezimaltrenner der Locale einsetzen. Tests: de `1234.5`→„1234,5“,
de `0.1+0.2`→„0,3“, en `3`→„3“. (Keine Tausendertrenner!)

### 7.2 DateParser

`dayFirst = !locale.StartsWith("en_US")`. Rückgabe: **Sekunden seit 1970, UTC-naiv** (double).

Zerlegt in Zahlen und Trenner; erlaubte Trenner `.`, `-`, `/`, `:`, Leerzeichen, `T`; jede Zahl max. 4
Ziffern; max. 7 Teile; anderes Zeichen → kein Datum; Leerzeichen ohne vorherige Zahl werden übersprungen.

- Nur 2 Zahlen mit `:` → Uhrzeit hh:mm (h < 24, m < 60) → Sekunden.
- Mindestens 3 Zahlen:
  - Erste hat 4 Stellen und Trenner `-`, `/` oder `.` → Jahr-Monat-Tag.
  - Sonst, wenn die dritte 4 oder 2 Stellen hat: Trenner `:` → hh:mm:ss (Grenzen prüfen) → Sekunden;
    Trenner `/` und nicht dayFirst → Monat/Tag/Jahr; sonst Tag.Monat.Jahr. 2-stelliges Jahr: < 50 →
    20xx, sonst 19xx.
  - Sonst kein Datum.
- Prüfen: Monat 1–12, Tag 1–31, Jahr ≥ 1. Tage seit 1970 nach Howard Hinnant (`days_from_civil`).
- Ab 5 Zahlen: Stunde, Minute, (Sekunde) addieren (h < 24, m < 60, s < 61).

Tests: `12.03.2024` gültig; `01.02.2024 < 02.01.2025`; `2024-03-12 == 12.03.2024`; `31.13.2024` und
`hallo` → kein Datum.

---

## 8. Tabellenmodell

### 8.1 Koordinaten

- **Quellkoordinaten**: Datenzeile `r` (ohne Kopfzeile, 0-basiert) und Quellspalte `c`. Alle
  Bearbeitungen, Filter, Sortierschlüssel und Schnappschüsse benutzen Quellkoordinaten.
- **Ansichtskoordinaten**: Zeile in der aktuell sortierten/gefilterten Ansicht, Spalte in der
  aktuellen sichtbaren Spaltenreihenfolge. Nur UI und `CellReader`.
- `CellKey(row: int, col: int)` (im Original zwei Int32) als Dictionary-Schlüssel.

### 8.2 Zustand von `TableModel`

| Feld | Bedeutung |
|---|---|
| `Source` | `SourceTable` (unveränderlich) |
| `Dialect` | Dialekt, mit dem gelesen wurde |
| `ColumnOrder` | alle Quellspalten in Speicherreihenfolge, **inkl. ausgeblendeter** |
| `HiddenColumns` | nur Ansicht; nicht widerrufbar, macht das Dokument nicht „geändert“ |
| `Columns` | sichtbare Spalten = `ColumnOrder` ohne `HiddenColumns` |
| `Edits` | `CellKey → string` (Overlay über der Quelle) |
| `HeaderEdits` | `Quellspalte → Titel` |
| `Rows` (`RowState`) | `Deleted` (IndexSet), `Order` (int[]? Sortierreihenfolge, ohne Gelöschte), `Visible` (int[]? gefilterte Sicht), `Added` (Anzahl angehängter Zeilen), `Manual` (int[]? Grundreihenfolge nach Einfügen mitten in der Tabelle) |
| `SortKeys` | Liste `(Spalte, aufsteigend)` |
| `Filters` | `Quellspalte → ColumnFilter` |
| `Search` | `SearchSpec?` („nur Trefferzeilen“) |
| `RowSubset`, `RowSubsetTitle` | nur diese Quellzeilen zeigen (Profil, Vergleich, Auswahl) + Erklärung für die Statusleiste |

`RowState` wird für Widerrufen **als Ganzes** gesichert (im Original Copy-on-Write; in C# beim Sichern
die Arrays nicht mehr verändern – neue Arrays erzeugen statt in-place zu ändern).

### 8.3 Lesen

- `DataRowCount = Source.RowCount + Rows.Added` (neue Zeilen haben Quellindizes ab `Source.RowCount`).
  **Überall `DataRowCount` bzw. `PipelineInput.RowCount` verwenden, nie `Source.RowCount`**.
- `RowCount` (Ansicht) = `Visible?.Length ?? Order?.Length ?? DataRowCount - Deleted.Count`.
- `TotalRowCount` = `Order?.Length ?? DataRowCount - Deleted.Count`.
- `SourceRow(viewRow)` = `Visible[v]` bzw. `Order[v]` bzw. `v`.
- `SourceValue(r, c)` = `Edits[(r,c)]` sonst `Source.Field(r, c)`; Zeilen/Spalten jenseits der Quelle
  liefern `""` (neue Zeilen, reservierte Spalten).
- `Title(forSource c)` = HeaderEdit, sonst nicht-leerer Kopfzeilenwert, sonst Spaltenbuchstabe.
- `HeaderTitles` = Titel aller `ColumnOrder`-Spalten, nur wenn die Quelle eine Kopfzeile hat.
- `IsEdited(view)`; `Number(view, parser)` beachtet `QuotedAsText` (Feld in Anführung → keine Zahl).
- `AllRowsInOrder` = `Order ?? identity(DataRowCount ohne Gelöschte)` (alle, auch weggefilterte).
- `HasStructuralChanges` = `ColumnOrder != 0..n-1` oder Gelöschte oder `Added > 0`.

### 8.4 Ändern (Widerrufen organisiert der Aufrufer)

- `SetSourceValue(r, c, value?)` → alter Edit-Wert. Ist der neue Wert gleich dem Quellwert (oder
  `null`), wird der Edit entfernt (Zelle gilt wieder als unverändert, kein rotes Eck).
- `SetHeader(c, title?)` → alter Wert.
- `DeleteRows(viewRows)` / `DeleteSourceRows(set)` → alter `RowState`; Gelöschte in `Deleted`, aus
  `Order` (Basis = Identität, falls null), `Manual`, `Visible` entfernen.
- `AppendRow()` → neuer Quellindex `DataRowCount`; `Added++`; an `Order`, `Visible`, `Manual` anhängen
  (nur wenn diese nicht null sind) → neue Zeilen erscheinen auch bei Sortierung/Filter am Ende.
- `InsertRows(count, atViewRow, below)` → neue Quellindizes; Anker = Quellzeile der Ansichtszeile; in
  `Manual` (Basis = Identität ohne Gelöschte) vor/nach dem Anker einfügen; `Order = SortKeys leer ?
  Manual : in Order einfügen`; `Visible` ebenso. Position bleibt über Filter und „Sortierung aufheben“
  erhalten; eine neue Sortierung ordnet sie ein.
- `RestoreColumns(visibleCols)`: setzt die sichtbaren Spalten (Löschen, Einfügen, Verschieben, Undo).
  Ausgeblendete Spalten bleiben **hinter der sichtbaren Spalte, hinter der sie vorher standen**;
  sichtbare, die nicht mehr vorkommen, sind gelöscht. Algorithmus: für jede ausgeblendete Spalte den
  letzten vorangehenden behaltenen Anker merken, dann neue Ordnung = (Ausgeblendete ohne Anker) +
  für jede sichtbare Spalte: Spalte + ihre ausgeblendeten Nachfolger.
- `HideColumns(set)` (mindestens eine bleibt sichtbar), `ShowColumns(set)`.
- `ReserveColumn()` → neuer Quellindex `max(Source.ColumnCount, max(ColumnOrder)+1, nextNew)`; **nie
  wiederverwendet** (Undo/Redo bleiben eindeutig). Leser/Writer liefern dort `""`.
- `MoveColumn(from, to)`.
- `ApplyPipeline(order, visible)`.
- `SourceDidGrow()`: nach vollständigem Indizieren kann `ColumnCount` wachsen → fehlende Spalten
  anhängen, wenn es keine strukturellen Änderungen gibt.

### 8.5 Schnappschüsse

- `PipelineInput { Source, RowCount (=DataRowCount), Dialect, Columns (sichtbar), Edits, Deleted,
  SortKeys, Filters, Search, RowSubset, ManualOrder }`.
- `Snapshot(onlyVisible)` → `TableSnapshot { Source, Dialect, Columns = ColumnOrder (inkl.
  ausgeblendeter!), Headers = HeaderTitles, Edits, Rows }`. `Rows` = `onlyVisible ? (Visible ?? Order) :
  Order`; ist das null, aber es gibt Gelöschte oder Angehängte → Identität ohne Gelöschte; sonst null
  (= alle Quellzeilen in Originalreihenfolge).
- `TableSnapshot.RowValues(i)` = Werte der Ausgabezeile i in `Columns`-Reihenfolge (Edit vor Quelle);
  `Value(r, c)`; `ColumnsAreIdentity` (Spalten = 0..Source.ColumnCount-1).
- `TableSnapshot.From(rows, hasHeader, dialect)` für einfache Tabellen (Berichte, Schlüsseldatei).
- `Reader()` → `CellReader { Source, Dialect, Columns, Edits, Map = Visible ?? Order }` mit
  `Value(viewRow, viewCol)` und `Cell(view…, parser) → (Text, Zahl?)` (beachtet `QuotedAsText`).

---

## 9. Pipeline: Sortieren, Filtern, Suchen

`Pipeline.Run(input, cancel) → (order?, visible?)` im Hintergrund; `null` bei Abbruch.

### 9.1 Reihenfolge

Wenn Sortierschlüssel, Gelöschte oder `ManualOrder` existieren: Basis = `ManualOrder ?? Identität ohne
Gelöschte`; mit Schlüsseln sortieren. Sonst `order = null`.

### 9.2 Spaltentyp (`ColumnTyper`)

Stichprobe: gleichmäßig verteilt (`step = max(1, n/2000)`) bis zu 2.000 nicht-leere, getrimmte Werte
über `Source.RowCount`. ≥ 80 % Zahlen → **number**; sonst wenn `DetectSpecialNumbers` und ≥ 80 % Datum
→ **date**; sonst **text**.

### 9.3 Sortierschlüssel

Pro Sortierspalte ein Schlüssel-Array über **alle** Quellzeilen (parallel berechnet):

- **text:** `FoldKey(value)`:
  - Reines ASCII: Großbuchstaben A–Z durch Bit `| 0x20` kleinschreiben (ohne Foundation/Kultur).
  - Sonst `AccentKey`: kleinschreiben (invariant), `ß` → `ss`, Unicode-Normalisierung **NFD**, jedes
    kombinierende Zeichen (Kategorie NonSpacingMark) durch **U+F0000 + (Codepunkt & 0xFFFF)** ersetzen
    (Private-Use-Ebene 15). Ergebnis: Umlaute sind eigene Buchstaben **direkt nach dem Grundbuchstaben**:
    A < Ä < B, O < Ö < P, U < Ü < V; „az“ < „äa“, aber „ä“ < „b“. **Nutzeranforderung – nicht durch
    akzentunabhängiges Vergleichen ersetzen.**
  - Vergleich **ordinal** (`string.CompareOrdinal`). Die Ersatzzeichen sind in UTF-16 Surrogate
    (0xDB80…) und liegen damit hinter allen lateinischen Buchstaben – passt.
- **number:** `NumberParser.Parse(v) ?? NaN`.
- **date:** `DateParser.Parse(v) ?? NumberParser.Parse(v) ?? NaN`.

**Eine Sortierspalte (schneller Pfad):** Paare (Schlüssel, Zeile) sammeln; leere Texte bzw. NaN in
einen Rest-Block in Basisreihenfolge. Zahlen: absteigend über negierten Schlüssel. Sortieren nach
Schlüssel, bei Gleichheit nach Quellzeile aufsteigend; Text absteigend: Schlüssel absteigend, Zeile
aufsteigend. Ergebnis = sortierte Paare + Rest.

**Mehrere Spalten:** Vergleichsfunktion über alle Schlüssel: Leeres/NaN **immer ans Ende** (unabhängig
von der Richtung), dann Richtung, bei Gleichstand nächster Schlüssel, zuletzt Quellzeile aufsteigend.

**[Windows]** Für Zahlen ein `struct (double Key, int Row)` mit `IComparable` sortieren (`Array.Sort` ist
nicht stabil, deshalb die Zeile als Tiebreaker). Bei Text die Schlüssel vorab als `string` halten.

Tests: `["10","9,5","","1.000"]` (de) aufsteigend → b, a, d, c (leer zuletzt); absteigend → d, a, b, c.
Umlaute: Zebra, Ärger, apfel, Bär, Azur, Bar, Öl, Ozon, Pirat, Ufer, Übel, Vase →
apfel, Azur, Ärger, Bar, Bär, Ozon, Öl, Pirat, Ufer, Übel, Vase, Zebra.

### 9.4 Filter (`ColumnFilter`)

```
ColumnFilter { Set<string> Excluded; Set<string>? Included; FilterCondition Condition }
IsActive = Excluded.Any || Included != null || Condition != none
Hide(v): Included != null ? Included.Remove(v) : Excluded.Add(v)
```

Bedingungen: keine, enthält, enthält nicht, ist gleich, beginnt mit, endet mit, regulärer Ausdruck,
größer als, größer oder gleich, kleiner als, kleiner oder gleich, ist leer, ist nicht leer.

`FilterMatcher.Matches(v)`:

1. In `Excluded` → nein. `Included` gesetzt und `v` nicht enthalten → nein.
2. Textbedingungen **groß/klein- und akzentunabhängig** (`CompareInfo` invariant,
   `IgnoreCase | IgnoreNonSpace`); „enthält“ mit leerem Text = ja; „beginnt/endet mit“ verankert.
3. Regex: Groß/klein egal; ungültige Regex → alles passt.
4. Vergleiche: Wert mit `NumberParser(dialect)` lesen; keine Zahl → nein.
5. leer / nicht leer: nach Trimmen von Leerzeichen.

Filter auf **ausgeblendeten** Spalten wirken nicht (nur Spalten in `input.Columns`). Beim Ein-/Ausblenden
neu filtern.

### 9.5 Suche als Filter („nur Trefferzeilen“)

`SearchSpec { Text, Regex, CaseSensitive, Columns? (Quellspalten) }`. Suchspalten = `Columns ∩ sichtbar`
oder alle sichtbaren.

**Rohbytes-Vorfilter `RawSearch`** – nur wenn: kein Regex, nicht case-sensitiv, `Columns == null`, Suchtext
nur ASCII und ohne `"`, CSV-Quelle, sichtbare Spalten = Identität. Für eine Zeile im Rohdatensatz
ASCII-case-insensitiv suchen:

- gefunden → **ja**;
- nicht gefunden und Datensatz ohne Nicht-ASCII-Bytes → **nein**;
- sonst **unsicher** → genau prüfen (Foundation/`TextMatcher`, z. B. weil „a“ auch „ä“ finden soll).

Bearbeitete Zeilen nehmen nie den Rohpfad. **[Empfehlung]** Suchtexte, die ein Trennzeichen-Byte
enthalten, ebenfalls vom Rohpfad ausschließen (sonst könnte ein Treffer über eine Feldgrenze gehen).

### 9.6 Filterlauf

Zeilen = `order ?? Identität ohne Gelöschte`; paralleles Filtern in Blöcken; Bedingungen nacheinander:
`RowSubset` → Spaltenfilter → Suche. Ergebnis `visible` (Reihenfolge bleibt).

### 9.7 Werteliste für den AutoFilter

`DistinctValues(input, column, limit = 20000)`: parallel über alle nicht gelöschten Zeilen zählen (Filter
anderer Spalten werden **nicht** berücksichtigt). Mehr als `limit` → nach Häufigkeit absteigend kürzen,
`truncated = true`. Dann **natürlich** sortieren (wie Finder/Explorer: „Datei 2“ < „Datei 10“) –
**[Windows]** `StrCmpLogicalW` aus `shlwapi.dll` per P/Invoke oder eigene Implementierung.

Wichtiger gelernter Fehler: Wegen der Kürzung darf „Keine“ **keine Ausschlussliste aus den angezeigten
Werten** bauen (Fall: 13.199 Orte, Liste gekürzt → 34.589 Zeilen blieben sichtbar). Stattdessen schaltet
„Keine“ ohne Suchbegriff auf **Einschlussliste** um (`Included = {}`; Häkchen fügen hinzu), „Alle“
zurück auf Ausschluss (`Excluded = {}`, `Included = null`). Mit Suchbegriff wirken beide nur auf die
Treffer. Test: Einschlussliste blendet nicht gelistete Werte aus.

### 9.8 TextMatcher (Suchen & Ersetzen)

- Ohne Regex: Teilstring; „Groß/Klein ignorieren“ ⇒ auch **akzentunabhängig** (ä findet a).
- Mit Regex: Groß/klein je nach Schalter; Ersetzen mit `$1 … $9`. Ungültige Regex → Fehlermeldung
  „Ungültiger regulärer Ausdruck: …“.
- `Matches("")` = nur wenn Regex und Suchtext leer.
- `Count(s)` = nicht überlappende Vorkommen.
- `Replace(s, template)` → neuer Text oder `null`, wenn nichts passt. Ohne Regex mit denselben
  Vergleichsoptionen ersetzen.
- **[Windows]** Regex: `RegexOptions.CultureInvariant` (+ `IgnoreCase`), **Timeout** (z. B. 2 s) gegen
  katastrophales Backtracking; .NET- und ICU-Syntax sind für übliche Muster kompatibel.

---

## 10. Schreiben

### 10.1 OutputFormat

| Format | Anzeige | Endung | Dialekt beim Schreiben |
|---|---|---|---|
| csv | CSV | csv | Quelldialekt; bei fester Breite, ohne Trenner oder Tab → Komma; Quote „keiner“ → `"` |
| csvExcelGerman | CSV (Excel, deutsch) | csv | `ExcelGerman` + HasHeader der Quelle |
| tsv | TSV (Tab-getrennt) | tsv | `Tsv` + Encoding, BOM, Zeilenende, Kopfzeile, Locale der Quelle |
| xlsx | Excel-Arbeitsmappe (.xlsx) | xlsx | UTF-8-XML; Zahlen mit Quell-Locale erkannt |
| ods | OpenDocument-Tabelle (.ods) | ods | wie xlsx |

`FromExtension`: csv/txt → csv, tsv/tab → tsv, xlsx, ods.

### 10.2 OutputSink

Gepufferte Ausgabe (1 MB); intern UTF-8 sammeln, beim Flush ggf. in die Zielkodierung umwandeln
(verlustbehaftet mit Ersatzzeichen). **Nur an Zeilengrenzen flushen** (Mehrbytezeichen bleiben ganz).
BOM am Anfang, wenn gewünscht und unterstützt.

### 10.3 CsvWriter

- Kopfzeile (falls vorhanden), dann alle Zeilen, Zeilenende des Zieldialekts (auch nach der letzten).
- Ein Feld wird in Anführung gesetzt, wenn es nicht leer ist und Trenner, Quote, `\n` oder `\r` enthält,
  oder (wenn Quote ≠ keiner) mit Leerzeichen beginnt/endet. Quotes im Feld werden verdoppelt.
- **Rohkopie:** Ist die Quelle CSV, Mode `separated`, Quell-`SeparatorBytes == [Zieltrenner]`, Quote
  gleich, kein Trim/Merge, Spalten = Identität: Dann werden **unveränderte** Quellzeilen (Index <
  `Source.RowCount` und ohne Edit) als Rohbytes des Datensatzes (ohne Zeilenende) + Ziel-Zeilenende
  geschrieben. Angehängte Zeilen nie roh. Hält die Original-Quotierung byte-genau (getestet).
- Fortschritt in 1-%-Schritten melden.
- Zwischenablage-Hilfe `String(rows, sep = '\t')`: Felder mit Trenner, `"`, `\n`, `\r` quoten.
  **[Windows]** Zeilenende `\r\n` (Excel unter Windows erwartet das).

### 10.4 XlsxWriter (genau diese Teile, Reihenfolge egal außer ODS-mimetype)

Maximal **1.048.576** Zeilen inkl. Kopfzeile; vorher im UI warnen („Zu viele Zeilen für Excel“ –
„Excel kann höchstens 1.048.576 Zeilen darstellen. Die übrigen Zeilen werden nicht exportiert.“).

`[Content_Types].xml`:
```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>
```
`_rels/.rels`:
```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
```
`xl/workbook.xml`:
```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Tabelle1" sheetId="1" r:id="rId1"/></sheets></workbook>
```
`xl/_rels/workbook.xml.rels`:
```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
```
`xl/styles.xml` (Stil 1 = fett für die Kopfzeile):
```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs></styleSheet>
```
`xl/worksheets/sheet1.xml` (gestreamt):
```
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
[nur mit Kopfzeile:] <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
<sheetData>
  <row r="N"> je nicht-leerer Zelle:
     Zahl (nicht Kopfzeile):  <c r="B7"><v>1234.5</v></c>
     sonst:                   <c r="B7" t="inlineStr"[ s="1" bei Kopfzeile]><is><t xml:space="preserve">…</t></is></c>
  </row>
</sheetData></worksheet>
```

**Wann ist ein Wert eine Zahl** (`CellValue.Number`, für XLSX und ODS):
nicht leer, ≤ 30 Bytes, kein Leerzeichen am Rand, **keine führende Null** vor einer weiteren Ziffer
(„00123“, PLZ „01067“ bleiben Text; Vorzeichen davor ignorieren), kein `%`, `€`, `$`, mit dem
`NumberParser` des Dialekts lesbar und endlich. Kanonische XML-Zahl: ganzzahlig und < 1e15 → `long`,
sonst `double` mit Punkt (Invariant, Rundreise-genau).

XML-Escaping: `&` `<` `>` `"` maskieren; Tab, LF, CR durchlassen; andere Steuerzeichen < 0x20 **weglassen**
(in XML 1.0 verboten).

### 10.5 OdsWriter

Reihenfolge: **`mimetype` zuerst, unkomprimiert, ohne Extra-Feld** (Inhalt
`application/vnd.oasis.opendocument.spreadsheet`), dann `META-INF/manifest.xml`, `styles.xml`,
`content.xml`.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2"><manifest:file-entry manifest:full-path="/" manifest:version="1.2" manifest:media-type="application/vnd.oasis.opendocument.spreadsheet"/><manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/><manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/></manifest:manifest>
```
```xml
<?xml version="1.0" encoding="UTF-8"?>
<office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" office:version="1.2"/>
```
`content.xml` (gestreamt):
```
<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2"><office:automatic-styles><style:style style:name="kopf" style:family="table-cell"><style:text-properties fo:font-weight="bold"/></style:style></office:automatic-styles><office:body><office:spreadsheet><table:table table:name="Tabelle1"><table:table-column table:number-columns-repeated="SPALTEN"/>
[Kopfzeile:] <table:table-header-rows> Zeile mit style-name="kopf" </table:table-header-rows>
je Zeile: <table:table-row> … </table:table-row>
</table:table></office:spreadsheet></office:body></office:document-content>
```
Zellen: Folgen leerer Zellen als `<table:table-cell table:number-columns-repeated="n"/>` (nur wenn danach
noch Inhalt kommt; leere Zeile → ein `<table:table-cell/>`). Zahl:
`<table:table-cell office:value-type="float" office:value="1234.5">`, Text:
`<table:table-cell office:value-type="string"[ table:style-name="kopf"]>`, jeweils mit Text in
`<text:p>`: mehrere Leerzeichen → ein Leerzeichen + `<text:s text:c="n-1"/>`, Tab → `<text:tab/>`,
Zeilenumbruch (`\n`, `\r\n`, `\r`) → `</text:p><text:p>`.

### 10.6 ZIP **[Windows]**

Original: eigenes ZIP (Lesen über Central Directory, stored/deflate; Schreiben gestreamt mit
nachgetragenem CRC/Größen). Unter .NET: `System.IO.Compression.ZipArchive` verwenden, aber jeden
Header als **feindlich** behandeln:

- Lesen: Eintrag nur entpacken, wenn deklarierte Größe ≤ **2 GiB** und ≤ **1032 × komprimierte Größe +
  1024** (maximales Deflate-Verhältnis) – sonst „„name“ ist beschädigt.“. Beim Entpacken zusätzlich
  höchstens die deklarierte Größe lesen (begrenzender Stream), damit eine lügende Größe nicht den
  Speicher füllt. Nur Methoden stored (0) und deflate (8); sonst „Nicht unterstützte Kompression (m).“
- Kaputte Archive → „Die Datei ist kein gültiges ZIP-Archiv.“; fehlender Eintrag → „Im Archiv fehlt „name“.“
- Schreiben: `ZipArchiveMode.Create` auf einem **seekbaren** `FileStream` (dann stehen Größen im
  lokalen Header, wichtig für `mimetype`); `mimetype` mit `CompressionLevel.NoCompression` als ersten
  Eintrag. Mit einem ODS-Validator bzw. LibreOffice prüfen. Falls `ZipArchive` doch ein Extra-Feld oder
  Data-Descriptor für `mimetype` schreibt: Writer selbst implementieren (lokaler Header, Deflate über
  `DeflateStream`, CRC32 über `System.IO.Hashing` ist **nicht** BCL → eigene CRC32-Tabelle, 20 Zeilen).
- Robustheitstests (Kap. 17): Name über Dateiende, Header-Offset über Dateiende, ZIP-Bombe (deklariert
  1 GB bei 100 Byte komprimiert) → Fehler statt Allokation.

---

## 11. Tabellenkalkulationen und XML lesen

Alle Leser: `XmlReader` mit `DtdProcessing = Ignore`, `XmlResolver = null` (keine externen Entitäten),
Elemente und Attribute über **lokale Namen** (Namespaces ignorieren). Zahlen werden **mit dem
Dezimaltrenner der Dialekt-Locale als Text** dargestellt (`NumberParser.Format`), damit Sortieren,
Statistik und CSV-Export konsistent sind. Booleans → „WAHR“/„FALSCH“. Am Ende `TrimmedGrid`: leere Zellen
am Zeilenende und leere Zeilen am Tabellenende entfernen. Fehler → `WorkbookError` mit deutscher Meldung
(„XML-Fehler: …“, „Die Arbeitsmappe enthält keine Tabellenblätter.“).

### 11.1 XLSX

1. `xl/workbook.xml`: `<sheet name r:id>` (Reihenfolge = Blattreihenfolge); `<workbookPr date1904="1|true">`.
2. `xl/_rels/workbook.xml.rels`: `Id → Target`; Pfad = Target ohne führendes `/` bzw. `"xl/" + Target`.
3. `xl/sharedStrings.xml` (optional): je `<si>` alle `<t>`-Texte verketten, **außer** innerhalb von
   `<rPh>` (Phonetik).
4. `xl/styles.xml` (optional): `numFmt numFmtId formatCode` und die `xf`-Liste innerhalb `<cellXfs>`.
   Datumsstile = xf-Indizes mit eingebauter ID 14–22, 27–36, 45–47, 50–58 oder eigenem Format, das nach
   Entfernen von `"…"` und `[…]` (klein geschrieben) `y` oder `d` enthält, `m` ohne `0`, `h`, oder `s`
   zusammen mit `:`.
5. Blatt: `<row r>` (1-basiert; Lücken mit leeren Zeilen füllen; ohne `r` fortlaufend), `<c r t s>`
   (Spalte aus Buchstaben des Bezugs „BC12“ → 54; ohne `r` fortlaufend), Wert aus `<v>` bzw. `<is><t>`.
   Typ `s` → Shared String (Index prüfen), `b` → WAHR/FALSCH, `inlineStr`/`str`/`e` → Text, sonst Zahl:
   Datumsstil → ISO-Datum, sonst `NumberParser.Format`. Formeln: es zählt der zwischengespeicherte
   Wert in `<v>`.

**Excel-Seriennummer → Datum:** `days = floor(serial)`, `secs = round(frac * 86400)` (bei 86400 auf
nächsten Tag). Serial < 1 im 1900-System → nur Uhrzeit `HH:mm:ss`. Offset: 1904-System 24107, sonst
`days < 60 ? 25568 : 25569` (Excels Phantom-29.02.1900). `unixDays = days - offset`, Datum über
Hinnants `civil_from_days`. Ausgabe `yyyy-MM-dd` bzw. `yyyy-MM-dd HH:mm:ss`, wenn `secs ≠ 0`.

### 11.2 ODS

`content.xml` einmal lesen (alle Blätter), Ergebnis je Dezimaltrenner cachen. Blattnamen aus
`<table:table table:name>`.

- `table-cell` und `covered-table-cell` gleich behandeln; `number-columns-repeated`,
  `number-rows-repeated`.
- Typisierte Werte: `value-type="float"` → `office:value` formatiert; `date` → `date-value` (Suffix
  `T00:00:00` entfernen, sonst `T` → Leerzeichen); `boolean` → WAHR/FALSCH; sonst Text.
- Text: mehrere `<text:p>`/`<text:h>` mit `\n` verbinden; `<text:s text:c="n"/>` → n Leerzeichen,
  `<text:tab/>` → Tab, `<text:line-break/>` → `\n`; alles innerhalb `<office:annotation>` ignorieren.
- **Wiederholungen nur materialisieren, wenn danach noch Inhalt kommt** (LibreOffice füllt bis Zeile
  1.048.576 und Spalte 1024 auf): leere Zellen/Zeilen als „ausstehend“ zählen und erst vor dem nächsten
  Inhalt einfügen; jede Wiederholung auf **10.000** begrenzen.

### 11.3 XML

Erkennung Excel-2003-XML (SpreadsheetML): erste 4 KB enthalten
`urn:schemas-microsoft-com:office:spreadsheet` oder `progid="Excel.Sheet"`.

**SpreadsheetML:** `Worksheet` (Attribut `Name`, sonst „Tabelle n“), `Row` (`Index` 1-basiert, Lücken
füllen), `Cell` (`Index` 1-basiert), `Data` (`Type`: `Number` → formatiert, `DateTime` → Suffix
`T00:00:00.000` entfernen, `T` → Leerzeichen, `Boolean` → WAHR/FALSCH, sonst Text).

**Generisches XML** (ein Blatt „XML“):

1. Durchlauf 1 (`PathCounter`): Pfad je Element = Elternpfad + `/` + lokaler Name (Wurzel `/name`);
   zählen; „strukturiert“ = hat Attribute oder Kindelemente. Zeilenelement = Pfad mit Anzahl ≥ 2,
   bevorzugt strukturierte; die häufigste, bei Gleichstand die kürzere. Fallback: ein Pfad der Tiefe 2.
   Kein Ergebnis → „In der XML-Datei wurden keine wiederholten Datensätze gefunden.“
2. Durchlauf 2 (`RecordCollector`): pro Zeilenelement ein Datensatz. Attribute des Zeilenelements →
   Spalte `@name` (alphabetisch). Kindelemente: relativer Pfad `kind/enkel`; deren Attribute
   `kind/@attr`; Blatttext (Element ohne Kindelemente, getrimmt, nicht leer) → Spalte = relativer Pfad;
   eigener Text des Zeilenelements ohne Kinder → Spalte = Elementname. Mehrfach vorkommende Spalte im
   selben Datensatz → Werte mit `"; "` verbinden. CDATA zählt als Text. Spalten in Reihenfolge des ersten
   Auftretens. Erste Ausgabezeile = Spaltennamen (Kopfzeile immer an).

Test: `katalog.xml` (Fixture) als generisches XML.

---

## 12. Fachfunktionen im Kern

### 12.1 SelectionStats (Statusleiste)

Über `(Text, Zahl?)` je markierter Zelle: `Cells`, `Filled` (nicht leer), `Characters` (Zeichen =
Graphem-Cluster), `Words` (Läufe von Nicht-Leerraum), `Numbers`, `Sum`, `Mean = Sum/Numbers`, `Median`
(sortiert; gerade Anzahl → Mittel der beiden mittleren). Abbruch alle 65.536 Zellen prüfen.

### 12.2 Spalte teilen / zusammenführen

`ColumnSplitter(separator, maxParts?, trim = true)`; Trenner: Text, Regex oder „Leerraum“ (`\s+`, Wert
vorher an den Rändern von Leerzeichen befreien). Leerer Wert → keine Teile. `maxParts`: der Rest bleibt
im letzten Teil. Leere Regex-Treffer überspringen. `trim` → Leerzeichen um jeden Teil entfernen.

`ColumnMerge.Join(values, sep, skipEmpty = true)`: jeden Wert trimmen (sonst doppelte Leerzeichen –
gefunden mit „ Ringweg  7“), leere weglassen, verbinden.

### 12.3 Duplikate

`DuplicateOptions { Match = exact | fingerprint | phonetic, IgnoreCase = false, Trim = true, SkipEmpty = true }`.
Anzeigenamen: „Genau“, „Unscharf (Fingerprint)“, „Gleicher Klang (Kölner Phonetik)“.

`Find(input, rows (Quellzeilen in Tabellenreihenfolge), columns, options)`:

1. Parallel je Zeile einen Schlüssel: je Spalte Wert →
   exact: bei `Trim` Leerraumfolgen zu einem Leerzeichen zusammenfassen und Ränder entfernen
   (`split on whitespace, join " "`); bei `IgnoreCase` kleinschreiben;
   fingerprint: `TextKeys.Fingerprint`;
   phonetic: Fingerprint, an Leerzeichen trennen, je Wort Kölner Phonetik, sortieren, mit Leerzeichen verbinden.
   Alle Teile leer und `SkipEmpty` → kein Schlüssel. Teile mit **U+001F** verbinden.
2. Sequenziell zählen: erstes Vorkommen bleibt; jedes weitere → `Repeats`.
3. `Members` = alle Zeilen von Gruppen mit ≥ 2 (Tabellenreihenfolge); `Largest` = 50 größte Gruppen
   (Werte der ersten Zeile + Anzahl); `GroupCount`.

Richtwert: ~1 s für 500.000 Zeilen.

### 12.4 Tabellen vergleichen (`TableDiff`)

`Compare(a, aRows, b, bRows, keys, columns, options { Trim = true, IgnoreCase = false })`:

- Normalisieren: Trim (Leerraum inkl. Umbrüche), ggf. klein.
- Ohne Schlüssel: nach Position paaren; Überhang A = `Removed` („nur hier“), Überhang B = `Added`
  („nur in anderer Datei“).
- Mit Schlüssel: Index über B (Schlüssel → Liste von Zeilen, doppelte zählen als `DuplicateKeysB`); A
  durchgehen (doppelte zählen `DuplicateKeysA`), jeweils die erste freie B-Zeile nehmen (**Duplikate in
  Reihenfolge gepaart**), sonst `Removed`; ungenutzte B-Zeilen = `Added`.
- Werte vergleichen parallel (Blöcke 16.384) → `Changed { a, b, columnIndices }`; `Unchanged`.
- `Report`: Tabelle mit Kopf `Status | Schlüssel | Spalte | Wert hier | Wert in anderer Datei`; Status
  „geändert“, „nur hier“, „nur in anderer Datei“; Schlüsseltext = Schlüsselwerte mit `" | "` oder
  „Zeile N“.

### 12.5 Spaltenprofil (`ColumnProfiler`)

Zwei parallele Durchläufe über die gewählten Zeilen (gefilterte Sicht, sonst alle):

**Durchlauf 1:** leer (nach Trim), Häufigkeiten, Zahlen (NumberParser) bzw. sonst Datum (DateParser),
Längen (min/max/Summe, Zeichen), Zähler für „enthält @“, „beginnt mit http(s)://“, „4- oder 5-stellig
nur ASCII-Ziffern“.

- `numberShare`, `dateShare` bezogen auf gefüllte Zellen.
- E-Mail-Spalte: Titel enthält „mail“ oder ≥ 80 % mit `@`. URL-Spalte: Titel „url“, „loc“, enthält
  „website“ oder ≥ 80 % http. PLZ-Spalte: Titel enthält „plz“/„postleitzahl“ oder („zip“ und ≥ 50 %
  4–5-stellig).
- Typ: PLZ → **Text** (Kennungen, keine Summe/Mittelwert); sonst ≥ 90 % Zahl → Zahl; ≥ 90 % Datum →
  Datum; sonst Text.
- Schreibvarianten (nur Text): Werte nach Fingerprint gruppieren; Gruppen mit > 1 Schreibweise → alle
  außer der häufigsten sind „Minderheit“.

**Durchlauf 2** – Auffälligkeiten (je Liste von Quellzeilen + bis zu 3 Beispielwerte), Reihenfolge und
Texte:

| Titel | Erklärung |
|---|---|
| Keine Zahl | Die Spalte enthält fast nur Zahlen, diese Werte lassen sich nicht als Zahl lesen. |
| Kein lesbares Datum | Die Spalte enthält fast nur Datumswerte, diese sind nicht lesbar. |
| Ungültige E-Mail-Adresse | Erwartet: name@domain.tld  (Regex `^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$`) |
| Ungültige URL | Erwartet: https://…  (Regex `^(https?|ftp)://[^\s/$.?#][^\s]*$`, i) |
| Keine 5-stellige Postleitzahl | Deutsche PLZ haben 5 Ziffern (führende Null fehlt?). |
| Abweichende Schreibweise | Gleicher Wert in anderer Schreibung, Groß/klein oder Satzzeichen — häufigste Schreibung: „…“ |
| Leerzeichen am Anfang/Ende | Unsichtbar, stört aber Filter, Sortierung und Duplikat-Suche. |
| Doppelte Leerzeichen | Mehrere Leerzeichen hintereinander. |
| Zeilenumbruch in der Zelle | Mehrzeilige Werte — andere Programme lesen sie oft falsch. |

Kennzahlen bei Zahl: Minimum, Maximum, Summe, Mittelwert, Median. Top 15 Werte (nach Anzahl, dann
alphabetisch). `IsUnique` = verschiedene == gefüllte > 0.

GREL-Korrekturvorschläge („Beheben mit GREL …“):
- Leerzeichen am Anfang/Ende, Doppelte Leerzeichen → `value.trim().replace(/\s+/, " ")`
- Zeilenumbruch → `value.replace(/\s*[\r\n]+\s*/, " ")`
- Keine 5-stellige PLZ → `if(isNumeric(value.trim()), value.trim().padLeft(5), value)`

### 12.6 Durch IDs ersetzen / IDs auflösen (Pseudonymisierung)

Nutzerentscheidungen (so umsetzen): **eine zufällige ID je Wertekombination** der gewählten Spalten;
Format `ID-` + 8 Zeichen aus dem Alphabet `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` (ohne 0/O/1/I, damit
abtippbar; Buchstaben, damit Excel nicht umformatiert); **zufällig aus einem kryptografischen Generator**
(`RandomNumberGenerator`), nie fortlaufend oder unsalzig gehasht (beides verrät Daten); Kollisionen
prüfen. Werte **verbatim** (kein Trim), damit Auflösen sie byte-genau zurückgibt. Kombinationen, die
ganz leer sind, bekommen **keine** ID.

**Schlüsseldatei** = normale CSV, **ohne Verschlüsselung** (Nutzerentscheidung), liegt neben dem
Original: erste Spalte = ID (Titel = Titel der ID-Spalte), danach die Originalspalten; immer
**UTF-8 mit BOM und Kopfzeile**, Trennzeichen wie die Tabelle.

Ablauf „Durch IDs ersetzen“:

1. Dialog: Spalten anhaken (vorausgewählt: markierte Spalten, wenn nicht alle), Titel der ID-Spalte
   (Vorgabe „ID“; wird vorab per `UniqueColumnTitle` eindeutig gemacht, damit Datei und Tabelle
   übereinstimmen), optional „Bestehende fortführen …“ (Schlüsseldatei laden, Spalten **über Titel**
   zuordnen; fehlende → Meldung; vorhandene IDs werden wiederverwendet, neue Kombinationen bekommen
   neue IDs).
2. Hintergrund: IDs je Zeile (`AllRowsInOrder`) berechnen.
3. Speichern-Dialog für die Schlüsseldatei (Vorgabe „<Name> – Schlüssel.csv“ im Ordner des Dokuments;
   beim Fortführen die geladene Datei; Hinweistext „Schlüsseldatei sichern – sie ordnet die IDs wieder
   den Originalwerten zu und darf nicht weitergegeben werden.“, Knopf „Speichern und ersetzen“).
4. **Erst wenn die Datei geschrieben ist**, die Tabelle ändern: ID-Spalte an der Stelle der ersten
   ersetzten Spalte einfügen, ersetzte Spalten entfernen – **ein** Widerrufen-Schritt „Durch IDs ersetzen“.

Ablauf „IDs auflösen“: Schlüsseldatei öffnen (fehlt die Kopfzeile in der Erkennung, trotzdem erste Zeile
als Titel nehmen; weniger als 2 Spalten oder keine IDs → „Die Datei ist keine Schlüsseldatei (erwartet:
erste Spalte ID, danach die Originalspalten, mit Kopfzeile).“). ID-Spalte suchen: über den Titel
(getrimmt, klein), wenn die ersten 200 Zeilen dort mindestens eine bekannte ID haben; sonst die Spalte
mit den meisten bekannten IDs; keine → „Keine passende ID-Spalte gefunden“. Nachschlagen: ID getrimmt,
exakt oder großgeschrieben. Originalspalten an der Stelle der ID-Spalte einfügen; ID-Spalte entfernen –
**außer** es gibt unbekannte IDs (z. B. neue Zeilen der Empfängerseite): dann bleibt sie, und eine
Meldung „N Zeilen mit unbekannter ID“ bietet „Zeilen anzeigen“ (RowSubset „Unbekannte IDs“). Ein
Widerrufen-Schritt „IDs auflösen“.

### 12.7 ColumnTransformer und Anonymisieren (für die KI-Anweisung)

`ColumnOperation` = `anonymize(style, label)` | `fill(values, unique)` | `constant(text)` |
`regexReplace(pattern, template)` | `changeCase(upper|lower|capitalized)` | `trim` |
`mapping(dict)` | `expression(GrelProgram)`.

`ColumnTransformer(op, seed, dialect)` mit `Next(value)` (Zellen der Reihe nach). Zufall hängt **nur von
Seed und Position** ab → die Vorschau der ersten 8 Zeilen entspricht exakt dem späteren Ergebnis.

- `mix(x)` = SplitMix64-Finalizer: `z = x + 0x9E3779B97F4A7C15; z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB; return z ^ (z >> 31)` (alles `ulong`, Überlauf erlaubt).
- `hash(s, seed)` = FNV-1a 64 über UTF-8 mit Startwert `0xCBF29CE484222325 ^ seed`, Primzahl
  `0x100000001B3`, danach `mix`.
- anonymize (leere Werte bleiben leer):
  - pseudonym: „<Label> n“ (Label leer → „Person“), n in Reihenfolge des ersten Auftretens; gleiche
    Eingabe → gleiches Ergebnis.
  - email: „<mailbox>n@example.com“, mailbox = Label klein, ß→ss, Akzente weg, nur ASCII-Buchstaben/Ziffern;
    leer oder enthält „mail“ → „nutzer“.
  - mask: Buchstabe/Ziffer am Wortanfang bleibt, weitere → `*`; andere Zeichen bleiben und beginnen ein
    neues Wort („Max Muster“ → „M** M*****“).
  - digits: jede ASCII-Ziffer durch `mix`-Folge ab `hash(value, seed)` ersetzen (`h = mix(h); h % 10`),
    Format bleibt.
  - hash: `hash(value, seed)` als 16-stelliges Hex (führende Nullen).
  - remove: `""`.
- fill: `unique` → Liste einmal per Fisher-Yates mit `mix(seed + i) % (i+1)` mischen, Zelle i bekommt
  `shuffled[i % n]`, ab der zweiten Runde mit Nummer („Wert 2“); sonst `values[mix(seed ^ i) % count]`.
- constant, regexReplace, changeCase (capitalized = jedes Wort groß), trim (Leerraumfolgen → ein
  Leerzeichen, Ränder weg), mapping (fehlende bleiben), expression (GREL-Fehler → Wert unverändert).

`AnonymizeStyle.Suggested(samples)`: (nicht-leere) Mehrheit enthält `@` ohne Leerzeichen → email;
Mehrheit hat ≥ 3 Ziffern und Ziffern ≥ halbe Länge → digits; sonst pseudonym.
`AnonymizeStyle.Requested(instruction)` (klein): „mask“/„anfangsbuchstab“/„initial“ → mask; „hash“ →
hash; „leeren“/„löschen“/„entfernen“ → remove; „pseudonym“ → pseudonym; sonst keiner.
Anzeigenamen: „Pseudonym (Person 1, 2 …)“, „Platzhalter-E-Mail“, „Maskieren (M*** M***)“, „Ziffern
zufällig ersetzen“, „Hashwert“, „Leeren“.

`MentionedColumns(instruction, titles)`: Titel (längste zuerst), die als **ganzes Wort** vorkommen
(`(?<![\p{L}\p{N}_])` + escaped Titel + `(?![\p{L}\p{N}_])`; Groß/klein egal außer bei 1-Zeichen-Titeln),
gefundenen Text danach durch Leerzeichen ersetzen (damit „url_alt“ nicht zusätzlich „url“ auslöst);
Indizes sortiert zurück.

`SuggestedColumnTitle(instruction, excludedTitles)`: Wörter (Buchstaben und `-`); erstes Wort mit ≥ 3
Zeichen, großem Anfangsbuchstaben, nicht in Stoppliste (spalte, spalten, zeile, zeilen, zelle, zellen,
wert, werte, text, url, urls, ergebnis, inhalt, tabelle, daten, ki), kein Spaltentitel und nicht das
erste Wort mit Endung „e“ (Imperativ: Erstelle, Fülle …). Sonst „Ergebnis“.
Test: „Erstelle einen Seitentitel aus loc“ → „Seitentitel“.

### 12.8 TextKeys

**Fingerprint** (OpenRefine): ein Durchlauf über Unicode-Skalare:
ASCII-Ziffern und a–z behalten, A–Z klein; Tab/LF/CR/Leerzeichen trennen Wörter; übrige ASCII-Zeichen
weg. U+00C0–U+024F (außer × ÷) über eine einmal berechnete Tabelle: klein + `asciify` (ß→ss, æ→ae, ø→o,
dann Akzente entfernen). Anderer Leerraum trennt; Satzzeichen/Symbole/Steuerzeichen weg; sonst klein +
Akzente entfernen. Wörter → Menge → ordinal sortiert → mit Leerzeichen verbinden.
„Müller, Anna“ → „anna muller“; `"  AWO KV Essen e.V. "` == `"Essen AWO kv eV"`.
Performance: ASCII-/Latin-Tabelle ist Pflicht (500k Zeilen: 8 s → 0,4 s).

**Akzente entfernen [Windows]:** `Normalize(FormD)`, NonSpacingMarks entfernen, `Normalize(FormC)`.

**ngramFingerprint(s, n)**: asciify(klein), nur Buchstaben/Ziffern, alle n-Gramme als Menge, sortiert,
ohne Trenner verbunden (zu kurz → der Text selbst). `"ab-c"`, 2 → „abbc“.

**Kölner Phonetik** `Cologne(s)`: groß, Ä→A, Ö→O, Ü→U, ß→S; nur ASCII-Buchstaben. Codes je Buchstabe
(prev/next = Nachbarbuchstaben):
A E I J O U Y → 0; H → (nichts); B → 1; P → 3 vor H, sonst 1; D T → 8 vor C S Z, sonst 2; F V W → 3;
G K Q → 4; C: am Anfang 4 vor A H K L O Q R U X sonst 8; sonst 8 nach S Z; sonst 4 vor A H K O Q U X,
sonst 8; X → 8 nach C K Q, sonst 48; L → 5; M N → 6; R → 7; S Z → 8.
Dann aufeinanderfolgende gleiche Ziffern zusammenfassen, erste Ziffer behalten, aus dem Rest alle „0“
entfernen. Tests: „Müller-Lüdenscheidt“ → „65752682“; Müller == Miller; Meier == Mayr.

**Soundex**: asciify, groß, nur Buchstaben; erster Buchstabe + Codes (BFPV 1, CGJKQSXZ 2, DT 3, L 4,
MN 5, R 6); gleicher Code wie vorher wird nicht wiederholt; H und W trennen gleiche Codes nicht, Vokale
schon; auf 4 Zeichen mit „0“ auffüllen. Robert → R163, Tymczak → T522, Pfister → P236.

---

## 13. GREL – die Ausdruckssprache

GREL ist die Ausdruckssprache von OpenRefine. Sie dient zum Umwandeln von Zellen
(„Spalte umwandeln (GREL)“, Strg+Alt+U) und als Zielsprache der KI-Planung.

### 13.1 Werte

`null`, `string`, `number` (immer double), `bool`, `date` (Sekunden seit 1970, UTC-naiv), `array`,
`regex`, `error(message)` (**Fehler sind Werte, die sich fortpflanzen**), sowie Objekte `cells`, `row`,
`cell(value)`. Typnamen: null, string, number, boolean, date, array, regex, error, object.

### 13.2 Syntax (rekursiver Abstieg über Zeichen)

Vorrang (niedrig → hoch): `||` · `&&` · `== != <= >= < >` · `+ -` · `* / %` · unär `! -` · Postfix
(`.name`, `.f(args)`, `[i]`, `[i, j]`, `[i,]`) · Primär.

- `x.f(a, b)` ≡ `f(x, a, b)`.
- Primär: `( … )`, Text in `"…"` oder `'…'` (Escapes `\n \t \r \uXXXX`, sonst Zeichen wörtlich),
  Zahl (`12`, `1.5`, `2e3`), **Regex-Literal `/…/` (Flag `i`) nur an Primärposition** – sonst ist `/`
  Division; `\/` im Regex = `/`. `true`, `false`, `null`, Bezeichner (Variable) oder Funktionsaufruf.
- `[` an Primärposition: Ist der Text bis zum nächsten `]` (getrimmt) **ein Spaltentitel** der Tabelle →
  Kurzform `[Titel]` = Wert dieser Spalte (csv|and|me-Erweiterung). Sonst Listenliteral `[a, b]`.
- `cells["Titel"].value`, `cells.Titel.value`, `row.cells[…]`, `row.index`, `cell.value`.
- Variablen: `value`, `cells`, `cell`, `row`, `rowIndex` (0-basiert), `columnName`; in
  `with/forEach/…` gebundene Namen.
- Genannte Spalten (`[…]`, `cells["…"]`, `cells.…`) werden als `ReferencedColumns` gesammelt.
- Nach dem Ausdruck muss die Eingabe zu Ende sein („Unerwartetes „x““).
- Fehlermeldungen des Parsers mit Position: „<Meldung> (Zeichen N)“, z. B. „„)“ erwartet“,
  „Ausdruck unvollständig“, „Text ohne schließendes "“, „Ungültiger regulärer Ausdruck /…/“,
  „Name nach „.“ erwartet“, „Ungültige Zahl“.
- **Grenzen** (Auswertung rekursiv auf Hintergrund-Threads): Parser-Schachtelung ≤ **100**
  (Klammern, Argumente, Vorzeichen), Syntaxbaum-Tiefe ≤ **200** (auch Ketten `1+1+1…`; Prüfung mit
  Rekursionsbudget, nicht rekursiv bis zum Ende) → „Ausdruck ist zu tief verschachtelt“.
  **[Windows]** Threads für GREL-Läufe mit ausreichend Stack (z. B. 1 MB) starten oder die Grenzen
  beibehalten und testen (Original: Release überlebt ~500, Debug stürzt bei ~100 – Grenze nicht erhöhen).

### 13.3 Auswertung

- Ein `GrelEvaluator` **pro Thread** (Caches für Datums-/Zahlformatierer); das geparste Programm ist teilbar.
- Kontext je Zelle: `Value`, `ColumnName`, `RowIndex`, `Lookup(title) → string?` (andere Spalten derselben Zeile).
- `+`: Zahl+Zahl; Datum+Zahl (Tage); Liste+Liste; sonst **Textverkettung** (`value + 1` mit value „5“ → „51“).
- `- * / %`: Datum − Datum = Tage; sonst beide als Zahl (Zahl, Bool 1/0, Text über NumberParser der
  Datei, ersatzweise mit Punkt) – sonst Fehler „„op“ braucht Zahlen (typ op typ)“; `/ 0`, `% 0` →
  „Division durch 0“.
- Vergleiche: null==null; null == "" ; Zahl/Zahl, Datum/Datum, Text/Text (ordinal); Zahl vs. Text →
  Text als Zahl („5“ == 5 → true); Listen elementweise; nicht vergleichbar → ungleich / `false`.
- Wahrheitswert: bool; null/Fehler false; Zahl ≠ 0; Text nicht leer; sonst true.
- `&&`/`||` werten faul aus und liefern bool.
- **Steuerfunktionen bekommen unausgewertete Argumente:** `if(c, a, b)`, `with(x, name, ausdruck)`,
  `forEach(liste, name, ausdruck)`, `filter(liste, name, bedingung)`, `forEachIndex(liste, i, name, ausdruck)`,
  `forRange(von, bis, schritt, name, ausdruck)` (Schritt ≠ 0, max. 100.000 Schritte → „forRange: zu viele
  Schritte“), `isError(ausdruck)`, `coalesce(a, b, …)` (erster Wert, der nicht null, nicht "" und kein Fehler ist).
- Andere Funktionen: Argumente auswerten; ein Fehler im Argument wird zurückgegeben; Anzahl prüfen →
  „name erwartet N Argumente“ (bzw. „N–M“ oder „N–…“); unbekannt → „Unbekannte Funktion „name““;
  unbekannte Variable → „Unbekannte Variable „x““; fehlende Spalte → „Spalte „X“ gibt es nicht“.
- **Ausgabe als Zelltext:** null → ""; Zahl → `NumberParser.Format` mit **Dateilocale** (7/2 → „3,5“ in
  de); bool → „true“/„false“; Datum → `yyyy-MM-dd` (Mitternacht) bzw. `yyyy-MM-dd HH:mm:ss`; Liste → mit
  `", "` verbunden; Fehler → (kein Text, Meldung).

Bewusste Abweichungen von OpenRefine (in der Hilfe nennen): leere Zelle = "" statt null; alle Zahlen
double (7/2 = 3,5); `toNumber()` und Ausgabe im Zahlformat der Datei, `toString(n)` immer mit Punkt;
Erweiterungen sind markiert (`isExtension`).

**[Windows] Text-Semantik:** „Zeichen“ (length, substring, Indizes) = **Graphem-Cluster**
(`StringInfo`); `toUppercase` muss „ß“ → „SS“ liefern (.NET `ToUpperInvariant` tut das nicht → nachbearbeiten);
`toTitlecase` = erst klein, dann `TextInfo.ToTitleCase` (sonst bleibt „MÜLLER“ groß); `trim` entfernt
Leerraum inkl. Umbrüche; Regex wie Kap. 9.8.

**[Windows] Datumsformate:** Nutzer schreiben Muster im Java/ICU-Stil (`dd.MM.yyyy`, `EEEE`,
`d. MMMM yyyy`, `HH:mm`). Übersetzer zu .NET-Mustern bauen: `EEEE`→`dddd`, `EEE`/`E`→`ddd`, `a`→`tt`,
`S…`→`f…`, `YYYY`→`yyyy`, `'…'` bleibt; Muster mit genau einem Zeichen mit `%` präfixen. Formatieren mit
der Dialektkultur (de-DE: „12. März 2024“, „Dienstag“), Parsen streng (`ParseExact`) erst mit Dialektkultur,
dann invariant. Zeitzone: alles UTC-naiv.

### 13.4 Funktionsbibliothek (75 Funktionen)

Jede Funktion hat eine deutsche Beschreibung, eine Signatur, ein Beispiel und das erwartete Ergebnis.
**Ein Test wertet jedes Beispiel aus (Locale de_DE) und vergleicht mit dem Ergebnis – die Hilfe kann nicht
lügen.** Diese Tabelle ist gleichzeitig Spezifikation, Hilfetext und Testfall. „ext“ = Erweiterung
gegenüber OpenRefine.

| Name | Kategorie | Signatur | Beschreibung | Beispiel | Ergebnis |
|---|---|---|---|---|---|
| length | Text | length(s) | Anzahl der Zeichen eines Texts bzw. der Elemente einer Liste. | `"Köln".length()` | 4 |
| toUppercase | Text | toUppercase(s) | Großbuchstaben. | `"Straße".toUppercase()` | STRASSE |
| toLowercase | Text | toLowercase(s) | Kleinbuchstaben. | `"KÖLN".toLowercase()` | köln |
| toTitlecase | Text | toTitlecase(s) | Jedes Wort mit großem Anfangsbuchstaben, der Rest klein. | `"anna MÜLLER".toTitlecase()` | Anna Müller |
| trim | Text | trim(s) | Entfernt Leerzeichen, Tabs und Zeilenumbrüche am Anfang und Ende. | `"  Bonn ".trim()` | Bonn |
| strip | Text | strip(s) | Wie trim(). | `" Bonn".strip()` | Bonn |
| chomp | Text | chomp(s, ende) | Entfernt `ende`, wenn der Text damit endet. | `"Bericht.pdf".chomp(".pdf")` | Bericht |
| substring | Text | substring(s, von, bis?) | Teil eines Texts ab Position `von` (0 = erstes Zeichen) bis vor `bis`; negative Werte zählen vom Ende. | `"Hamburg".substring(0, 3)` | Ham |
| slice | Text | slice(s, von, bis?) | Wie substring(), auch für Listen. | `"Hamburg".slice(-4)` | burg |
| get | Text | get(s, von, bis?) | Ein Zeichen/Element (nur `von`) oder ein Bereich. Kurzform: s[von] bzw. s[von, bis]. | `"Hamburg"[0]` | H |
| indexOf | Text | indexOf(s, teil) | Position des ersten Vorkommens (0 = Anfang), -1 wenn nicht enthalten. | `"a,b,c".indexOf(",")` | 1 |
| lastIndexOf | Text | lastIndexOf(s, teil) | Position des letzten Vorkommens, -1 wenn nicht enthalten. | `"a,b,c".lastIndexOf(",")` | 3 |
| replaceChars | Text | replaceChars(s, zeichen, ersatz) | Ersetzt Zeichen einzeln: das n-te Zeichen aus `zeichen` durch das n-te aus `ersatz` (fehlt es, wird gelöscht). | `"Ärger".replaceChars("Ää", "Aa")` | Arger |
| reverse | Text | reverse(s) | Kehrt Text oder Liste um. | `"abc".reverse()` | cba |
| padLeft (ext) | Text | padLeft(s, länge, zeichen?) | Füllt links bis zur Länge auf (Standard: "0") — z. B. Postleitzahlen. | `"1067".padLeft(5)` | 01067 |
| padRight (ext) | Text | padRight(s, länge, zeichen?) | Füllt rechts bis zur Länge auf (Standard: Leerzeichen). | `"ab".padRight(4, ".")` | ab.. |
| split | Teilen & Verbinden | split(s, trenner, alleBehalten?) | Teilt Text in eine Liste — am Text `trenner` oder an einem /regulären Ausdruck/. Leere Teile fallen weg, außer `alleBehalten` ist true. | `"Köln; Bonn;;Aachen".split(/;\s*/)` | Köln, Bonn, Aachen |
| splitByLengths | Teilen & Verbinden | splitByLengths(s, n1, n2, …) | Teilt in Stücke fester Länge. | `"20240312".splitByLengths(4, 2, 2)` | 2024, 03, 12 |
| partition | Teilen & Verbinden | partition(s, teil, ohneTeil?) | Teilt am ersten Vorkommen von `teil` (Text oder /Regex/) in [davor, teil, danach]. | `"Max Muster".partition(" ")[2]` | Muster |
| rpartition | Teilen & Verbinden | rpartition(s, teil, ohneTeil?) | Wie partition(), aber am letzten Vorkommen. | `"a.b.c".rpartition(".")[0]` | a.b |
| join | Teilen & Verbinden | join(liste, trenner) | Verbindet die Elemente einer Liste zu Text. | `["Köln", "Bonn"].join(" / ")` | Köln / Bonn |
| ngram | Teilen & Verbinden | ngram(s, n) | Liste der Wortgruppen aus n aufeinanderfolgenden Wörtern. | `"a b c".ngram(2)` | a b, b c |
| contains | Suchen & Ersetzen | contains(s, teil) | true, wenn der Text `teil` (Text oder /Regex/) enthält. | `"Köln-Ehrenfeld".contains("Köln")` | true |
| startsWith | Suchen & Ersetzen | startsWith(s, anfang) | true, wenn der Text so beginnt. | `"https://x.de".startsWith("https")` | true |
| endsWith | Suchen & Ersetzen | endsWith(s, ende) | true, wenn der Text so endet. | `"bild.png".endsWith(".png")` | true |
| replace | Suchen & Ersetzen | replace(s, suche, ersatz) | Ersetzt alle Vorkommen von `suche` (Text oder /Regex/). Bei Regex stehen Gruppen als $1, $2 … im Ersatz. | `"2024-03-12".replace(/(\d+)-(\d+)-(\d+)/, "$3.$2.$1")` | 12.03.2024 |
| match | Suchen & Ersetzen | match(s, /regex/) | Passt der ganze Text auf den Ausdruck, die Liste seiner Gruppen (…), sonst null. | `"PLZ 50667".match(/(\D+) (\d+)/)[1]` | 50667 |
| find | Suchen & Ersetzen | find(s, teil) | Liste aller Treffer von `teil` (Text oder /Regex/). | `"Tel. 0221 123, 0228 456".find(/\d{4}/).join("+")` | 0221+0228 |
| fingerprint | Suchen & Ersetzen | fingerprint(s) | Vergleichsschlüssel wie in OpenRefine: klein, ohne Akzente und Satzzeichen, Wörter sortiert — „Müller, Anna“ = „anna MÜLLER“. | `"Müller, Anna".fingerprint()` | anna muller |
| ngramFingerprint | Suchen & Ersetzen | ngramFingerprint(s, n?) | Schlüssel aus Zeichengruppen (Standard n = 2) — findet auch Varianten ohne Leerzeichen. | `"ab-c".ngramFingerprint(2)` | abbc |
| phonetic | Suchen & Ersetzen | phonetic(s, verfahren) | Lautschlüssel: "cologne" (Kölner Phonetik, für Deutsch) oder "soundex". | `"Meier".phonetic("cologne") == "Mayr".phonetic("cologne")` | true |
| toNumber | Zahlen | toNumber(s) | Text als Zahl — im Zahlformat der Datei (deutsch: 1.234,56), ein Punkt als Dezimalzeichen geht auch. | `"1.234,5".toNumber() * 2` | 2469 |
| round | Zahlen | round(n, stellen?) | Rundet kaufmännisch; mit `stellen` auf Nachkommastellen (Erweiterung). | `round(2.345, 2)` | 2,35 |
| floor | Zahlen | floor(n) | Abrunden. | `floor(2.7)` | 2 |
| ceil | Zahlen | ceil(n) | Aufrunden. | `ceil(2.1)` | 3 |
| abs | Zahlen | abs(n) | Betrag. | `abs(-4)` | 4 |
| min | Zahlen | min(a, b) | Kleinere Zahl. | `min(3, 7)` | 3 |
| max | Zahlen | max(a, b) | Größere Zahl. | `max(3, 7)` | 7 |
| mod | Zahlen | mod(a, b) | Rest der Division (wie a % b). | `mod(17, 5)` | 2 |
| pow | Zahlen | pow(a, b) | a hoch b. | `pow(2, 10)` | 1024 |
| exp | Zahlen | exp(n) | e hoch n. | `round(exp(1), 3)` | 2,718 |
| ln | Zahlen | ln(n) | Natürlicher Logarithmus. | `round(ln(10), 2)` | 2,3 |
| log | Zahlen | log(n) | Zehnerlogarithmus. | `log(1000)` | 3 |
| sum (ext) | Zahlen | sum(liste) | Summe der Zahlen einer Liste. | `sum("1;2;3,5".split(";"))` | 6,5 |
| randomNumber | Zahlen | randomNumber(von, bis) | Zufällige ganze Zahl von … bis (einschließlich). | `randomNumber(5, 5)` | 5 |
| formatNumber (ext) | Zahlen | formatNumber(n, stellen, sprache?) | Zahl als Text mit festen Nachkommastellen und Tausenderpunkten; Sprache "de" (Standard) oder "en". | `formatNumber(1234.5, 2)` | 1.234,50 |
| toDate | Datum & Zeit | toDate(s, format?, …) | Text als Datum. Ohne Format werden 2024-03-12, 12.03.2024, 12/03/2024 und Zeitangaben erkannt; sonst Formate wie "dd.MM.yyyy" (mehrere möglich). | `"12.3.2024".toDate().toString("yyyy-MM-dd")` | 2024-03-12 |
| now | Datum & Zeit | now() | Aktuelles Datum und Uhrzeit. | `now() > "2020-01-01".toDate()` | true |
| datePart | Datum & Zeit | datePart(d, teil) | Teil eines Datums: "years", "months", "weeks", "days", "weekday" (Name), "hours", "minutes", "seconds". | `"2024-03-12".toDate().datePart("weekday")` | Dienstag |
| diff | Datum & Zeit | diff(d1, d2, einheit) | d1 minus d2 in der Einheit (years, months, weeks, days, hours, minutes, seconds). | `diff("2024-12-24".toDate(), "2024-12-01".toDate(), "days")` | 23 |
| inc | Datum & Zeit | inc(d, n, einheit) | Datum um n Einheiten (years, months, weeks, days, hours, minutes, seconds) verschieben. | `inc("2024-01-31".toDate(), 1, "months").toString("dd.MM.yyyy")` | 29.02.2024 |
| sort | Listen | sort(liste) | Sortiert eine Liste (Zahlen nach Wert, Text alphabetisch). | `[3, 1, 2].sort().join(",")` | 1,2,3 |
| uniques | Listen | uniques(liste) | Liste ohne doppelte Elemente (erste bleiben). | `["a", "b", "a"].uniques().join(",")` | a,b |
| inArray | Listen | inArray(liste, wert) | true, wenn der Wert in der Liste vorkommt. | `inArray(["Köln", "Bonn"], "Bonn")` | true |
| if | Prüfen & Steuern | if(bedingung, dann, sonst) | Wählt je nach Bedingung einen von zwei Werten. | `if("".length() == 0, "leer", "voll")` | leer |
| with | Prüfen & Steuern | with(ausdruck, name, ergebnis) | Speichert einen Zwischenwert unter `name`. | `with("a-b".split("-"), t, t[1] + t[0])` | ba |
| forEach | Prüfen & Steuern | forEach(liste, name, ausdruck) | Wendet den Ausdruck auf jedes Element an. | `forEach("a, b".split(","), x, x.trim().toUppercase()).join("\|")` | A\|B |
| forEachIndex | Prüfen & Steuern | forEachIndex(liste, i, name, ausdruck) | Wie forEach, mit Position i (ab 0). | `forEachIndex(["a", "b"], i, x, i + x).join(",")` | 0a,1b |
| forRange | Prüfen & Steuern | forRange(von, bis, schritt, name, ausdruck) | Wiederholt für Zahlen von … bis vor `bis`. | `forRange(1, 4, 1, n, n * n).join(",")` | 1,4,9 |
| filter | Prüfen & Steuern | filter(liste, name, bedingung) | Behält nur die Elemente, für die die Bedingung gilt. | `filter([1, 5, 9], x, x > 3).join(",")` | 5,9 |
| isBlank | Prüfen & Steuern | isBlank(x) | true bei null oder leerem/nur Leerzeichen enthaltendem Text. | `isBlank("  ")` | true |
| isNonBlank | Prüfen & Steuern | isNonBlank(x) | Gegenteil von isBlank. | `isNonBlank("x")` | true |
| isEmptyString | Prüfen & Steuern | isEmptyString(x) | true bei genau "". | `isEmptyString("")` | true |
| isNull | Prüfen & Steuern | isNull(x) | true bei null (z. B. kein Treffer bei match). | `isNull("x".match(/\d/))` | true |
| isNotNull | Prüfen & Steuern | isNotNull(x) | Gegenteil von isNull. | `isNotNull("x")` | true |
| isNumeric | Prüfen & Steuern | isNumeric(x) | true, wenn x eine Zahl ist oder sich als Zahl lesen lässt. | `isNumeric("12,5")` | true |
| isError | Prüfen & Steuern | isError(ausdruck) | true, wenn der Ausdruck einen Fehler ergibt. | `isError("abc".toNumber())` | true |
| coalesce | Prüfen & Steuern | coalesce(a, b, …) | Erster Wert, der nicht leer, null oder ein Fehler ist. | `coalesce("", "Ersatz")` | Ersatz |
| type | Prüfen & Steuern | type(x) | Typ des Werts: string, number, boolean, date, array, null. | `type("5".toNumber())` | number |
| toString | Umwandeln & Kodieren | toString(x, format?) | Als Text. Datum mit Format (z. B. "dd.MM.yyyy", "EEEE, d. MMMM yyyy"); Zahlen immer mit Punkt. | `"2024-03-12".toDate().toString("d. MMMM yyyy")` | 12. März 2024 |
| escape | Umwandeln & Kodieren | escape(s, art) | Maskieren für "html", "xml", "csv", "url" oder "javascript". | `"a & b".escape("html")` | a &amp; b |
| unescape | Umwandeln & Kodieren | unescape(s, art) | Rückgängig machen von escape — z. B. HTML-Entities wie &amp;auml; auflösen. | `"M&uuml;ller &amp; Co".unescape("html")` | Müller & Co |
| md5 | Umwandeln & Kodieren | md5(s) | MD5-Prüfsumme (hex). | `md5("a").substring(0, 8)` | 0cc175b9 |
| sha1 | Umwandeln & Kodieren | sha1(s) | SHA-1-Prüfsumme (hex). | `sha1("a").substring(0, 8)` | 86f7e437 |
| unicode | Umwandeln & Kodieren | unicode(s) | Liste der Unicode-Nummern der Zeichen. | `unicode("Ä").join(",")` | 196 |

Kategorien (Hilfe-Navigation, in dieser Reihenfolge): Text · Teilen & Verbinden · Suchen & Ersetzen ·
Zahlen · Datum & Zeit · Listen · Prüfen & Steuern · Umwandeln & Kodieren.

**Details, die nicht aus der Tabelle hervorgehen:**

- Index/Bereich (`get`, `substring`, `slice`, `s[i]`, `s[i, j]`, `s[i,]`): negative Indizes zählen vom
  Ende; Einzelindex außerhalb → null; Bereiche werden geclampt; `[i,]` = bis zum Ende; Index keine Zahl →
  „Index muss eine Zahl sein“. Funktioniert auf Text und Listen; auf null → null.
- `split`: leerer Trenner → einzelne Zeichen; Regex: leere Treffer überspringen.
- `splitByLengths`: hört auf, wenn der Text aufgebraucht ist.
- `partition`/`rpartition`: ohne Treffer `[s, "", ""]` (bzw. `[s, ""]` mit `ohneTeil`); mit `ohneTeil`
  nur `[davor, danach]`.
- `join`: null-Elemente auslassen; kein Array → „join braucht eine Liste“.
- `ngram`: ≤ n Wörter → ein Element mit allen Wörtern; n ≤ 0 → Fehler.
- `replace` mit leerem Suchtext → unverändert. `find` mit Text → so oft der Text, wie er vorkommt.
- `match`: verankert, ganzer Text muss passen; Gruppen ohne Treffer → null.
- `toNumber`: Zahl bleibt Zahl; sonst NumberParser der Datei, ersatzweise mit Punkt; Fehler „„x“ ist keine Zahl“.
- `round(x, n)`: **dezimal** runden: `decimal.Parse(x.ToString("G15", Invariant))`, dann
  `Math.Round(d, n, MidpointRounding.AwayFromZero)` (2.345 ist binär 2.34499… und ergäbe sonst 2.34).
- `mod`: b ≠ 0; `randomNumber`: von ≤ bis.
- `formatNumber`: 0–20 Stellen, Tausendertrenner, de (Vorgabe) oder en (Sprache beginnt mit „en“);
  Formatter cachen (pro Zelle neu anlegen kostet über Millionen Zeilen Sekunden).
- `toDate(s)`: Datum bleibt Datum; ohne Format DateParser der Datei; erstes Zusatzargument bool `true` =
  Monat zuerst (`en_US`-Regel), `false` = Tag zuerst; sonst Formatmuster nacheinander probieren (erst
  Dialektkultur, dann invariant); Fehler „„s“ ist kein Datum“ bzw. „„s“ passt zu keinem der Formate“.
  Tests: `"".toDate()` → Fehler „„“ ist kein Datum“; `"2024-03-12 08:05".toDate()` → „2024-03-12 08:05:00“;
  `"12/03/2024".toDate(true).toString("d.M.")` → „3.12.“; `"03.2024".toDate("MM.yyyy").toString("yyyy-MM-dd")` → „2024-03-01“.
- `now()`: lokale Zeit als UTC-naiver Wert (UTC + Offset), auf Sekunden abgerundet.
- Einheiten: year(s), month(s), week(s), day(s), hour(s)/h, minute(s)/min, second(s)/s/sec.
  `diff` = Anzahl **vollständiger** Einheiten (wie Calendar.dateComponents; Jahre/Monate kalendarisch,
  Wochen = Tage/7 abgeschnitten). `inc`: Monatsende wird geclampt (31.01. + 1 Monat = 29.02.2024).
- `datePart(d, "weekday")` → Wochentagsname in der Dialektsprache.
- `sort` mit GREL-Vergleich; `uniques` nach Typ+Text; `inArray` mit GREL-Gleichheit.
- `isBlank`: null oder Text nur aus Leerraum; andere Typen false. `isNonBlank` umgekehrt (andere Typen true).
- `toString`: Datum mit Format (Dialektkultur) oder Standard; Zahl **immer mit Punkt**; Liste als
  `[a, b]`; sonst Text.
- `escape`: html/xml `& < > " '` (→ `&#39;`); csv nur quoten, wenn `,` `"` `\n` `\r` enthalten;
  url: alles außer Buchstaben/Ziffern und `-._*` prozentkodieren, `%20` → `+`; javascript: `\` `"` `'`
  `\n` `\t` mit Backslash. `unescape` umgekehrt; html: `&#123;`, `&#x1F;` und benannte Entities
  (amp lt gt quot apos nbsp auml ouml uuml Auml Ouml Uuml szlig euro copy reg trade ndash mdash hellip
  laquo raquo bdquo ldquo rdquo lsquo rsquo eacute egrave aacute agrave ccedil deg sect; max. 10 Zeichen
  bis `;`), unbekannte bleiben stehen.
- `padLeft`/`padRight`: Länge > **100.000** → „padLeft: höchstens 100000 Zeichen“ (schützt die
  Live-Vorschau vor Tippfehlern wie 100000000000).

**Weitere Syntaxtests:** `value.trim().toUppercase()` (value „ köln “) → „KÖLN“; `1 + 2 * 3 - 4 / 2` → „5“;
`(1 + 2) * 3 % 4` → „1“; `7 / 2` → „3,5“; `value * 2` (value „1,5“) → „3“;
`!(1 < 2) || 3 >= 3 && "a" != 'b'` → „true“; `value[1, 3]` („Hamburg“) → „am“; `value[2,]` → „mburg“;
`value[-1]` → „g“; `"a\"b\n".length()` → „4“; `"x".replace(/X/i, "y")` → „y“;
`"a/b".split(/\//).join("-")` → „a-b“; `rowIndex + 1` (rowIndex 3) → „4“; `[1, [2, 3]].length()` → „2“;
Spalten: `[Strasse] + " " + [Hausnummer]` → „Domplatz 1“;
`round([einwohner gemeinde].toNumber() / 1000)` („1.084.831“) → „1085“; `[value].length()` (keine
Spalte „value“) → „1“. Fehler: `value.trim(` / `1 +` / `"offen` / `/(/` / `1 2` → Parserfehler;
`if(true, 1, 1 / 0)` → „1“; `false && (1 / 0)` → „false“. Englische Locale: `value.toNumber() * 2` mit
„1,234.5“ → „2469“; `7 / 2` → „3.5“.

### 13.5 GREL-Vorlagen (Menü „Vorlagen“ im GREL-Dialog)

| Gruppe | Titel | Ausdruck |
|---|---|---|
| Text | Leerzeichen bereinigen | `value.trim().replace(/\s+/, " ")` |
| Text | GROSSBUCHSTABEN | `value.toUppercase()` |
| Text | kleinbuchstaben | `value.toLowercase()` |
| Text | Wörter Groß Schreiben | `value.toTitlecase()` |
| Text | HTML-Entities auflösen (&amp;uuml; → ü) | `value.unescape("html")` |
| Text | Nur Ziffern behalten | `value.replace(/\D/, "")` |
| Text | Postleitzahl auf 5 Stellen | `value.trim().padLeft(5)` |
| Datum | Datum → 12.03.2024 | `value.toDate().toString("dd.MM.yyyy")` |
| Datum | Datum → 2024-03-12 (ISO) | `value.toDate().toString("yyyy-MM-dd")` |
| Datum | Datum → Jahr | `value.toDate().datePart("years")` |
| Datum | Datum → Wochentag | `value.toDate().datePart("weekday")` |
| Datum | Alter in Jahren | `diff(now(), value.toDate(), "years")` |
| Zahlen | Text → Zahl (Dateiformat) | `value.toNumber()` |
| Zahlen | Zahl → englisch (1234.56) | `value.toNumber().toString()` |
| Zahlen | Zahl → deutsch, 2 Stellen (1.234,56) | `formatNumber(value.toNumber(), 2)` |
| Zahlen | Runden auf 2 Stellen | `round(value.toNumber(), 2)` |
| Teilen & Extrahieren | Teil vor dem ersten Komma | `value.split(",")[0].trim()` |
| Teilen & Extrahieren | Letztes Wort | `value.trim().split(" ")[-1]` |
| Teilen & Extrahieren | Domain aus E-Mail | `value.partition("@")[2]` |
| Teilen & Extrahieren | Domain aus URL | `value.replace(/^\w+:\/\/(www\.)?/, "").split("/")[0]` |
| Teilen & Extrahieren | Letzter Pfadteil einer URL | `value.chomp("/").split("/")[-1]` |
| Vergleichen | Vergleichsschlüssel (Fingerprint) | `value.fingerprint()` |
| Vergleichen | Lautschlüssel (Kölner Phonetik) | `value.phonetic("cologne")` |
| Vergleichen | Leer → „k. A.“ | `if(isBlank(value), "k. A.", value)` |

---

## 14. App-Schicht

### 14.1 Start, Prozess, Fenster

- Start ohne Datei → sofort den **Öffnen-Dialog** zeigen (Viewer-App; kein leeres Dokument). Abbrechen
  ohne offenes Fenster → App beenden.
- Dateien über Kommandozeile, Explorer „Öffnen mit“, Drag & Drop aufs Fenster, Jump List / „Zuletzt
  verwendet“.
- **[Entscheidung]** Ein Prozess für alle Dokumente (Einzelinstanz per benanntem Mutex + Named Pipe,
  die weitere Pfade an die laufende Instanz schickt) – empfohlen, damit Einstellungen/Undo-Verhalten
  konsistent sind. Jedes Dokument bekommt ein eigenes Fenster (Original: macOS-Fenster mit Tabs).
- Fenster: 1100 × 700, min. 520 × 320, kaskadiert, Position/Größe merken. Titel:
  `<Dateiname>[*] – csv|and|me` (`*` = ungespeicherte Änderungen); importierte Arbeitsmappen zeigen
  den Namen ohne Endung.
- Dateizuordnungen (nur „Öffnen mit“, nicht als Standard erzwingen): .csv, .tsv, .tab, .txt, .xlsx,
  .xlsm, .ods, .xml.
- Beim Start und Beenden alte Exportkopien (> 1 h) löschen (Kap. 14.10).
- `Encoding.RegisterProvider(CodePagesEncodingProvider.Instance)` beim Start.

### 14.2 Dokument (`CsvDocument`)

**Öffnen:**

- Text: `TextSource` mit Fallback-Zeichensatz aus den Einstellungen; Dialekt = erkannt (Locale leer →
  „de_DE“); Speicherformat tsv, wenn Endung `.tsv`, sonst csv; **Schnellindex 5.000 Datensätze** →
  Modell → Fenster zeigen → Hintergrund-Vollindex (Statusleiste „Indiziere …“ mit Fortschrittsbalken).
  Nach dem Vollindex: Index im Provider austauschen, `SourceDidGrow`, Raster neu laden (Spalten neu
  aufbauen, wenn sich ihre Zahl geändert hat).
- Arbeitsmappen: Basis-Dialekt mit Systemlocale, erstes nicht-leeres Blatt, Kopfzeile erkennen, alle
  Zeilen laden (`ArrayRowProvider`).
- **Importierte Dateien (XLSX/ODS/XML) werden nie überschrieben:** nach dem Öffnen gilt das Dokument
  als „ohne Speicherort“ (`FilePath = null`), merkt sich `ImportedName` (ohne Endung) und
  `OriginalPath`. Strg+S öffnet deshalb „Speichern unter“ mit Vorschlag `<Name>.csv` **im Ordner des
  Originals**.

**Während des Indizierens (`IsIndexing`) gesperrt:** Zeilen löschen/einfügen/duplizieren, Sortieren,
Filter, Spaltenkopf-Doppelklick, Eintippen in die neue Zeile, Einfügen über das Tabellenende, Spalten
einfügen, Duplikate, GREL, KI, Teilen/Zusammenführen, IDs, Vergleich, Profil, „Nur diese Zeilen zeigen“.
Grund: Zeilenzustände würden später indizierte Zeilen nicht kennen; neue Quellindizes würden mit
später indizierten Zeilen kollidieren. Gesperrte Aktionen sind im Menü ausgegraut bzw. piepen.

**Importoptionen live (Inspektor):** Jede Änderung im Inspektor wird **250 ms entprellt** übernommen.
Gibt es Bearbeitungen (Edits, Struktur, Kopfzeilen), zuerst fragen: „Importoptionen ändern?“ – „Die Datei
wird neu eingelesen. Deine Änderungen an Zellen, Zeilen und Spalten gehen dabei verloren.“ [Neu
einlesen] [Abbrechen]. Neu einlesen → Modell neu, Widerrufen-Verlauf leeren, Dokument „unverändert“;
Abbrechen → Inspektor auf den alten Stand zurücksetzen. Ohne Edits sofort neu einlesen. Text: neuer
Provider (Schnellindex + Vollindex), das Speichern folgt dann der neuen Interpretation. Arbeitsmappe:
Blattwechsel bei sonst gleichem Dialekt → Kopfzeile für das neue Blatt neu erkennen. Spaltenbreiten
verwerfen. Fehler beim Einlesen → Meldung, Inspektor zurücksetzen. Menüpunkt „Erste Zeile ist
Kopfzeile“ (mit Häkchen) schaltet `HasHeader` über denselben Weg.

**Ändern mit Widerrufen** (alle Methoden registrieren die Umkehrung und einen Aktionsnamen):

| Methode | Aktionsname(n) |
|---|---|
| `SetCells([(row, col, value?)], name)` (Quellkoordinaten, null = Original) | Zelle bearbeiten, Inhalte löschen, Einfügen, Ersetzen, Alle ersetzen, GREL: …, KI: … |
| `SetHeader(col, title)` | Spaltentitel ändern |
| `SetRowState(state, sortKeys?, name)` | Zeile/Zeilen löschen, Sortieren, Sortierung aufheben, Duplikate löschen |
| `AppendRows(n)` | Zeile/Zeilen hinzufügen |
| `InsertRows(n, at, below)` | Zeile/Zeilen einfügen |
| `SetColumns(cols, name)` | Spalte(n) löschen, Spalte(n) einfügen, Spalte verschieben |
| `UndoGroup(name, body)` | mehrere als ein Schritt (z. B. Zeile hinzufügen = Anhängen + Wert) |

**Sortieren** ist widerrufbar und markiert das Dokument als geändert: Pipeline im Hintergrund laufen
lassen, dann alten Zustand wiederherstellen und den neuen über `SetRowState(new, keys, "Sortieren")`
setzen (damit Widerrufen den alten Zustand + alte Schlüssel kennt). Filter/Suche laufen über
`RunPipeline()` ohne Widerrufen (Statusleiste „Filtere …“/„Sortiere …“).

**Speichern:**

- Strg+S bei Textdateien: **überschreiben** im erkannten Dialekt (gleicher Zeichensatz, Trenner,
  Zeilenende, BOM); nach „Speichern unter“ mit dem dort gewählten Format/Dialekt.
- „Speichern unter …“ / „Exportieren …“ (Strg+Umschalt+E): eigener Dialog **[Windows]** (der
  Windows-Speichern-Dialog hat keine Zubehör-Ansicht): Format (5 Formate), bei Textformaten
  Trennzeichen (Komma ( , ), Semikolon ( ; ), Tabulator, Senkrechter Strich ( | )), Zeichensatz (Liste
  Kap. 6.2), Zeilenende, „Byte Order Mark (BOM)“ (nur bei UTF-8/16 aktiv), bei aktivem Filter „Nur
  gefilterte Zeilen“. Formatwechsel setzt Dialektvorgaben (Kap. 10.1) und die Dateiendung. Danach der
  normale `SaveFileDialog` mit passendem Filter. Alternative: `IFileSaveDialog` mit
  `IFileDialogCustomize` (Kombinationsfelder im System-Dialog) – aufwendiger, aber näher am Original.
- Nach „Speichern unter“ wird die neue Datei Ziel von Strg+S (Format + Dialekt übernehmen,
  `ImportedName` vergessen). „Exportieren“ ändert das Ziel nicht.
- XLSX und ≥ 1.048.576 Zeilen → vorher warnen (Kap. 10.4).
- Schreiben asynchron: **zuerst auf dem UI-Thread den Schnappschuss nehmen**, dann im Hintergrund
  schreiben (UI bleibt bedienbar). Bei Fehler Meldung.
- Gespeichert wird die **aktuelle Sortierung**, alle (auch ausgeblendete) Spalten, alle nicht gelöschten
  Zeilen; Filter blenden nur aus.
- **[Windows] Autosave:** Das Original nutzt macOS-„Autosave in place“. Unter Windows üblich:
  Änderungsmarke `*` und beim Schließen fragen „Änderungen an „x“ speichern?“ [Speichern] [Nicht
  speichern] [Abbrechen]. **[Entscheidung]** Optional eine Wiederherstellungskopie in
  `%LOCALAPPDATA%\CSVandMe\Recovery` (nie das Original anfassen).
- „Zurück zur gespeicherten Version“ (Datei-Menü): Datei neu lesen, Widerrufen leeren.

### 14.3 UndoManager

Stapel von Gruppen; jede Gruppe = Liste von Umkehr-Aktionen + Name. Umkehr registriert beim Ausführen
wieder ihre Umkehr (Redo). Verschachtelte Gruppen zählen als eine. Menütext „Rückgängig: <Name>“ /
„Wiederholen: <Name>“. Änderungszähler (für `*` und Rückfrage): +1 pro Aktion, −1 pro Rückgängig,
Speichern setzt die Marke. Verlauf leeren beim Neu-Einlesen.

### 14.4 Fensteraufbau

```
┌───────────────────────────────────────────────────────────────────────────┐
│ Menüleiste: Datei  Bearbeiten  Daten  Ansicht  Extras  Hilfe              │
├───────────────────────────────────────────────────────────────────────────┤
│ Symbolleiste: [Suchen & Ersetzen] [Filter zurücksetzen] ──── [LibreOffice] │
│               [Excel] [Exportieren]                         [Inspektor ⇥] │
├───────────────────────────────────────────────────────────┬───────────────┤
│ Suchleiste (ein-/ausblendbar)                             │ Inspektor     │
├────┬──────────────────────────────────────────────────────┤ (Import-      │
│ Nr │ Spaltenköpfe (Sortierpfeil, Filterknopf)             │  optionen,    │
├────┼──────────────────────────────────────────────────────┤  280–420 px,  │
│  1 │ Raster                                               │  anfangs zu)  │
│  2 │                                                      │               │
│  ＋│ (immer eine leere Zeile am Ende)                      │               │
├────┴──────────────────────────────────────────────────────┴───────────────┤
│ Statusleiste: Auswahl-Statistik … │ Busy │ Hinweis │ Zeilen · Spalten │ Format │
└───────────────────────────────────────────────────────────────────────────┘
```

Symbolleiste: Knöpfe „In LibreOffice öffnen“ und „In Excel öffnen“ zeigen das **echte App-Symbol**
(aus der gefundenen EXE), sonst ein generisches Symbol; deaktiviert, wenn die App fehlt.

### 14.5 Raster (`GridControl`) – das Herzstück der UI

Eigenes Control, das **nur die sichtbaren Zellen zeichnet** (WPF `FrameworkElement.OnRender` mit
`DrawingContext`, `GlyphRun`/`FormattedText` gecacht; kein Control/TextBlock pro Zelle). Muss bei
10 Mio. Zeilen flüssig scrollen. Vertikales Scrollen über Zeilenindex (keine Pixelhöhe von 10 Mio. × 21 px
in einen ScrollViewer packen – eigene ScrollBar mit Zeilen als Einheit).

**Maße und Darstellung**

- Schrift: Systemschrift mit tabellarischen Ziffern (Segoe UI, `Typography.NumeralAlignment=Tabular`),
  Größe aus Einstellungen (Vorgabe 12, 9–24). Zeilenhöhe = `ceil(size * 1.75)`.
- Zellen: Text links mit 5 px Einzug, rechts abgeschnitten mit „…“; mehrzeilige Werte einzeilig mit
  `" ⏎ "` statt Umbruch. **Rechtsbündig**, wenn ≥ 80 % der nicht-leeren Werte der ersten 40 Zeilen
  Zahlen sind.
- Ebenen pro Zelle (Reihenfolge): Suchtreffer (Gelb 45 %), Vergleichsunterschied (Blau 18 %),
  Auswahl (Akzent 16 %), **rotes Dreieck oben rechts (6 px) = bearbeitete Zelle**, Text, Cursorrahmen
  (2 px Akzent). Gitterlinien dezent (hell: Schwarz 9 %, dunkel: Weiß 10 %).
- Spaltenbreite initial: Titelbreite + 18 (Filterknopf) + 28, Werte der ersten 40 Zeilen (erste Zeile,
  max. 80 Zeichen) + 14; begrenzt 56–380. Breiten pro Quellspalte merken (bis zum Neu-Einlesen).
  Spalten: min. 36, max. 4000. „Spaltenbreiten anpassen“ misst die sichtbaren Zeilen neu.
- **Doppelklick auf den Spaltentrenner:** linke Spalte so breit wie ihr längster Text: die 30 längsten
  Werte (nach UTF-16-Länge) ermitteln, nur diese messen (Darstellung mit „⏎“) + 14, max. 1500; mind.
  Titelbreite + 18 + 18 (+13, wenn sortiert). Bis 100.000 Zeilen sofort, sonst im Hintergrund
  („Messe Spaltenbreite …“).
- Zeilennummern links als **feste Spalte**, die beim horizontalen Scrollen stehen bleibt. Breite =
  `ceil(max(3, Stellen der Zeilenzahl) * size * 0.62) + 16`. Markierte Zeilen: Akzent-Hintergrund und
  Akzent-Ziffern. Letzte Zeile zeigt „＋“.
- Spaltenkopf: Titel halbfett (`max(11, size − 0.5)`), rechts ein 18 px breiter Filterknopf (Chevron;
  bei aktivem Filter gefülltes Trichtersymbol in Akzentfarbe), Sortierpfeil ↑/↓ in Akzentfarbe vor dem
  Knopf. Ganze Spalte markiert → Kopf mit Auswahlfarbe.

**Die „neue Zeile“:** Das Raster hat immer **eine Zeile mehr** als Daten. Sie ist leer; Eintippen dort
legt eine neue Zeile an (ein Widerrufen-Schritt „Zeile hinzufügen“), darunter erscheint wieder eine
leere. **Jede Wert-/Auswahl-Hilfe muss sie ausschließen** (Zellwerte, markierte Zellen, Statistik,
Kopieren, GREL/KI-Ziele).

**Auswahl (`GridSelection`)** – zellbasiert wie in Tabellenkalkulationen:

- Liste von Rechtecken (`rows: a…b, cols: c…d`), Anker und Cursor.
- Klick: eine Zelle; Umschalt+Klick: Rechteck vom Anker; Strg+Klick: weiteres Rechteck; Ziehen erweitert
  (mit Autoscroll).
- Klick auf Spaltenkopf: ganze Spalte (Umschalt: Bereich vom Anker, Strg: hinzufügen).
- Klick/Ziehen auf Zeilennummern: ganze Zeilen (Umschalt/Strg wie oben).
- Strg+A: alles. Nach Strukturänderungen in gültige Grenzen bringen (`Clamp`); leer → A1.
- Hilfen: `RowSet`, `ColumnSet`, `CellCount`, `CoversFullColumns`.

**Tastatur** (Original-Verhalten, Windows-Abweichungen markiert):

| Taste | Wirkung |
|---|---|
| Pfeile | Cursor bewegen; mit Umschalt Auswahl erweitern |
| Strg+Pfeil | an den Rand springen (erste/letzte Zeile bzw. Spalte); mit Umschalt erweitern |
| Bild↑/Bild↓ | eine Seite |
| Pos1/Ende **[Windows]** | erste/letzte Spalte der Zeile; Strg+Pos1/Strg+Ende: erste/letzte Zelle (Original: erste/letzte Zeile) |
| Tab / Umschalt+Tab | nächste/vorige Spalte |
| Enter | Zelle bearbeiten; Umschalt+Enter: eine Zeile hoch |
| F2 **[Windows]** | Zelle bearbeiten (Excel-Gewohnheit) |
| Entf / Rücktaste | markierte Zellen leeren („Inhalte löschen“) |
| Esc | Suchleiste schließen |
| druckbares Zeichen | Bearbeitung beginnt mit diesem Zeichen (Cursor ans Ende) |

**Bearbeiten:** Ein einziges Overlay-`TextBox` über der Zelle (Schrift wie Raster, rechtsbündig bei
Zahlspalten). Enter: übernehmen und eine Zeile tiefer, und zwar in die **Startspalte** einer mit Tab
erfassten Zeile (Tab merkt sich die Startspalte; Enter springt dorthin zurück; andere Tasten vergessen
sie). Tab/Umschalt+Tab: übernehmen und nach rechts/links. Esc: verwerfen. Fokusverlust: übernehmen.
Unverändert → nichts registrieren. Eintrag in die neue Zeile (nicht leer) → `UndoGroup("Zeile
hinzufügen") { AppendRows(1); SetCells(...) }` (während des Indizierens: Piepton).

**Zwischenablage:**

- Kopieren: eine Zelle → Rohwert; sonst TSV (Kap. 10.3) des **umschließenden Rechtecks** aller
  Bereiche, Zellen außerhalb der Auswahl leer. Ausschneiden = Kopieren + Leeren.
- „Mit Spaltentiteln kopieren“ (Zeilen-Kontextmenü): Titelzeile + Block.
- Einfügen: Text mit Tab oder Umbruch → als TSV parsen (Indexer mit Tab-Dialekt, Quotes wie Excel);
  sonst ein Wert. Ein Wert in eine Auswahl aus mehreren Zellen → in **alle** markierten Zellen. Sonst
  ab Cursor; reicht die Tabelle nicht, **fehlende Zeilen anlegen** (`UndoGroup("Einfügen")`, gesperrt
  beim Indizieren); danach den eingefügten Block markieren. Ein Widerrufen-Schritt „Einfügen“.

**Spalten verschieben:** Kopf ziehen; das Modell **erst nach dem Drag** aktualisieren (asynchron,
„Spalte verschieben“) – im Original war Neuaufbau während der Move-Benachrichtigung instabil.

**Kontextmenüs:**

*Zelle:* Ausschneiden · Kopieren · Einfügen · Inhalte löschen ─ Zeile(n) löschen · Spalte(n) löschen ─
Aufsteigend sortieren · Absteigend sortieren ─ Nur „<Wert, max. 30 Zeichen…>“ zeigen · „<Wert>“
ausblenden · Filter entfernen ─ Umwandeln (GREL) … · KI-Anweisung …
(„Nur … zeigen“ setzt Filter `ist gleich` bzw. `ist leer`; „ausblenden“ nutzt `ColumnFilter.Hide`.)
Rechtsklick außerhalb der Auswahl wählt die Zelle vorher an.

*Spaltenkopf* (markiert die Spalte, falls nicht schon ganz markiert): Aufsteigend sortieren ·
Absteigend sortieren ─ Filtern … · Filter entfernen · Alle Filter entfernen ─ Spaltenprofil … ·
Umwandeln (GREL) … · KI-Anweisung … ─ Spalte teilen … · Spalten zusammenführen … · Durch IDs ersetzen
… · Spalte links einfügen · Spalte rechts einfügen ─ Spaltentitel bearbeiten … · Spalte(n) ausblenden
· [Ausgeblendete Spalten (n) ▸ Titel … ─ Alle einblenden] · Spalte(n) löschen

*Zeilennummer* (auf „＋“ nur „Einfügen“): Ausschneiden · Kopieren · Mit Spaltentiteln kopieren ·
Einfügen · Inhalte löschen ─ <n Zeilen> oberhalb einfügen · <n Zeilen> unterhalb einfügen · Zeile(n)
duplizieren · Zeile(n) löschen ─ Nur diese Zeile(n) zeigen · Zeile(n) exportieren … ─ Umwandeln (GREL) …
- Einfügen ober-/unterhalb: so viele leere Zeilen wie markiert (wie Excel), danach markiert.
- Duplizieren: Kopien direkt unter der letzten markierten Zeile (alle Spalten inkl. ausgeblendeter), ein
  Schritt.
- Nur diese Zeilen zeigen → `RowSubset` „Markierte Zeile“ / „n markierte Zeilen“.
- Exportieren → Kap. 14.9.

**Spaltenkopf-Doppelklick** (nicht innerhalb 5 px eines Trenners): Sortieren – Text A–Z, Zahl/Datum
**absteigend** (größte/neueste zuerst; Typ über `ColumnTyper`); ist genau diese Spalte schon einziges
Sortierkriterium → Richtung umkehren.

**Spalten einfügen:** links/rechts mit Titel „Neue Spalte“ (eindeutig: „Neue Spalte 2“ …), Spalte
markieren und – bei Kopfzeile – sofort „Spaltentitel bearbeiten“ öffnen. **Spaltentitel bearbeiten:**
kleiner Dialog mit Textfeld [Übernehmen] [Abbrechen] (nur mit Kopfzeile aktiv).

**Ausblenden:** markierte (oder angeklickte) Spalten; mindestens eine bleibt sichtbar; nicht
widerrufbar; „Alle Spalten einblenden“ im Ansicht-Menü; Statusleiste zählt sie.

**Löschen:** Zeilen (Strg+Entf), Spalten (Strg+Umschalt+Entf; nicht alle Spalten); danach Cursor auf
die nächste gültige Position.

**Schriftgröße:** Strg+Plus/Minus/0 → Einstellung 9–24 (Vorgabe 12); alle Fenster aktualisieren live.

### 14.6 Statistik in der Statusleiste

Ab **2 markierten Zellen**. ≤ 20.000 Zellen synchron, sonst nach 150 ms entprellt im Hintergrund
(„Berechne …“), abbrechbar; überlappende Bereiche nicht doppelt zählen; neue Zeile ausschließen.
`QuotedAsText` beachten.

Format (Zahlen in Systemlocale, 0–4 Nachkommastellen), Teile mit `"  ·  "`:
`Zellen N · gefüllt F (nur wenn ≠ N) · Zeichen · Wörter · Zahlen Z (nur wenn ≠ F) · Σ … · Ø … · Median …`
Zeichen/Wörter/Σ/Ø/Median einzeln abschaltbar (Einstellungen). Sind manche gefüllten Zellen keine Zahl
(`0 < Zahlen < gefüllt`), steht vor Σ/Ø/Median ein **oranges Warndreieck** und der Tooltip
„N gefüllte Zellen sind keine Zahl und fehlen in Summe, Durchschnitt und Median. Ist die Sprache im
Inspektor (Strg+Alt+I) richtig?“ (Einzahl: „1 gefüllte Zelle ist …“). Text ist markier-/kopierbar.

Rechts: Busy-Text mit Fortschrittsbalken (80 px) oder Spinner; `FilterNote` (Erklärung des RowSubset,
Akzentfarbe); Zeilen „1.234 Zeilen · 5 Spalten“ bzw. „12 von 1.234 Zeilen · 5 Spalten (2 ausgeblendet)“
(Akzentfarbe, wenn gefiltert; Zahlen mit deutschem Tausenderpunkt); Formatknopf mit
`Dialect.Summary` (Arbeitsmappe: „<Blatt> · Kopfzeile“ bzw. „ohne Kopfzeile“) – Klick öffnet/schließt
den Inspektor (Tooltip „Importoptionen anzeigen (Strg+Alt+I)“). Schrift 11 px.

### 14.7 Inspektor (Importoptionen) und Einstellungen

Inspektor = Live-Version des LibreOffice-Textimport-Dialogs (Abschnitte):

- **Blatt** (nur bei > 1 Blatt): Auswahl; Hinweis „Gespeichert und exportiert wird nur das gewählte Blatt.“
- **Import:** Zeichensatz (nur Text), Sprache (de_DE, de_AT, de_CH, en_US, en_GB, fr_FR, it_IT, es_ES,
  nl_NL, pl_PL, plus aktuelle, falls fremd; Anzeige lokalisierte Namen), „Ab Zeile: n“ (1–100.000),
  „Erste Zeile ist Kopfzeile“.
- **Trennoptionen** (nur Text): Art Getrennt | Feste Breite. Getrennt: Tabulator, Komma, Semikolon,
  Leerzeichen, Andere (Platzhalter „z. B. |“), Trennzeichen zusammenfassen, Leerzeichen entfernen,
  Texttrenner `"` | `'` | keiner. Feste Breite: „Spaltengrenzen“ (Platzhalter „z. B. 10, 25, 40“;
  Zahlen > 0, eindeutig, sortiert) + Hinweis „Zeichenpositionen, an denen eine neue Spalte beginnt.“
- **Weitere Optionen:** Felder in Anführung als Text (nur Text), Spezielle Zahlen erkennen (Datum/Zeit),
  Wissenschaftliche Notation erkennen; Hinweis „Beeinflusst Sortierung, Statistik und den Export nach
  XLSX/ODS.“
- **Beim Speichern** (nur Text): Zeilenende, BOM ja/nein; Hinweis „Strg+S schreibt die Datei in diesem
  Format zurück. Andere Formate über „Speichern unter …“ oder „Exportieren …“.“

Einstellungen (Extras → Optionen …, Strg+,), gespeichert in `%APPDATA%\CSVandMe\settings.json`:
Tabelle: Schriftgröße (9–24 pt); Öffnen: „Zeichensatz, wenn kein UTF-8“ (nur Einbyte-Zeichensätze;
Vorgabe Windows-1252) + Hinweis „UTF-8 und UTF-16 werden immer automatisch erkannt.“; Statistik in der
Statusleiste: Zeichen, Wörter, Summe, Durchschnitt, Median (alle an).

### 14.8 Dialoge

Alle modal am Dokumentfenster, deutsch, mit Kopf (Symbol, Titel, Untertitel mit Umfang) und Fuß
[Abbrechen] [Aktion] (Enter = Aktion, Esc = Abbrechen). Vorschau-Tabellen in Monospace,
leere Werte als „–“.

**AutoFilter-Popup** (Klick auf den Filterknopf oder Strg+Umschalt+L; 340 px breit; **Größe vor dem
Anzeigen festlegen** – im Original sprang das Popover sonst an den Fensterrand, als die Werteliste
nachlud; **unter dem Spaltenkopf am Raster verankern**):
Titel der Spalte · [↑ Aufsteigend] [↓ Absteigend] [✕ Sortierung aufheben, falls sortiert] (aktive
Richtung hervorgehoben) · „Mit Umschalt als weiteres Sortierkriterium.“ · Bedingung (Liste Kap. 9.4) +
Textfeld („Zahl“ bei Vergleichen, Zahl in **Systemlocale** lesen; ungültig → „Anwenden“ aus) ·
„Werte durchsuchen“ + [Alle] [Keine] · Werteliste mit Häkchen, Wert („(leer)“ grau) und Anzahl
(220 px hoch; lädt im Hintergrund mit Spinner; gekürzt → „Nur die häufigsten Werte werden angezeigt.“)
· [Filter entfernen] … [Anwenden]. Anwenden: `Excluded` nur im Ausschlussmodus; leere Textbedingung =
keine Bedingung.

**Suchleiste** (über dem Raster, schmal): [Suchen|Ersetzen]-Umschalter · Suchfeld („Suchen“ bzw.
„Regulärer Ausdruck“; Enter = weiter, Umschalt+Enter = zurück) · [‹] [›] · Umschalter „Regex“, „Aa“
(Groß/klein beachten), „Nur Auswahl“, Trichter (nur Trefferzeilen) · Trefferzahl · Meldung · [Fertig].
Ersetzen-Zeile: „Ersetzen durch“ (Platzhalter „z. B. $1“ bei Regex) · [Ersetzen] · [Alle ersetzen]
(Strg+Enter).
- Treffer im sichtbaren Bereich gelb hinterlegt.
- Trefferzahl entprellt 250 ms im Hintergrund über angezeigte Zeilen bzw. Auswahl: „Keine Treffer“,
  „1 Treffer“, „N Treffer“ (Vorkommen = Zellen), „N Treffer in M Zellen“, Zusatz „ in der Auswahl“.
  Neu bei jeder Änderung von Suche, Daten, Modell.
- Weitersuchen: zeilenweise ab Cursor mit Umlauf, leere Zellen überspringen, im Hintergrund; Treffer
  markieren; Meldung „Zeile N, <Spaltentitel>“ bzw. „Keine Treffer“.
- „Nur Auswahl“ **friert** die Auswahl beim Einschalten ein (Navigieren verändert ja die Auswahl); bei
  ≤ 1 Zelle: „Erst mehrere Zellen markieren“. Wird **nie automatisch** eingeschaltet (ein Kopfklick
  markiert eine ganze Spalte – Auto-Scope war verwirrend).
- Nur Trefferzeilen: setzt `Model.Search` (300 ms entprellt) und lässt die Pipeline laufen; mit „Nur
  Auswahl“ werden die markierten **Spalten** zur Suchspalte, der eingefrorene Bereich verfällt
  („Filter auf markierte Spalten“).
- Ersetzen: aktuelle Zelle (wenn im Bereich), dann weiter. Alle ersetzen: über angezeigte Zeilen bzw.
  Bereich im Hintergrund, Quellkoordinaten vorher auf dem UI-Thread auflösen, **ein** `SetCells`
  („Alle ersetzen“); Meldung „N Zellen ersetzt“.
- Schließen: Hervorhebung weg, „nur Trefferzeilen“ aus.

**Spalte teilen:** Trennen an Komma | Semikolon | Leerzeichen | Tabulator | Senkrechter Strich | | Eigener
Text | Regulärer Ausdruck (Feld, Monospace) · „Höchstens n Teile“ (2–20, „Rest bleibt im letzten“) ·
„Leerzeichen um die Teile entfernen“ · „Titel der neuen Spalten“ (Vorgabe Spaltentitel → „Titel 1 … n“)
· „Originalspalte danach entfernen“ · Vorschau 8 Zeilen (Vorher | Teil 1 … max. 6 Spalten) · „Ergibt n
neue Spalten.“ / Fehler bei > 50. Trenner wird aus den ersten 200 Werten geraten (`;` > `,` > `|` > Tab
> Leerzeichen). Volle Berechnung im Hintergrund über **alle** Zeilen (`AllRowsInOrder`, auch
weggefilterte). Aktion [Teilen].

**Spalten zusammenführen:** Spaltenliste mit Häkchen und ↑/↓ zum Ordnen (vorausgewählt: mehrere
markierte Spalten) · Trenner (Vorgabe Leerzeichen; Hinweis „Ein Leerzeichen“/„Ohne Trenner“/„„x““) ·
„Leere Werte weglassen“ · Titel (Vorgabe „A + B“; leer → „Zusammengeführt“) · „Originalspalten
entfernen“ · Vorschau 8 Zeilen · [Zusammenführen] (ab 2 Spalten). Neue Spalte rechts der am weitesten
rechts gewählten.

Teilen/Zusammenführen/IDs werden über `ApplyColumnBuild` angewendet: neue Spalten (eindeutige Titel)
einfügen, nicht-leere Werte setzen, ggf. Quellspalten entfernen – **ein Widerrufen-Schritt** – und die
neuen Spalten markieren.

**Spalte umwandeln (GREL)** (Strg+Alt+U; Ziel = genau die markierten Zellen, je Spalte ein Ziel):
Kopf „Spalte umwandeln (GREL)“, „Spalte „X“ · N Zellen“ bzw. „k Spalten · N Zellen“ · mehrzeiliges
Ausdrucksfeld (Monospace) · Menüs „Vorlagen“ (Kap. 13.5) und „Spalte einfügen“ (fügt `[Titel]` ein) ·
?-Knopf öffnet GREL-Hilfe · „Bei Fehlern“: Originalwert behalten | Zelle leeren | Fehlermeldung
eintragen (`#FEHLER: …`) · „Ergebnis in neue Spalte“ + Titel (nur bei einer Zielspalte; Vorgabe
„<Titel> (neu)“) · Parserfehler rot · Vorschau 8 Zeilen (Vorher → Nachher, Fehler „⚠︎ Meldung“) ·
Zähler „N von M Zellen ändern sich · k Fehler (z. B. …)“.
Parsen **250 ms entprellt**; volle Auswertung im Hintergrund parallel (Blöcke 16.384, ein Evaluator je
Block), Ergebnis für „Übernehmen“ zwischenspeichern (Schlüssel: Ausdruck + Fehlermodus + neue Spalte).
Nur geänderte Zellen werden übernommen; Aktionsname „GREL: <Ausdruck, max. 40 Zeichen…>“. Neue Spalte:
`UndoGroup { InsertColumn(nach Ziel, Titel); SetCells(...) }` und markieren. Richtwert: 500.000 Zeilen
≈ 1 s.

**Duplikate suchen** (Strg+Umschalt+D): Spaltenliste mit Häkchen + [Alle] [Keine] (vorausgewählt:
markierte ganze Spalten, sonst alle) · Vergleich (3 Arten) · „Groß-/Kleinschreibung ignorieren“ ·
„Leerzeichen ignorieren“ · „Leere Zeilen nicht als Duplikat“ · bei Filter „Nur angezeigte Zeilen
(Filter)“ · [Suchen]. Ergebnis: „N Zeilen wiederholen eine frühere Zeile — G Gruppen, M Zeilen
betroffen.“ (Einzahlformen) bzw. „Keine Duplikate gefunden.“; Tabelle der größten Gruppen (Anzahl×,
Werte); „Die n größten Gruppen.“ · Export: „Alle betroffenen Zeilen (mit erstem Vorkommen)“ | „Nur
Wiederholungen“ + [Exportieren …] · [Wiederholungen löschen] (erstes Vorkommen bleibt; ein Schritt
„Duplikate löschen“). Änderung einer Option verwirft das Ergebnis.

**Spaltenprofil** (Strg+Alt+P): Spaltenauswahl oben · Kennzahlen-Raster (Typ Zahl/Datum/Text, Gefüllt
n (p %), Leer, Verschiedene Werte [„ · alle eindeutig“], bei Zahl Minimum/Maximum/Summe/„Mittelwert /
Median“, Länge „min–max, Ø x“, Als Zahl lesbar %, Als Datum lesbar %) · **Auffälligkeiten** (Titel —
n Zeilen, Erklärung, „z. B. „…““, [Beheben mit GREL …] wenn Vorschlag, [Zeilen zeigen]) bzw. „Keine
gefunden.“ · **Häufigste Werte** (Klick filtert danach; Anzahl · Prozent) · Hinweis „Klick auf einen
Wert filtert danach, „Zeilen zeigen“ blendet alle anderen aus.“ Rechnet über die gefilterte Sicht, sonst
alle Zeilen, im Hintergrund. „Zeilen zeigen“ → `RowSubset` mit Titel der Auffälligkeit; „Beheben“ →
GREL-Dialog mit Vorschlag über alle angezeigten Zeilen der Spalte.

**Mit Datei vergleichen:** Datei wählen (CSV/TSV/TXT/XLSX/ODS/XML) → laden im Hintergrund → Dialog:
Tabelle der **gleich benannten** Spalten mit Häkchen „Schlüssel“ und „Vergleichen“ (Schlüssel
vorgeschlagen, wenn Titel `id`, `nr`, `nummer`, `schlüssel`, `key`, `kennung`, `ags`, `code` ist oder
mit `_`/Leerzeichen so endet bzw. `x_` beginnt; Schlüssel wird nicht verglichen); „Nur hier: …“, „Nur
dort: …“; keine gemeinsamen → Meldung. Optionen Trim, Groß/klein. [Vergleichen] → Zähler (unverändert,
geändert (Zellen), nur hier, nur dort), Warnung bei doppelten Schlüsseln („Schlüssel nicht eindeutig: a
doppelte hier, b dort — in Reihenfolge zugeordnet.“), Liste der Änderungen (Schlüssel, Spalte, Hier,
Dort) · [Bericht exportieren …] · [Neue Zeilen exportieren …] (Zeilen nur in der anderen Datei, deren
Spalten) · [Unterschiede markieren] → geänderte Zellen blau, **Tooltip „In der verglichenen Datei:
<Wert>“** („(leer)“), RowSubset = geänderte + nur hier vorhandene Zeilen, Titel „Unterschiede zu
„<Datei>““. Menü „Vergleichsmarkierungen entfernen“ hebt das auf.

**Durch IDs ersetzen / IDs auflösen:** Kap. 12.6. Dialogtexte: Titel „Durch IDs ersetzen“, Erklärung
„Die gewählten Spalten werden durch eine ID-Spalte ersetzt. Gleiche Wertekombinationen bekommen
dieselbe ID. Die Zuordnung wird als Schlüsseldatei gespeichert.“, „Zu ersetzende Spalten“, „ID-Spalte“,
„IDs sehen so aus: ID-7K3QX9AB“, „Schlüsseldatei“: „Wird im nächsten Schritt neu angelegt.“ /
„Fortführen: „datei“ (n IDs)“ + [Neue Schlüsseldatei anlegen] / [Bestehende fortführen …], Warnhinweis
„Das ist eine Pseudonymisierung: Mit der Schlüsseldatei lassen sich die Daten wieder zuordnen – sie darf
nicht mitgegeben werden. Prüfe auch die übrigen Spalten …“, [Ersetzen und Schlüssel speichern …].

### 14.9 Zeilen exportieren

Für Duplikate, ausgewählte Zeilen, Vergleichsbericht: Speichern-Dialog mit Typen CSV/TSV/XLSX/ODS,
Vorschlag „<Dokumentname> – <Zusatz>.csv“ (Zusatz: „Duplikate“, „Auswahl“, „Unterschiede“, „neu in
<Datei>“). Format nach Endung. Nur **sichtbare** Spalten mit passenden Titeln (`Header(viewCol)`, nicht
`HeaderTitles`, das enthält auch ausgeblendete). Meldung „N Zeilen nach „datei“ exportiert.“ bzw.
„Export fehlgeschlagen: …“.

### 14.10 In Excel / LibreOffice öffnen

- App finden **[Windows]**: Registry `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\excel.exe`
  bzw. `soffice.exe` (auch HKCU, 32-Bit-Ansicht), sonst Standardpfade (`%ProgramFiles%\LibreOffice\program\soffice.exe`).
  Menüpunkt/Knopf deaktiviert, wenn nicht gefunden.
- Unverändertes XLSX/ODS → Original direkt öffnen. Sonst Kopie exportieren: Excel → **XLSX**,
  LibreOffice → **ODS** (beide lesen CSV oft falsch) nach `%LOCALAPPDATA%\CSVandMe\Exports\<GUID>\<Name>.<ext>`
  im Hintergrund („Exportiere für Excel …“), dann mit der App öffnen.
- Kopien enthalten die ganze Tabelle (evtl. Personendaten): beim Start und Beenden alles löschen, was
  **älter als 1 h** ist (jüngere könnten noch geöffnet sein).

### 14.11 Hilfe

Hilfefenster (F1; Umschalt+F1 = GREL-Grundlagen) mit Seitenleiste, Suchfeld (filtert über allen Text)
und Seiten aus Blöcken (Absatz, Überschrift, Code, Aufzählung, Tastenkürzel-Tabelle, Beispiel mit
Schritten). Abschnitte und Symbole:
Überblick · Öffnen & Importieren · Ansehen & Sortieren · Filtern · Suchen & Ersetzen · Bearbeiten ·
Spalten · Spaltenprofil · Duplikate · Dateien vergleichen · IDs statt Personendaten · KI-Anweisung ·
Speichern & Exportieren · Tastenkürzel · GREL – Grundlagen · (je GREL-Kategorie eine Seite, **aus der
Funktionstabelle generiert**: Signatur, Beschreibung, Beispiel → Ergebnis, „Erweiterung“-Marke) ·
GREL-Vorlagen.
Inhalt: aus den Kapiteln dieser Anleitung in Nutzersprache formulieren; Beispiele mit Schritten (z. B.
„Strg+H, „Regex“ einschalten …“, „Strg+Umschalt+D, nur „Organisation“ und „Ort“ anhaken, Vergleich
„Unscharf““). Auf der Speichern-Seite erwähnen: CSV-Formel-Injection (`=`, `+`, `-`, `@` am Zellanfang)
wird **nicht** verändert, Werte werden verbatim gespeichert – vorsichtig mit fremden Dateien in Excel.
Menü-Aktionen heißen `Csv…` (im Original wurde `showHelp:` von AppKit abgefangen – unter WPF Commands
eindeutig benennen).

### 14.12 Kommandozeile (Konvertieren, Benchmark)

Eigene Konsolen-EXE `csvandme-cli.exe` (eine WinExe hat keine Konsole). Zusätzlich die Umgebungsvariablen
des Originals unterstützen:

```
CSVANDME_CONVERT=eingabe.xlsx CSVANDME_CONVERT_OUT=ausgabe.csv [CSVANDME_CONVERT_FORMAT=csvExcelGerman] [CSVANDME_BENCH=1]
csvandme-cli convert eingabe.xlsx ausgabe.csv [--format csv|csvExcelGerman|tsv|xlsx|ods] [--bench]
```

Benchmark gibt Zeiten aus: „Mappen + Erkennen (<Summary>)“, „Erste Zeilen“, „Vollständig indiziert (N
Datensätze)“, „Sortieren Spalte 1/2“, „Volltextsuche“ (Suche nach einem nicht vorhandenen Text),
„Schreiben“. Fehler → stderr „Fehler: …“, Exit 1.

---

## 15. KI-Anweisung unter Windows

### 15.1 Was die Funktion tut (unverändert übernehmen)

Strg+Alt+K (Menü Daten, Spaltenkopf- und Zell-Kontextmenü): eine Anweisung in eigenen Worten wirkt auf
**genau die markierten Zellen** (eine Zelle, Bereich, ganze Zeilen/Spalten, mehrere Bereiche). Erst
Vorschau (8 Zeilen), dann „Übernehmen“ (ein Widerrufen-Schritt „KI: <Anweisung…>“). **Das Modell plant
nur**; ausgeführt wird deterministisch mit `ColumnTransformer` (Kap. 12.7) – schnell auch bei Millionen
Zeilen. Nur „pro Zelle“ (übersetzen, korrigieren, kategorisieren …) fragt das Modell je
**verschiedenem** Wert.

### 15.2 Plattform **[Entscheidung]**

Apple Intelligence gibt es unter Windows nicht. Das Datenschutzversprechen („läuft lokal, keine Daten
verlassen den Rechner“) muss bleiben. Empfehlung:

1. Schnittstelle `ILocalLanguageModel { Availability; Task<T> GenerateJson<T>(instructions, prompt,
   jsonSchema, options, ct); Task<string> Generate(...) }`.
2. Provider A (empfohlen): **Ollama** auf `http://localhost:11434` (Nutzer installiert Ollama und ein
   Modell, z. B. ein 3–8B-Instruct-Modell). Strukturierte Ausgabe über den `format`-Parameter mit
   JSON-Schema; `temperature: 0` für Planung. Nur `localhost` zulassen. HTTP über `HttpClient` (BCL).
3. Provider B (optional): Windows AI APIs / Phi Silica auf Copilot+-PCs (benötigt Windows App SDK –
   externe Abhängigkeit, deshalb optional).
4. Kein Provider verfügbar → Dialog zeigt den Grund statt Eingabefeld, z. B. „Kein lokales KI-Modell
   gefunden. Installiere Ollama (ollama.com) und ein Modell, dann erneut versuchen.“; Fußzeile „Läuft
   lokal auf diesem PC“.

### 15.3 Planung (Prompt und Schema)

Systemanweisung (deutsch, wörtlich übernehmen):

```
Du bist Teil eines Tabelleneditors. Der Nutzer gibt eine Anweisung für eine oder mehrere Spalten. Wähle die passende Operation:
- anonymize: personenbezogene Daten unkenntlich machen (Namen, E-Mails, Telefonnummern …).
- fillFromList: Zellen mit zufälligen Beispielwerten füllen (Tiernamen, Städte, Vornamen …).
- constant: alle Zellen auf einen festen Wert setzen.
- expression: Text nach festen Regeln umbauen (Datum umformatieren, Teil herausziehen, Präfix entfernen, rechnen). Schreibe einen GREL-Ausdruck wie in OpenRefine, z. B. value.toDate().toString("dd.MM.yyyy"), value.split(",")[0].trim(), value.replace(/^Dr\.\s*/, ""), value.partition("@")[2], value.toNumber() * 2, value.substring(0, 5). Gib in expectedFirstResult an, wie der erste Beispielwert danach aussieht.
- changeCase: Groß- oder Kleinschreibung.
- trim: überflüssige Leerzeichen entfernen.
- perCell: nur wenn jeder Wert inhaltlich verstanden werden muss (übersetzen, korrigieren, kategorisieren, umformulieren).
Werte dürfen aus anderen Spalten stammen (Seitentitel aus einer URL, Domain aus einer E-Mail …): nenne diese Spalten in inputColumns. Die Operation bekommt dann den Wert der Eingabespalte und schreibt das Ergebnis in die Zielspalte. Etwas daraus abzuleiten ist meist perCell, bei einer festen Regel expression.
Fülle nur die Felder, die zur gewählten Operation gehören.
```

Prompt:
```
Anweisung: <Anweisung>
Zielspalte „<Titel>“, Beispielwerte: „w1“, „w2“, … (bis 12 verschiedene, je max. 80 Zeichen; leer → (leer))   [max. 4 Zielspalten]
Eingabespalte „<Titel>“, Beispielwerte: … (bis 6)                                                            [max. 4]
Weitere Spalten: „T1“ („a“, „b“), „T2“ (…), …                                                                [max. 15, je 2 Beispiele]
```
Beispielwerte: verschiedene, nicht-leere Werte aus den ersten 500 markierten Zeilen.

JSON-Schema `PlannedOperation` (Feldbeschreibungen als `description` übernehmen):
`kind` (enum anonymize, fillFromList, constant, expression, changeCase, trim, perCell),
`summary` („Ein kurzer deutscher Satz für den Nutzer, was passiert“), `label?` (nur anonymize: deutsche
Bezeichnung in der Einzahl, z. B. Person, Kunde, Firma, Ort), `listTopic?` (nur fillFromList: welche Art
von Werten), `unique?`, `constant?`, `expression?` (GREL, der den Zellwert `value` umformt),
`expectedFirstResult?`, `letterCase?` (upper/lower/capitalized), `instruction?` (nur perCell),
`inputColumns?` (max. 4 Titel). **Kein freies Titelfeld ins Schema** (im Original lief ein
`resultTitle` endlos weiter: „Veranstaltungen | Veranstaltungen …“, 70 s) – der Titel kommt aus
`SuggestedColumnTitle`. Jede Anfrage mit Token-Obergrenze (Planung 600, Liste 500, Stapel 1200,
Einzelwert 200).

### 15.4 Auswertung des Plans (gelernt am kleinen Modell – übernehmen)

- **Eingabespalten:** In der Anweisung genannte Spaltentitel (`MentionedColumns`) sind die **einzigen**
  Eingaben. Nur wenn keine genannt ist, darf das Modell **eine** aus `inputColumns` wählen (sonst nimmt
  es ungefragt fremde Spalten wie `lastmod` dazu).
- Nennt die Anweisung die **markierte Spalte selbst** („Titel aus der URL in loc“, loc markiert) und es
  gibt genau eine Zielspalte → automatisch „Ergebnis in neue Spalte“ einschalten.
- Eingabewert je Zeile (`AIJob.Input`): keine Eingabe → Wert der Zielzelle; eine → deren Wert; mehrere →
  „Titel: Wert | Titel: Wert“ (alle leer → ""). Ist „neue Spalte“ an und keine Eingabe genannt, liest die
  KI die markierte Spalte. Bei neuer Spalte gilt der alte Zielwert als leer.
- Leere Zielspalte ohne Eingabe und weder fill noch constant → Fehler „Die markierte Spalte ist leer.
  Nenne die Spalte, aus der die Werte kommen sollen, z. B. „… aus Spalte loc“.“
- **anonymize:** Das Modell wählt fast immer „mask“ → Stil nur aus `Requested(instruction)`, sonst
  `Suggested(samples)`. Label Vorgabe „Person“. Stil im Dialog umstellbar (ohne neue KI-Anfrage).
- **fillFromList:** Wertelisten in **Runden à 20** erzeugen (lange Listen bricht das kleine Modell ab),
  max. 4 Runden bis ≥ 50 Werte, ab Runde 2 „Nicht verwenden: …“ anhängen, Duplikate (klein) entfernen,
  `temperature 0.9`. Prompt „Erzeuge 20 verschiedene Werte: <Thema>“, Systemanweisung „Du erzeugst
  Beispieldaten für Tabellen. Antworte auf Deutsch, wenn nichts anderes verlangt ist.“ Leer → „Die KI
  hat keine Werte erzeugt. Bitte genauer beschreiben.“ `unique` nur, wenn die Anweisung „eindeutig“,
  „einmal“, „unterschiedlich“, „verschieden“ oder „unique“ enthält (das Modell deutet „zufällig“ als
  eindeutig).
- **expression:** GREL parsen; nur bei ≤ 1 Eingabe; am ersten Beispielwert gegen `expectedFirstResult`
  prüfen (`SameResult`: getrimmt gleich oder als Zahl gleich – Datei-Locale oder Punkt, relative
  Toleranz 1e-9). Passt → Operation `expression`. Passt nicht → **pro Zelle** ausführen, Ausdruck aber
  trotzdem anzeigen mit Knopf „Im GREL-Editor bearbeiten“ (öffnet den GREL-Dialog mit diesem Ausdruck).
  Regexe des Modells sind oft falsch, Daten/Zahlen sogar pro Zelle unzuverlässig – **die Vorschau ist
  die Absicherung**. Das Modell erfindet manchmal Funktionen (`shift()`).
- **perCell:** Werte in **Stapeln à 12**, jeder Stapel in einer **frischen Sitzung** (kleines
  Kontextfenster), Antwort-Schema `{ results: string[] }` („Genau ein Ergebnis je Eingabewert, in
  derselben Reihenfolge“). Passt die Anzahl nicht → die Werte des Stapels einzeln nachfragen.
  Systemanweisung: „Du bearbeitest Zellen einer Tabelle. [Die Werte stammen aus der Spalte „X“ (und
  „Y“).] Wende diese Anweisung auf jeden Wert einzeln an: <Anweisung>\nGib nur das Ergebnis zurück, ohne
  Erklärung. Ist für einen Wert nichts zu tun, gib ihn unverändert zurück.“ Prompt „Werte:\n1. …\n2. …“.
  Obergrenze **10.000 verschiedene Werte** (sonst „Mehr als 10.000 verschiedene Werte sind zu viele für
  die Bearbeitung pro Zelle. Bitte weniger Zeilen markieren oder vorher filtern.“). Fortschritt „n von m
  Werten bearbeitet · noch wenige Sekunden / noch etwa k Min.“. Ergebnis als `mapping`.
- Seed je Spalte: `seed ^ (sourceCol * 0x9E3779B9)` (ulong, Überlauf erlaubt); Basis-Seed zufällig pro
  Dialog.
- Fehlermeldungen übersetzen (abgelehnt/Inhaltsschutz, Sprache nicht unterstützt, Anfrage zu lang,
  sonst „KI: <Meldung>“).

### 15.5 Dialog

Kopf „KI-Anweisung“, Umfang · Eingabefeld (1–3 Zeilen, „Was soll mit den Zellen passieren?“) · Hinweis
„Andere Spalten einfach beim Namen nennen, z. B. „Seitentitel aus der URL in Spalte loc“.“ ·
Beispiel-Knöpfe „Anonymisieren“, „Mit zufälligen Tiernamen füllen“, „In Großbuchstaben“, „Ins Englische
übersetzen“ (setzen Text und starten Vorschau) · „Ergebnis in neue Spalte:“ + Titel · Fehler rot ·
Phasen: plant („KI plant …“), läuft (Balken + Zähler), wendet an · Zusammenfassung des Modells,
Stil-Auswahl bei Anonymisieren, Detailzeile (z. B. „Gleiche Werte bekommen dasselbe Ergebnis, leere
Zellen bleiben leer.“, „Werteliste (n): a, b, … “, „Die KI hat dafür einen GREL-Ausdruck geschrieben und
am ersten Wert geprüft.“) · Vorschau-Tabelle („Vorher“ bzw. „Aus „Spalte““ → Nachher) · [Abbrechen]
[Vorschau]/[Übernehmen]. Änderung der Anweisung nach einer Vorschau verwirft den Plan (nie versehentlich
einen alten Plan übernehmen).

---

## 16. Begriffe, Texte, Tastenkürzel (Windows-Deutsch)

### 16.1 Begriffe

| macOS-Original | Windows |
|---|---|
| Ablage | Datei |
| Sichern / Sichern unter | Speichern / Speichern unter |
| Darstellung | Ansicht |
| Einstellungen (⌘,) | Extras → Optionen … (Strg+,) |
| Widerrufen | Rückgängig |
| CSVandMe beenden | Beenden (Datei-Menü, Alt+F4) |
| Über csv\|and\|me | Hilfe → Über csv\|and\|me |
| ⌫ (Zellen leeren) | Entf |

### 16.2 Menüs

- **Datei:** Öffnen … · Zuletzt verwendet ▸ (+ „Liste leeren“) ─ Speichern · Speichern unter … ·
  Zurück zur gespeicherten Version ─ Exportieren … ─ In LibreOffice öffnen · In Excel öffnen ─ Schließen · Beenden
- **Bearbeiten:** Rückgängig · Wiederholen ─ Ausschneiden · Kopieren · Einfügen · Löschen · Alles
  auswählen ─ Zeilen löschen · Spalten löschen ─ Zeilen oberhalb einfügen · Zeilen unterhalb einfügen ·
  Zeilen duplizieren ─ Spaltentitel bearbeiten … · Spalte links einfügen · Spalte rechts einfügen ─
  Filter entfernen · Alle Filter entfernen ─ Suchen ▸ (Suchen … · Suchen und ersetzen … · Weitersuchen ·
  Rückwärts suchen)
- **Daten:** Aufsteigend sortieren · Absteigend sortieren · Sortierung aufheben ─ Filter für Spalte … ·
  Alle Filter entfernen ─ Spaltenprofil … · Duplikate suchen … · Mit Datei vergleichen … ·
  Vergleichsmarkierungen entfernen ─ Spalte teilen … · Spalten zusammenführen … · Spalte umwandeln (GREL)
  … · KI-Anweisung … ─ Durch IDs ersetzen … · IDs auflösen … ─ Erste Zeile ist Kopfzeile (Häkchen) ·
  Importoptionen …
- **Ansicht:** Symbolleiste einblenden ─ Schrift vergrößern · Schrift verkleinern · Originalgröße ·
  Spaltenbreiten anpassen ─ Spalten ausblenden · Alle Spalten einblenden ─ Vollbild
- **Extras:** Optionen …
- **Hilfe:** csv|and|me-Hilfe · GREL-Ausdrücke ─ Über csv|and|me

Menüpunkte werden wie im Original **kontextabhängig aktiviert** (Auswahl vorhanden, Zeilen > 0, nicht
beim Indizieren, Filter aktiv, Kopfzeile vorhanden für „Spaltentitel bearbeiten“, App installiert …).

### 16.3 Tastenkürzel

AltGr = Strg+Alt auf deutschen Tastaturen: Kürzel mit Strg+Alt+Q/E/M/2/3/7/8/9/0/ß/+/< vermeiden;
**Strg+Alt+Entf ist reserviert**.

| Aktion | macOS | Windows |
|---|---|---|
| Öffnen / Speichern | ⌘O / ⌘S | Strg+O / Strg+S |
| Speichern unter | ⌥⇧⌘S | Strg+Umschalt+S |
| Exportieren | ⇧⌘E | Strg+Umschalt+E |
| In LibreOffice / Excel öffnen | ⌥⌘L / ⌥⌘X | Strg+Alt+L / Strg+Alt+X |
| Importoptionen | ⌥⌘I | Strg+Alt+I |
| Suchen / Suchen und ersetzen | ⌘F / ⌥⌘F | Strg+F / Strg+H |
| Weitersuchen / rückwärts | ⌘G / ⇧⌘G | F3 / Umschalt+F3 |
| Alle ersetzen (in der Leiste) | ⌘↩ | Strg+Enter |
| Alles markieren | ⌘A | Strg+A |
| Kopieren / Ausschneiden / Einfügen | ⌘C ⌘X ⌘V | Strg+C Strg+X Strg+V |
| Zellen leeren | ⌫ | Entf (und Rücktaste) |
| Zeilen löschen / Spalten löschen | ⌘⌫ / ⌥⌘⌫ | Strg+Entf / Strg+Umschalt+Entf |
| Rückgängig / Wiederholen | ⌘Z / ⇧⌘Z | Strg+Z / Strg+Y (und Strg+Umschalt+Z) |
| Aufsteigend / absteigend sortieren | ⌥⌘< / ⌥⌘> | Alt+Umschalt+↑ / Alt+Umschalt+↓ |
| Filter der Spalte | ⇧⌘L | Strg+Umschalt+L |
| Alle Filter entfernen | ⇧⌥⌘L | Strg+Alt+Umschalt+L |
| Spaltenprofil | ⌥⌘P | Strg+Alt+P |
| Duplikate suchen | ⇧⌘D | Strg+Umschalt+D |
| Spalte umwandeln (GREL) | ⌥⌘U | Strg+Alt+U |
| KI-Anweisung | ⌥⌘K | Strg+Alt+K |
| Schriftgröße | ⌘+ ⌘− ⌘0 | Strg+Plus Strg+Minus Strg+0 |
| Symbolleiste ein/aus | ⌥⌘T | Strg+Alt+T |
| Vollbild | ⌃⌘F | F11 |
| Optionen | ⌘, | Strg+, |
| Hilfe / GREL-Hilfe | ⌘? | F1 / Umschalt+F1 |
| Zelle bearbeiten | ↩ | Enter oder F2 |

Die Tastenkürzel-Seite der Hilfe zeigt die Windows-Spalte.

---

## 17. Tests und Testdaten

Fixtures aus dem Mac-Repo übernehmen (`Tests/CMCoreTests/Fixtures/`): `excel-1252.csv`, `fixed.txt`,
`katalog.xml`, `libreoffice.ods`, `libreoffice.xlsx` (mit echtem LibreOffice erzeugt), `matomo-utf16.csv`,
`quoted.csv`. Liegen sie nicht vor, gleichwertige erzeugen (Regel: in Fixtures **keine Daten vor 1900**
– Excel kann sie nicht speichern, LibreOffice rechnet vor 1582 julianisch).

`quoted.csv` (falls neu): Komma-getrennt, Kopfzeile, 3 Datenzeilen; Zeile 1 Spalte 2 =
`Zeile eins\nZeile zwei` (in Anführung), Zeile 2 Spalte 2 = `Er sagte "Hallo"`, Zeile 3 =
`3,5" Monitor,30`.

Zu portierende Tests (Namen des Originals → Inhalt):

**Laden/Parser:** MatomoUTF16Tab (UTF-16 ohne/mit BOM, Tab) · Windows1252Semicolon · LocaleWithGroupedIntegers
(Kap. 6.7) · QuotedFields (Werte s. o., `IsQuoted(0,1)` true, `(0,0)` false) · FixedWidth · HeaderDetection ·
EmptyAndTrailingFields (`"a,,c\n,\n"` → `[a,"",c],["",""]`; `"a,b"` → `[a,b]`; `""` → `[]`) ·
CRLFAndCR · MergeAndTrim (`"a  b   c\n"` Leerzeichen+zusammenfassen → `[a,b,c]`; `" a , b \n"` trim → `[a,b]`) ·
SingleField (`x,"a,""b",z` → Spalte 1 = `a,"b`, Spalte 2 = `z`, Spalte 7 = `""`) · Numbers · Dates.

**Modell/Pipeline:** SortNumericGerman · SortTextUmlauts · FilterAndSearch (Berlin/Wien/Bern/Bonn: Filter
ohne „AT“ → 3; Suche „ber“ → Berlin, Bern; Regex `^B.r` → Berlin, Bern; Suche „de“ nur Spalte 0 …) ·
EditDeleteAndUndo · MatcherAndReplace · AppendRows · AppendRowToCSVFile (angehängte Zeile wird
geschrieben, nie roh) · DistinctValues · Stats · IncludeListHidesUnlistedValues · FindAndDelete ·
InsertKeepsPositionThroughPipeline · HiddenColumnsStayInSnapshot · RowSubset · ReservedColumnIsEmptyAndWritten.

**Formate:** ZipRoundTrip · ReadLibreOfficeXLSX · ReadLibreOfficeODS · GenericXML · RoundTripAllFormats
(jedes Ausgabeformat schreiben, wieder lesen, gleiche Werte) · RawCopyKeepsBytes (unveränderte Zeilen
byte-genau inkl. Original-Quotierung).

**Fachfunktionen:** SplitAndMerge · Profile · Diff · PseudonymRoundTrip (ersetzen, Schlüssel schreiben,
lesen, auflösen → identisch) · PseudonymKeepsIdentity · SuggestedStyle · MentionedColumns ·
SuggestedColumnTitle · MaskAndDigits · FillIsStableAndUnique · RegexCaseTrimMapping.

**GREL:** HelpExamples (alle 75 Beispiele der Tabelle, Locale de_DE) · Syntax · Columns ·
ErrorsAndControl · Keys · EnglishLocaleOutput.

**Robustheit:** ZipNameBeyondEnd · ZipHeaderOffsetBeyondEnd · ZipBombSizeRejected ·
GRELDeepNestingIsAnError · GRELEvaluatesAtLimitOnBackgroundThread · PadLimit ·
FormatNumberCachedFormatters · **MappedFileSurvivesReplace** (Windows-Variante: Datei öffnen, von außen per
Umbenennen ersetzen → gelesene Werte bleiben gültig, kein Absturz) · RowCacheKeepsRecentRows.

**Performance (manuell/CI-optional):** Testdatei mit 10 Mio. Zeilen (z. B. generiert: 8 Spalten, Zahlen,
Text mit Umlauten) – Indizieren, Sortieren numerisch/Text, Volltextsuche messen; Ziel ≤ 2× der
Mac-Werte (Index ≈ 1–2 s, numerisch ≈ 5 s, Text ≈ 7 s, Suche ≈ 8 s).

---

## 18. Bau-Reihenfolge (Meilensteine mit Abnahme)

1. **Gerüst:** Solution, Projekte, Codepages registriert, leeres WPF-Fenster, Testprojekt läuft.
2. **Text-Kern:** MappedFile, TextEncoding, TextBuffer, Dialect, RecordIndexer, RowParser,
   NumberParser, DateParser, DialectSniffer, Provider, SourceTable, Loader. *Abnahme:* Parser-,
   Sniffer-, Zahlen-, Datumstests grün; 830-MB-Datei indiziert in ≤ 3 s.
3. **Modell + Pipeline:** TableModel, Schnappschüsse, Sortieren, Filter, Suche, DistinctValues.
   *Abnahme:* Modelltests grün; Sortierung 10 Mio. Zeilen im Zielrahmen.
4. **Writer + ZIP + Arbeitsmappen:** CSV (inkl. Rohkopie), XLSX, ODS, Leser XLSX/ODS/XML, CLI.
   *Abnahme:* Rundreise-, Rohkopie-, Robustheitstests; erzeugte XLSX/ODS öffnen fehlerfrei in Excel und
   LibreOffice.
5. **Raster read-only:** GridControl mit Virtualisierung, Kopf, Zeilennummern, Auswahl, Tastatur,
   Kopieren, Statusleiste mit Statistik, Inspektor live, Hintergrundindex. *Abnahme:* 10-Mio.-Datei
   öffnet sofort, scrollt flüssig.
6. **Bearbeiten:** UndoManager, Overlay-Editor, neue Zeile, Einfügen, Zeilen/Spalten einfügen, löschen,
   duplizieren, verschieben, ausblenden, Spaltentitel, Speichern/Speichern unter/Exportieren, Rückfrage
   beim Schließen.
7. **Filter & Suche UI:** AutoFilter-Popup, Kontextmenüs, Suchleiste mit Ersetzen und Trefferzahl,
   Kopf-Doppelklick, Spaltenbreite per Doppelklick.
8. **GREL:** Parser, Evaluator, Bibliothek, Dialog, Vorlagen. *Abnahme:* alle GREL-Tests inkl. der 75
   Hilfebeispiele.
9. **Fachfunktionen:** Teilen/Zusammenführen, Duplikate, Profil, Vergleich, IDs, Zeilen exportieren,
   In Excel/LibreOffice öffnen.
10. **Hilfe**, Einstellungen, Dateizuordnungen, Symbol, Auslieferung.
11. **KI-Anweisung** (Provider, Planung, Vorschau, pro Zelle).

Nach jedem Meilenstein: alle Tests, dann manuell mit einer großen deutschen Excel-CSV (Windows-1252,
Semikolon, Dezimalkomma) und einer UTF-16-Matomo-Datei prüfen.

---

## 19. Fallstricke und gelernte Lektionen

1. **Kein Laden ganzer Dateien als String**, keine Objekte pro Zelle. Ein Feld gezielt dekodieren
   (`Field(column)`) – keine Lambdas pro Feld im Hot-Path.
2. **Zeilen-Cache mit zwei Generationen**, nicht komplett leeren (sonst flackern sichtbare Zeilen).
3. **Quote nur am Feldanfang** (`5" Monitor`).
4. **Locale-Erkennung nur mit eindeutigen Mustern** (sonst kippen deutsche Dateien mit Tausenderpunkten).
5. **Tolerantes „0.5“ in deutscher Locale** (Webanalyse-Exporte).
6. **AutoFilter „Keine“ = Einschlussliste** (gekürzte Werteliste).
7. **Umlaute direkt nach dem Grundbuchstaben**, ß = ss – nicht akzentunabhängig sortieren.
8. **Neue Zeilen/Spalten bekommen Quellindizes jenseits der Quelle**; Leser liefern dort `""`; Writer
   kopieren sie nie roh; reservierte Spalten nie wiederverwenden.
9. **Während des Indizierens strukturelle Aktionen sperren.**
10. **Hintergrundergebnisse nur übernehmen, wenn Token und Modell noch aktuell sind.**
11. **Schnappschuss vor dem asynchronen Schreiben** auf dem UI-Thread nehmen.
12. **Importierte Arbeitsmappen nie überschreiben**; Speichern unter schlägt CSV im Originalordner vor.
13. **Ausgeblendete Spalten werden gespeichert**; Exporte „sichtbarer Spalten“ brauchen eigene Titel.
14. **Pseudonymisierung: Tabelle erst nach geschriebener Schlüsseldatei ändern**; ID-Titel vorher fixieren.
15. **ODS: Wiederholungen begrenzen und nur vor Inhalt materialisieren.**
16. **ZIP-Header als feindlich behandeln** (Größen, Offsets, Verhältnis).
17. **XML ohne DTD/externe Entitäten.**
18. **Popup-Größe vor dem Anzeigen fixieren und unter dem Kopf am Raster verankern.**
19. **Spaltenverschiebung erst nach dem Drag ins Modell übernehmen.**
20. **Zeilennummern-Trefferprüfung:** im Original lag die Clip-View unter dem Lineal (negatives
    `visibleRect.minX`) – im eigenen Control auf saubere Koordinaten achten (Zeilenkopf ist eigene Spalte).
21. **„Nur Auswahl“ nie automatisch einschalten.**
22. **GREL-Grenzen** (Schachtelung 100, Baum 200, pad 100.000, forRange 100.000) nicht erhöhen.
23. **Formatierer cachen** (Datum, Zahl) – pro Zelle neu anlegen kostet Sekunden.
24. **KI: Modell plant nur**, alles Ausführbare deterministisch; keine freien Textfelder im Schema;
    Token-Grenzen; Vorschau ist die Absicherung.
25. **.NET-Kulturfallen:** überall `StringComparison.Ordinal` bzw. `CultureInfo.InvariantCulture`, außer
    wo ausdrücklich Locale gefordert ist (Anzeige, Filtervergleiche akzentunabhängig, Datumsformate).
    `double.ToString()` ohne Kultur gibt unter deutscher Windows-Einstellung ein Komma aus – XML-Zahlen
    immer invariant. `ToUpperInvariant("ß")` bleibt „ß“.
26. **CRLF**: Windows-Zwischenablage und Excel erwarten `\r\n`; beim Lesen sind CR, LF und CRLF gleichwertig.

---

## 20. Anhang

### 20.1 Konstanten

| Name | Wert |
|---|---|
| Schnellindex | 5.000 Datensätze |
| Sniffer-Probe | 64 KB, max. 200 Zeilen, 50 Zeilen für Kopf/Locale |
| Zeilen-Cache | 2 × 4.096 Zeilen |
| Fortschritt/Abbruch Indexer | alle 16 MB |
| Pipeline-Block | 32.768 Zeilen |
| Werteliste AutoFilter | 20.000 Werte |
| Statistik synchron bis | 20.000 Zellen; sonst 150 ms Verzögerung |
| Entprellung | Inspektor 250 ms, Trefferzahl 250 ms, Suchfilter 300 ms, GREL 250 ms |
| Spaltenbreite | Start 56–380, Spalte 36–4000, Autofit ≤ 1500, 30 Kandidaten, Hintergrund ab 100.000 Zeilen |
| Zeilenhöhe | ceil(Schriftgröße × 1,75), Schrift 9–24 (Vorgabe 12) |
| XLSX max. Zeilen | 1.048.576 |
| ZIP | Eintrag ≤ 2 GiB, ≤ 1032 × komprimiert + 1024 |
| ODS-Wiederholung | ≤ 10.000 |
| Split max. Spalten | 50 |
| Vorschauzeilen | 8 |
| Duplikat-Anzeige | 50 größte Gruppen |
| Profil | Top 15, 3 Beispiele je Auffälligkeit |
| Vergleich-Block | 16.384 |
| GREL | Schachtelung 100, Baumtiefe 200, pad 100.000, forRange 100.000 Schritte |
| KI | Stapel 12, pro Zelle max. 10.000 verschiedene Werte, Listen 20 × ≤ 4 Runden, Kontext klein halten |
| Exportkopien | Löschen nach 1 h |
| ID | „ID-“ + 8 aus `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` |

### 20.2 Farben

| Rolle | Wert |
|---|---|
| Akzent (Pluralog-Rot) | `#D14D49` |
| Auswahl | Akzent, 16 % Deckkraft |
| Bearbeitet-Dreieck | Akzent, 85 % |
| Vergleichsunterschied | Systemblau, 18 % |
| Suchtreffer | Systemgelb (Find-Highlight), 45 % |
| Gitterlinien | hell: Schwarz 9 %, dunkel: Weiß 10 % |
| Zeilennummern | Fensterhintergrund, Text sekundär; markiert: Akzent |
| Warnung Statistik | Orange |

Symbol: Vorlage `Resources/AppIcon-source.png` (vier Reihen Edelsteine, klein–lang–klein wie eine
Tabelle, auf dunklem abgerundetem Quadrat) als `.ico` mit 16, 24, 32, 48, 64, 128, 256 px.

### 20.3 Wichtige Meldungstexte

- „Importoptionen ändern?“ / „Die Datei wird neu eingelesen. Deine Änderungen an Zellen, Zeilen und
  Spalten gehen dabei verloren.“ [Neu einlesen] [Abbrechen]
- „Zu viele Zeilen für Excel“ / „Excel kann höchstens 1.048.576 Zeilen darstellen. Die übrigen Zeilen
  werden nicht exportiert.“
- „Die Datei ist kein gültiges ZIP-Archiv.“ · „Im Archiv fehlt „x“.“ · „Nicht unterstützte Kompression (m).“ ·
  „„x“ ist beschädigt.“
- „XML-Fehler: …“ · „Die Arbeitsmappe enthält keine Tabellenblätter.“ · „Die Datei enthält keine
  Tabellenblätter.“ · „In der XML-Datei wurden keine wiederholten Datensätze gefunden.“
- „Ungültiger regulärer Ausdruck: …“
- „Die Datei ist keine Schlüsseldatei (erwartet: erste Spalte ID, danach die Originalspalten, mit
  Kopfzeile).“ · „Die Schlüsseldatei gehört zu anderen Spalten (…).“ · „Spalten der Schlüsseldatei
  fehlen in dieser Tabelle: …“ · „Die gewählten Spalten passen nicht zur Schlüsseldatei (…).“
- „Keine passende ID-Spalte gefunden“ / „Keine Spalte dieser Tabelle enthält IDs aus der Schlüsseldatei
  (erwartet: Spalte „ID“).“
- „N Zeilen mit unbekannter ID“ / „M Zeilen wurden aufgelöst. Die übrigen IDs stehen nicht in der
  Schlüsseldatei (z. B. neu hinzugekommene Zeilen); deshalb bleibt die Spalte „ID“ erhalten.“ [Zeilen
  anzeigen] [OK]
- „Bitte mindestens eine Spalte wählen.“ · „Keine Duplikate gefunden.“ · „Mindestens zwei Spalten wählen.“
- „Keine gemeinsamen Spaltentitel — ein Vergleich ist nur über gleich benannte Spalten möglich.“ ·
  „Keine Unterschiede in den verglichenen Spalten.“
- Suchleiste: „Suche …“, „Keine Treffer“, „Ersetze …“, „N Zellen ersetzt“, „Keine Zellen markiert“,
  „Erst mehrere Zellen markieren“, „Filter auf markierte Spalten“.
- Statusleiste busy: „Indiziere …“, „Sortiere …“, „Filtere …“, „Exportiere für Excel …“, „Vergebe IDs …“,
  „Speichere Schlüsseldatei …“, „Löse IDs auf …“, „Lade „datei“ …“, „Messe Spaltenbreite …“, „Berechne …“.

---

*Ende der Anleitung. Bei Widersprüchen gilt: Leitprinzipien (Kap. 2) > Algorithmen/Konstanten
(Kap. 6–13) > UI-Details (Kap. 14–16).*
