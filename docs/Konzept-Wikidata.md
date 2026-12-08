# Konzept: Wikidata-Abgleich und QuickStatements-Export

Stand: 2026-12-08 · Status: Entwurf

Vorbild ist OpenRefine (Reconciliation, „Add columns from reconciled values“, Wikidata-Schema, QuickStatements-Export), beschränkt auf Wikidata.

## 1. Ziele und Grundsätze

1. **Abgleich nur in einer neuen Spalte.** Die Quellspalte wird nie überschrieben. Der Abgleich legt rechts daneben eine *Wikidata-Spalte* an. Weitere Läufe (Kandidaten bestätigen, fehlende nachholen) schreiben nur in diese Wikidata-Spalte.
2. **Speicherformat in der Zelle: kompaktes JSON.** Es enthält QID, Label, Kandidaten, Qualifikatoren und Status. Damit übersteht der Abgleich Speichern als CSV, XLSX oder ODS und das Wiederöffnen, ohne dass Metadaten nebenher gespeichert werden müssen.
3. **Mehrere Werte pro Feld.** Ein Feld enthält immer eine *Liste* von Werten, z. B. P31 → Stadt, Großstadt, Stadtstaat. Jeder Wert kann eigene Qualifikatoren haben.
4. **Gleiche Mechanik wie die bestehenden Spaltenwerkzeuge.** Die Arbeit läuft im Hintergrund, ist abbrechbar und zeigt eine Vorschau. Das Ergebnis wird über `ColumnBuild`/`applyColumnBuild` bzw. ein einziges `setCells` übernommen und ist **ein** Widerrufen-Schritt. Während der Indizierung (`isIndexing`) ist die Funktion gesperrt.
5. **Datenschutz zuerst.** Zellwerte verlassen den Rechner nur nach ausdrücklicher Bestätigung und nur als *verschiedene* Werte. Personenbezogene Anfragen werden nicht auf der Festplatte zwischengespeichert.
6. **Keine externen Abhängigkeiten.** Es werden nur `URLSession` und `JSONSerialization`/`Codable` verwendet.

## 2. Architektur: kein Plugin-System, sondern ein Modul mit klaren Nahtstellen

### Empfehlung

Ich empfehle **keine Plugin-Architektur mit dynamischem Laden**. Gründe:

- Für Swift gibt es keine stabile Plugin-ABI. Bundles mit `@objc`-Protokollen wären möglich, kollidieren aber mit Ad-hoc-Signatur und Library Validation und verdoppeln den Build-Aufwand im `Makefile`.
- Es gibt keine Drittanbieter-Autoren, und es ist genau ein Dienst gefordert.
- Das Projekt verzichtet bewusst auf Abhängigkeiten und Laufzeit-Indirektion. Die Performance-Pfade (`Pipeline`, `RowParser`) sollen ohne dynamische Dispatch-Schichten bleiben.

Stattdessen schlage ich vor:

1. **ein eigenes SwiftPM-Target für die Netzwerkseite**, damit `CMCore` offline und rein bleibt,
2. **zwei kleine, allgemeine Nahtstellen in `CMCore`**, die auch anderen Funktionen nützen,
3. **ein Protokoll `ReconService`**. Das ist die Stelle, die in OpenRefine „Plugin“ ist. Heute gibt es genau eine Implementierung (reconci.link), ein direkter Wikidata-Client könnte später ohne UI-Umbau dazukommen.

### Aufteilung

| Ort | Inhalt | Abhängigkeiten |
|---|---|---|
| `Sources/CMCore/Wikidata/` | `WDCell` (Codec, Anzeige, Status), `WDValue`, `QSSchema`, `QSGenerator`, Datumsformat und Zahlenformat für QuickStatements | Foundation, ohne Netz, voll getestet |
| `Sources/CMWikidata/` (neues Target) | `ReconService`/`ReconciLinkService`, `WikidataAPI` (wbgetentities, Property-Datentypen), `EntityCache`, Drosselung, User-Agent | CMCore, Foundation (URLSession) |
| `Sources/CSVandMe/Wikidata/` | `ReconcileView`, `ExtendView`, `CandidatePopover`, `QSSchemaView`, `QSExportView`, Menüaktionen in einer Extension von `GridViewController` | AppKit/SwiftUI |
| `Tests/CMCoreTests/` | Codec, Anzeige, QuickStatements-Generator, Schema | |
| `Tests/CMWikidataTests/` (neu) | Parser der Dienstantworten anhand **aufgezeichneter JSON-Fixtures**, ohne Netz | |

Änderung an `Package.swift`: Target `CMWikidata` (abhängig von `CMCore`), `CSVandMe` hängt zusätzlich von `CMWikidata` ab, Test-Target `CMWikidataTests` mit Fixtures.

### Allgemeine Nahtstellen in CMCore

**a) Strukturierte Zellen (`StructuredCell`).** Eine Zelle, deren Text mit `{"wd":` beginnt, ist eine Wikidata-Zelle. Die Prüfung kostet einen Byte-Vergleich, und Spalten ohne strukturierte Zellen werden nicht langsamer. CMCore stellt dafür bereit:

- `CellDisplay.text(_ raw: String) -> String`: die Anzeige als Text, z. B. `Berlin` oder `Stadt · Großstadt`. Sie dient als Schlüssel für Sortierung, AutoFilter-Werteliste (`Pipeline.distinctValues`), Auswahlstatistik, Spaltenprofil und Dateivergleich. Ohne diese Projektion würde nach `{"wd":1,"q":…` sortiert und die Werteliste zeigte JSON.
- Einstiegspunkte: Sortierschlüssel und `distinctValues` in `Pipeline`, `ColumnProfiler`, `SelectionStats`, `TableDiff` (dort wird die QID-Menge verglichen). Der Pfad wird nur betreten, wenn das erste Byte `{` ist.
- Die Volltextsuche über rohe Bytes bleibt unverändert. Labels und QIDs stehen im JSON im Klartext, deshalb findet die Suche nach „Berlin“ oder „Q64“ die Zelle. Treffer auf JSON-Schlüssel wie `wd` werden in Kauf genommen.

**b) Hintergrundjob, der Spalten erzeugt.** KI-Anweisung, GREL, Pseudonymisierung und Duplikate bauen heute jeweils eigene Abläufe aus Vorschau, Fortschritt, Abbrechen und `ColumnBuild`. Für den Abgleich wird dieses Muster nur wiederverwendet, ein Umbau der bestehenden Funktionen ist *nicht* Teil des Konzepts.

## 3. Zellformat

### Anforderungen

- Es wird mit fester Schlüsselreihenfolge und ohne Leerzeichen geschrieben, und Nicht-ASCII-Zeichen bleiben unescaped (UTF-8). Dafür gibt es einen eigenen kleinen Serialisierer, nicht `JSONEncoder`. Gleiche Inhalte ergeben dadurch gleiche Bytes. Das ist wichtig für Duplikate, AutoFilter, Dateivergleich und „auf alle gleichen Zellen anwenden“.
- Gelesen wird tolerant (`JSONSerialization`). Von Hand oder in Excel bearbeitetes JSON soll lesbar bleiben, solange es gültig ist. Ungültiges JSON wird als normaler Text angezeigt, nie stillschweigend verworfen.
- Kurze Schlüssel halten große Tabellen klein. Die Formatversion `wd` erlaubt spätere Erweiterungen.

### Abgleichszelle (Ergebnis von „Spalte abgleichen“)

Bestätigter Treffer mit zwei Kandidaten:

```json
{"wd":1,"q":"Berlin","s":"m","m":[{"id":"Q64","l":"Berlin"}],"c":[{"id":"Q64","l":"Berlin","d":"Hauptstadt und Land der Bundesrepublik Deutschland","sc":100},{"id":"Q821244","l":"Berlin","d":"Stadt in New Hampshire, USA","sc":71}]}
```

Noch nicht bestätigt (nur Kandidaten):

```json
{"wd":1,"q":"Frankfurt","s":"c","c":[{"id":"Q1794","l":"Frankfurt am Main","d":"…","sc":82},{"id":"Q4024","l":"Frankfurt (Oder)","d":"…","sc":80}]}
```

Mehrere Treffer in einem Feld (Eingabe „Berlin; Hamburg“, mit der Option „Werte trennen an ;“):

```json
{"wd":1,"q":"Berlin; Hamburg","s":"m","m":[{"id":"Q64","l":"Berlin"},{"id":"Q1055","l":"Hamburg"}]}
```

| Schlüssel | Bedeutung |
|---|---|
| `wd` | Formatversion (1), zugleich Erkennungsmerkmal |
| `q` | abgefragter Text, damit nachvollziehbar und erneut abfragbar, auch wenn die Quellspalte später bearbeitet wird |
| `s` | Status: `m` bestätigt · `c` Kandidaten, unbestätigt · `n` kein Kandidat · `new` als neues Item markiert |
| `m` | Liste der Werte (bestätigte Treffer bzw. Werte), siehe `WDValue` |
| `c` | höchstens 3 Kandidaten (Entscheidung: Top 3 werden in der Zelle gespeichert) mit `d` Beschreibung und `sc` Score 0–100 |
| `p` | nur in Erweiterungszellen: Property, aus der die Werte stammen |
| `more` | `true`, wenn Werte wegen der Obergrenze abgeschnitten wurden |

Nach dem Bestätigen bleibt `c` erhalten, damit man im Popover umentscheiden kann. „Kandidaten entfernen“ verkleinert die Datei.

Größe: etwa 60–90 Byte für eine bestätigte Zelle ohne Kandidaten, 200–350 Byte mit drei Kandidaten. Bei 500.000 Zeilen kommen damit bis zu ~170 MB in `edits` hinzu. Das ist vertretbar, wird aber in der Hilfe erwähnt („Kandidaten entfernen“ vor dem Speichern).

### `WDValue`: ein Wert, auch mit Qualifikatoren

Ein Wert ist genau eines der folgenden Formate:

| Typ | JSON | QuickStatements-Ausgabe |
|---|---|---|
| Item | `{"id":"Q515","l":"Stadt"}` | `Q515` |
| Text / externe ID / URL / Commons | `{"v":"10115"}` | `"10115"` |
| Zeitpunkt | `{"t":"+1237-00-00T00:00:00Z/9"}` | unverändert (Präzision 9 = Jahr, 10 = Monat, 11 = Tag) |
| Menge | `{"n":"3755251","u":"Q11573"}` (`u` optional) | `3755251` bzw. `12.5U11573` |
| Koordinate | `{"lat":52.52,"lon":13.405}` | `@52.52/13.405` |
| Einsprachiger Text | `{"v":"Berlin","lang":"de"}` | `de:"Berlin"` |

Optional bei jedem Wert:

- `r` für den Rang (`p` bevorzugt, `d` veraltet; fehlt = normal),
- `q` für Qualifikatoren als Abbildung von P-Nummern auf Listen von `WDValue`.

### Erweiterungszelle (Ergebnis von „Werte aus Wikidata hinzufügen“), mehrere Werte mit Qualifikatoren

```json
{"wd":1,"p":"P31","s":"m","m":[{"id":"Q515","l":"Stadt"},{"id":"Q1549591","l":"Großstadt"},{"id":"Q42744322","l":"Stadtstaat","q":{"P580":[{"t":"+1990-10-03T00:00:00Z/11"}]}}]}
```

### Darstellung im Raster

`GridCellView` zeichnet strukturierte Zellen weiterhin direkt, ohne `NSTextField`. Skizze, eine Zeile je Zelle:

```
 ● Berlin  Q64                          bestätigt (grün)
 ● Frankfurt am Main ?  +1               Kandidaten (gelb), „+1“ = weitere Kandidaten
 ○ Neuendorf b. Elmshorn                 kein Treffer (grau, Text kursiv = Anfrage q)
 ◆ Neuer Ortsteil  neu                   neues Item (blau)
 ● Stadt Q515 · Großstadt Q1549591 · +1  mehrere Werte, gekürzt mit Zähler
```

- **Statuspunkt** am linken Rand: grün = bestätigt, gelb = Kandidaten, grau = kein Treffer, blau = neues Item.
- Danach das **Label**, dahinter die **QID als Link** in Akzentfarbe. Mehrere Werte werden durch ` · ` getrennt. Passt nicht alles in die Breite, endet die Zelle mit „· +n“.
- Unbestätigte Zellen zeigen den besten Kandidaten mit „?“ und abgeschwächt, damit klar bleibt, dass noch nichts entschieden ist.
- **Tooltip:** alle Werte mit Beschreibung und Qualifikatoren, z. B. „Stadtstaat (Q42744322), P580 Startzeitpunkt: 03.10.1990“.

**Links wie in OpenRefine.** In OpenRefine ist das Label eines Treffers ein Link auf das Item, und auch jeder Kandidat ist verlinkt. Übertragen auf das Raster, wo ein einfacher Klick die Zelle markiert:

- Ein **Klick auf die QID** öffnet `https://www.wikidata.org/wiki/Q64` im Browser. Beim Überfahren erscheinen Zeigehand-Cursor und Unterstreichung. Bei mehreren Werten hat jede QID ihren eigenen Link: `GridCellView` merkt sich beim Zeichnen die Rechtecke der QIDs und nutzt sie für Trefferprüfung und Cursor (`addCursorRect`).
- Ein Klick auf alles andere (Label, Statuspunkt, leere Fläche) markiert wie bisher. Beginnt ein Ziehen auf einer QID, wird markiert und nicht geöffnet. Nur ein Klick ohne Bewegung öffnet den Link.
- Das **Kontextmenü** der Zelle bietet „In Wikidata öffnen“ (bei mehreren Werten als Untermenü je Wert) sowie „QID kopieren“.
- Im **Kandidaten-Popover** ist jeder Kandidat verlinkt, zusätzlich mit kurzer Beschreibung, Score als Balken und den Buttons „Übernehmen“ und „Für alle gleichen“, wie bei OpenRefine (✓ / ✓✓).
- Erweiterungszellen (P31 usw.) verlinken Item-Werte genauso. Werte vom Typ URL oder externe ID werden nur dann verlinkt, wenn die Property eine Formatter-URL (P1630) hat. Das kommt in Phase 5.

**Spaltenkopf.** Wie OpenRefine zeigt der Kopf einer Wikidata-Spalte einen dünnen Fortschrittsbalken: grüner Anteil = bestätigt, gelb = Kandidaten, grau = kein Treffer. Ein Tooltip nennt die Zahlen, z. B. „8.412 bestätigt · 913 Kandidaten · 75 ohne Treffer“. Gezählt wird im Hintergrund (ein Byte-Vergleich je Zelle auf `"s":"m"` usw.) und nach jeder Änderung an der Spalte neu.

**Kopieren:** ⌘C liefert das rohe JSON, damit Einfügen verlustfrei bleibt. „Als Text kopieren“ im Kontextmenü liefert die Anzeige.

## 4. Abgleich (Reconciliation)

### Dienst

Entscheidung: der **Wikidata-Reconciliation-Dienst** mit der W3C Reconciliation API, also derselbe Dienst wie in OpenRefine. Früher hieß er reconci.link, heute läuft er unter `https://wikidata-reconciliation.wmcloud.org/`. Endpunkt voraussichtlich `…/{lang}/api`; *den genauen Pfad bei der Umsetzung prüfen*. Er ist in den Einstellungen änderbar, für Ausfälle oder einen selbst betriebenen Dienst.

- Abfrage: `POST queries={"q0":{"query":"Berlin","type":"Q515","type_strict":"should","limit":3,"properties":[{"pid":"P17","v":"Q183"}]},…}`, je Anfrage 10 Abfragen wie in OpenRefine.
- Typvorschläge: `/suggest/type?prefix=…`. Property-Vorschläge: `/suggest/property`. Item-Suche im Popover: `/suggest/entity`.
- **Werte holen** (Abschnitt 5) läuft über die offizielle Wikidata-API (`wbgetentities`, 50 IDs je Anfrage). Nur sie liefert Qualifikatoren, Ränge und Einheiten vollständig. Die Erweiterung (`extend`) von reconci.link liefert keine Qualifikatoren.
- `ReconService` kapselt Abfrage, Vorschläge und Typen, damit später ein direkter Wikidata-Client möglich bleibt.

### Ablauf: „Wikidata ▸ Spalte abgleichen …“

Es öffnet sich ein Sheet über der markierten Spalte:

1. **Typ (optional).** Beim Öffnen werden die ersten 10 verschiedenen Werte ohne Typ abgefragt, und die häufigsten Typen der Treffer werden vorgeschlagen (wie in OpenRefine), z. B. „Mensch (Q5)“ oder „Stadt (Q515)“. Daneben gibt es eine Suche über `/suggest/type` und die Option „ohne Typ“.
2. **Zusätzliche Spalten als Hinweise.** Paare aus Spalte und Property, z. B. Spalte „Land“ → P17 oder „Geburtsdatum“ → P569. Sie verbessern den Score und sind die stärkste Waffe gegen Namensgleichheit.
3. **Mehrere Werte.** „Werte trennen an“ mit den Trennzeichen aus `SplitModel`. Jeder Teil wird einzeln abgeglichen und in `m` gesammelt.
4. **Automatisch bestätigen.** Bestätigt wird, wenn der Dienst `match: true` liefert. Zusätzlich lässt sich einstellen: Score ≥ 90 und Abstand zum zweiten Kandidaten ≥ 10 (Standard: nur `match`).
5. **Vorschau.** 8 verschiedene Werte mit Kandidaten werden sofort abgefragt, wie in der Vorschau von KI und GREL.
6. **Datenschutzhinweis im Sheet:** „Es werden n verschiedene Werte der Spalte ‚Ort‘ (und der Hinweis-Spalten) an wikidata.reconci.link gesendet.“ Starten ist eine bewusste Aktion, es gibt keinen Dauer-Haken.

Ausführung:

- Abgefragt wird nur **jede verschiedene Kombination** aus Wert und Hinweiswerten einmal. Bei ZER_enriched.csv mit 500.000 Zeilen und 13.000 Orten sind das etwa 1.300 Anfragen. Bei 4 parallelen Anfragen dauert das schätzungsweise einige Minuten. Angezeigt werden Fortschritt und Restzeit.
- Abbrechen bietet „Bisherige übernehmen“ oder „Verwerfen“ an. Fehlerhafte Werte bleiben leer und werden gezählt.
- Ergebnis: **neue Spalte** „‹Titel› (Wikidata)“ rechts der Quellspalte über `applyColumnBuild`, ein Widerrufen-Schritt. Der Titel wird über `uniqueColumnTitle` eindeutig gemacht.
- **Fortsetzen:** Ist die markierte Spalte schon eine Wikidata-Spalte, bietet das Sheet „Nur fehlende und fehlerhafte abgleichen“ an. Abgefragt wird dann `q` aus der Zelle, und das Ergebnis geht über `setCells` *in diese Spalte*. Das ist die einzige Ausnahme vom Grundsatz „neue Spalte“, denn diese Spalte gehört dem Abgleich.

### Prüfen und Bestätigen

- **Popover für Kandidaten** statt Textfeld bei Doppelklick oder ↩ auf eine Wikidata-Zelle: die Kandidaten mit Beschreibung und Score, ein Suchfeld (`/suggest/entity`), „Neues Item“, „Kein Treffer“ und bei mehreren Werten Hinzufügen und Entfernen. Der Haken „Für alle gleichen Zellen“ (OpenRefine: *match all identical cells*) ist standardmäßig an. Jede Änderung ist ein `setCells`.
- **Menü für die Auswahl:** „Besten Kandidaten bestätigen“, „Als neues Item markieren“, „Abgleich zurücksetzen“ (Status `c`) und „Kandidaten entfernen“.
- **Nach Status filtern:** „Wikidata ▸ Unbestätigte zeigen“ verwendet den vorhandenen Mechanismus `rowSubset`/`rowSubsetTitle` (wie Profil und Vergleich). Die Statuszeile zeigt „Unbestätigt: Ort (Wikidata)“. Zusätzlich zeigt die AutoFilter-Werteliste einer Wikidata-Spalte oben eine Statusgruppe (Bestätigt / Kandidaten / Kein Treffer / Neu).
- **„Spalte mit QIDs übernehmen“:** Eine vorhandene Spalte mit `Q64` oder `https://www.wikidata.org/wiki/Q64` wird ohne Suche zu einer neuen Wikidata-Spalte. Die Labels werden über `wbgetentities` nachgeladen. Das ist der Weg für Daten, die schon IDs enthalten.

## 5. Werte aus Wikidata hinzufügen (Data Extension)

„Wikidata ▸ Werte hinzufügen …“ auf einer Wikidata-Spalte:

- **Properties:** eine oder mehrere, mit Suche über `/suggest/property` und Vorschlägen anhand der Typen der Treffer. Je Property entsteht **eine neue Spalte**, z. B. „Ort: ist ein(e) (P31)“.
- **Rang:** „beste“ (Standard: bevorzugte, sonst normale; veraltete nie, wie bei WDQS `wdt:`) oder „alle“.
- **Qualifikatoren:** keine / ausgewählte (z. B. P580, P582, P585) / alle.
- **Obergrenze:** 50 Werte je Zelle mit `more:true`. Das schützt vor dem Zellenlimit von XLSX (32.767 Zeichen), etwa bei P1082 Einwohnerzahl mit 100 Zeitpunkten und Rang „alle“.
- **Sprache der Labels:** aus den Einstellungen (Standard `de`, dann `en`, `mul`).
- **Pfad-Properties** wie OpenRefine `P17/P297` (Land → ISO-Code): erst in Phase 5.
- Technik: verschiedene QIDs der Spalte sammeln, `wbgetentities` mit `props=claims` in 50er-Paketen, dann die Labels aller referenzierten Items in einem zweiten Durchgang. Der `EntityCache` speichert öffentliche Wikidata-Daten (Labels, Claims, Property-Datentypen) auf Platte: `Caches/de.pluralog.csvandme/wikidata/`, 7 Tage gültig. Das ist unbedenklich, weil keine Nutzerdaten darin stehen.
- Das Ergebnis wird über `applyColumnBuild` übernommen, auch bei mehreren Properties in **einem** Widerrufen-Schritt.

## 6. QuickStatements-Export

### Schema (wie das Wikidata-Schema in OpenRefine)

„Wikidata ▸ QuickStatements-Schema …“ öffnet ein Fenster oder Sheet:

- **Item-Spalte:** eine Wikidata-Spalte. Zeilen mit Status `m` bearbeiten ein bestehendes Item, Zeilen mit `new` legen ein neues an.
- **Bezeichnungen:** Label, Beschreibung und Alias je Sprache, aus einer Spalte oder als fester Text. Wird nur für neue Items geschrieben, außer man setzt die Option „auch bestehende“.
- **Aussagen:** Property (Suche) → Wert aus *Spalte* | *festem Wert* | *heute*, jeweils mit Qualifikatoren und Referenzen in derselben Form (z. B. S854 Referenz-URL aus Spalte „Quelle“, S813 abgerufen am = heute).
- Der **Datentyp** jeder Property (wikibase-item, string, external-id, time, quantity, monolingualtext, url, globe-coordinate, commonsMedia) wird geladen und bestimmt die Umwandlung:
  - Item-Werte müssen aus einer Wikidata-Spalte oder einer QID-Spalte kommen.
  - Datum: deutsche und ISO-Formate sowie reine Jahreszahlen, die Präzision wird erkannt.
  - Zahlen: über den vorhandenen `NumberParser` mit dem Zahlenformat der Datei, Ausgabe immer mit „.“.

Gespeichert wird als **Sidecar-Datei** `‹Dateiname›.wikidata.json` neben der Tabelle (Entscheidung):

```json
{
  "version": 1,
  "itemColumn": "Ort (Wikidata)",
  "terms": [
    {"kind": "label", "lang": "de", "source": {"column": "Ort"}},
    {"kind": "description", "lang": "de", "source": {"constant": "Ortsteil in Berlin"}}
  ],
  "statements": [
    {
      "property": "P17",
      "value": {"constant": "Q183"},
      "qualifiers": [{"property": "P580", "value": {"column": "Seit"}}],
      "references": [
        {"property": "P854", "value": {"column": "Quelle"}},
        {"property": "P813", "value": {"today": true}}
      ]
    }
  ]
}
```

- Spalten werden **über ihren Titel** angesprochen, nicht über Indizes. Das Schema übersteht so Umsortieren, Ausblenden und Wiederöffnen. Fehlt ein Titel, markiert das Schema-Fenster die Stelle.
- `CSVDocument` lädt die Datei beim Öffnen, falls vorhanden, und schreibt sie bei ⌘S bzw. „Sichern unter“ neben das Ziel. Bei importierten XLSX/ODS-Dateien (`fileURL = nil`) bleibt das Schema im Speicher, bis gesichert wird. Eine Änderung am Schema macht das Dokument „geändert“.

### Erzeugung (`QSGenerator`, rein, in CMCore getestet)

Format ist **QuickStatements v1**: TAB-getrennt, eine Zeile je Aussage, Qualifikatoren und Referenzen auf derselben Zeile.

```
Q64	P17	Q183	P580	+1990-10-03T00:00:00Z/11	S854	"https://example.org/quelle"	S813	+2026-12-08T00:00:00Z/11
Q64	P31	Q515
Q64	P31	Q1549591
CREATE
LAST	Lde	"Neuer Ortsteil"
LAST	Dde	"Ortsteil in Berlin"
LAST	P17	Q183
```

Regeln:

- Zeilen werden in der aktuellen Tabellenreihenfolge verarbeitet. Gelöschte Zeilen entfallen. Die Option „nur sichtbare Zeilen“ berücksichtigt Filter und Suche.
- **Mehrere Werte im Feld:** Je Wert entsteht eine Aussagezeile. Mehrere Qualifikatorwerte stehen als wiederholte Paare auf derselben Zeile.
- **Neue Items:** Zeilen, deren Item-Zelle *byte-gleich* ist und den Status `new` hat, ergeben **ein** `CREATE` (wie „create one new item for similar cells“ in OpenRefine). Weil `LAST` sich nur auf das zuletzt angelegte Item bezieht, werden alle Aussagen eines neuen Items direkt hinter dessen `CREATE` gruppiert.
- **Übersprungen** werden Zeilen mit Status `c` oder `n`, Zeilen mit leerer Item-Zelle, ungültige Werte (Datum nicht lesbar, Item-Wert ohne QID, Text mit TAB oder Zeilenumbruch) und leere Wertzellen. Das Ergebnis meldet die Anzahl je Grund und bietet „Zeilen zeigen“ über `rowSubset` an.
- Doppelte Zeilen im Batch werden entfernt. Ein Abgleich mit Aussagen, die in Wikidata schon existieren, ist nicht Teil von Version 1 (Entscheidung: Aussagen + neue Items, ohne Löschen und ohne Abgleich).

### Exportdialog

- Vorschau der ersten 50 Befehle, Zähler (Befehle, Items, neue Items, übersprungene Zeilen) und Warnungen.
- **Als QuickStatements-Datei sichern …**: Das Sichern-Panel schlägt `‹Dateiname›.qs.txt` vor. Die Datei ist UTF-8 ohne BOM mit LF-Zeilenenden und wird bei QuickStatements hochgeladen oder eingefügt.
- Der Export ändert die Tabelle nicht und braucht keinen Netzzugriff, außer für noch nicht zwischengespeicherte Property-Datentypen.

## 7. Weitere Integration

- **GREL-Erweiterungen** (`isExtension`, mit Beispielen, die `GRELTests.testHelpExamples` auswertet):
  - `wdIds(value)` → Array der QIDs,
  - `wdLabels(value)` → Array der Labels,
  - `wdStatus(value)`,
  - `wdQualifier(value, "P580")`,
  - `wdValue(id, label)` erzeugt eine Zelle.

  Damit lassen sich Wikidata-Spalten mit vorhandenen Mitteln flach machen, z. B. `wdIds(value).join("; ")`. Ein allgemeines `parseJson()` fehlt in GREL bisher und wäre eine sinnvolle Ergänzung.
- **„Wikidata-Spalte als Text“:** Erzeugt über `ColumnBuild` die neuen Spalten „QID“ und „Label“ (mehrere Werte durch „; “ getrennt), für Empfänger ohne csv|and|me.
- **Teilen und Zusammenführen:** Wikidata-Zellen werden nicht zerlegt. „Spalte teilen“ bietet für Wikidata-Spalten „ein Wert je Spalte“ an.
- **KI-Anweisung:** Nicht in Version 1. Später könnte `ColumnAI` aus der Anweisung („finde die Wikidata-ID der Stadt“) den Abgleichsdialog vorbelegen, die Abfrage selbst bleibt aber deterministisch.
- **Einstellungen** (`SettingsView`, Abschnitt „Wikidata“): Endpunkt für den Abgleich, Sprache und Ersatzsprachen der Labels, Anzahl paralleler Anfragen, Kontakt für den User-Agent (siehe offene Frage 1).
- **Hilfe** (`HelpContent.pages`): Seiten zu Abgleich, Werte hinzufügen, Zellformat, QuickStatements und Datenschutz (welche Daten an wen gehen).
- **Kopfzeilen-Symbol:** Wikidata-Spalten bekommen im `GridHeaderCell` ein kleines Symbol, erkannt an der ersten nicht leeren Zelle.

## 8. Netz, Drosselung, Datenschutz

- **User-Agent** nach der Wikimedia-Richtlinie: `CSVandMe/‹Version› (‹Projekt-URL›)`.
  - Der Abgleichsdienst auf wmcloud fragt Wikidata mit seinem eigenen User-Agent ab. Für ihn genügt ein aussagekräftiger User-Agent ohne Kontakt.
  - Direkte Anfragen an `www.wikidata.org/w/api.php` (Werte holen mit Qualifikatoren, Labels für QID-Spalten, Property-Datentypen) fallen unter die Richtlinie. Sie verlangt eine Kontaktmöglichkeit, als URL *oder* E-Mail-Adresse. Wer die Richtlinie missachtet, riskiert Drosselung oder eine Sperre.
  - Die Kontaktangabe ist eine fest eingebaute, öffentliche **Projekt-URL**, keine persönliche Adresse und keine Einstellung. Vorläufig `https://cividata.org`, also `CSVandMe/‹Version› (https://cividata.org)`. Sie steht als eine Konstante in `CMWikidata`, damit sie sich leicht ändern lässt.
- **Wikidata-API:** `maxlag=5`, Pakete zu 50 IDs. Bei `429` oder `maxlag` wird nach `Retry-After` neu versucht, mit exponentiellem Backoff und höchstens 5 Versuchen.
- **reconci.link:** standardmäßig 4 parallele Anfragen, Zeitlimit 30 s je Anfrage. Ist der Dienst ausgefallen, kommt eine klare Meldung mit dem Hinweis auf die Endpunkt-Einstellung.
- **Cache:** Anfragen *mit Zellwerten* landen nur im Speicher und leben so lange wie das Dokument, analog zur 1-Stunden-Regel für Exporte. Öffentliche Entitätsdaten werden auf Platte zwischengespeichert (Abschnitt 5).
- **Keine Telemetrie.** Es gibt keinen Netzzugriff ohne ausgelöste Aktion. Der Start ohne Netz bleibt unverändert.
- Die App ist nicht in einer Sandbox, deshalb ist keine Entitlement-Änderung nötig. Ein Sandbox-Build bräuchte `com.apple.security.network.client`.

## 9. Umsetzung in Phasen

| Phase | Inhalt | Testbar ohne Netz |
|---|---|---|
| 1 | `WDCell`/`WDValue`-Codec, `CellDisplay` in Pipeline, Statistik und Profil, Darstellung im Raster mit Tooltip, GREL-Funktionen, „Wikidata-Spalte als Text“ | ja |
| 2 | Target `CMWikidata`, `ReconciLinkService`, Abgleich-Sheet mit Vorschau, Fortschritt, Fortsetzen, Kandidaten-Popover, Statusfilter, „Spalte mit QIDs übernehmen“ | Parser mit Fixtures |
| 3 | `WikidataAPI` + `EntityCache`, Werte hinzufügen mit Rang, Qualifikatoren, Obergrenze | Parser mit Fixtures |
| 4 | `QSSchema` + Sidecar, Schema-Fenster, `QSGenerator`, Exportdialog | ja (Generator vollständig) |
| 5 | Pfad-Properties, Links über Formatter-URLs (P1630), Hilfe-Feinschliff, Hinweise für die KI-Anweisung | – |

Tests, die hinzukommen:

- Codec-Roundtrip mit stabiler Byte-Folge,
- tolerantes Lesen von Hand bearbeiteten JSONs,
- Sortieren und AutoFilter auf der Anzeige,
- QuickStatements-Generator: Gruppierung von CREATE/LAST, mehrere Werte, Formate für Zeit, Menge, Koordinate und einsprachigen Text, Gründe für Überspringen,
- Laden und Speichern der Sidecar-Datei, auch bei „Sichern unter“,
- Robustheit: zu große oder verschachtelte JSON-Zellen, analog zu `RobustnessTests`.

## 10. Entscheidungen und offene Fragen

Getroffen am 2026-12-08:

- Dienst für den Abgleich: wikidata-reconciliation.wmcloud.org, früher reconci.link (wie OpenRefine).
- Kandidaten: Top 3 werden in der Zelle gespeichert.
- Schema: Sidecar-Datei `‹Datei›.wikidata.json`.
- QuickStatements v1: Aussagen mit Qualifikatoren und Referenzen sowie neue Items (CREATE/LAST, Bezeichnungen). Kein Löschen, kein Abgleich mit bestehenden Aussagen.

- Export nur als QuickStatements-Datei (`.qs.txt`), ohne Link zum Öffnen.
- Sprache der Labels: `de`, dann `en`, dann `mul`, einstellbar.
- Dateivergleich: Wikidata-Zellen gelten als gleich, wenn ihre QID-Mengen gleich sind (Label, Kandidaten und Status werden ignoriert).
- Das Schema (Sidecar) wandert bei „Sichern unter“ in jedes Format mit.
- Links: Ein Klick auf die QID öffnet das Item auf wikidata.org, der Spaltenkopf zeigt einen Fortschrittsbalken (wie OpenRefine).

- Projekt-URL im User-Agent: `https://cividata.org` (vorläufig), also `CSVandMe/‹Version› (https://cividata.org)`.

Keine offenen Fragen.

## 11. Umsetzungsstand (2026-12-08)

Die Phasen 1–4 sind umgesetzt. Abweichungen vom Konzept und Ergänzungen:

- **Zusätzlicher Status `e` („nicht abgefragt“, orange):** Zellen, deren Anfrage fehlschlug oder nach einem Abbruch übrig blieb. Fehler bleiben also nicht als leere Zelle zurück. „Abgleich fortsetzen“ fragt genau diese Zellen neu ab, auf Wunsch auch die ohne Treffer.
- **Typvorschläge erst nach „Vorschau laden“** statt automatisch beim Öffnen. So geht kein Zellwert ohne ausdrückliche Aktion hinaus (Grundsatz 5).
- **AutoFilter-Statusgruppe:** nicht umgesetzt. Dafür gibt es „Unbestätigte zeigen“ (`rowSubset`) und den Statusbalken im Spaltenkopf.
- **Cache:** Labels liegen nur im Speicher. Property-Datentypen werden auf Platte gespeichert, unter `Caches/de.pluralog.csvandme.wikidata/`. Das ist ein eigenes Verzeichnis, weil `removeOldExports` alles in `Caches/de.pluralog.csvandme` nach einer Stunde löscht. Claims werden nicht auf Platte zwischengespeichert. „Werte hinzufügen“ behält je Paket nur die gewählten Properties, sonst lägen bei großen Spalten Gigabytes an Claims im Speicher.
- **Links:** Zeigehand-Cursor auf der QID, ohne Unterstreichung beim Überfahren. Ein Klick öffnet nur, wenn die Maus nicht gezogen wurde (Schwelle 4 pt).
- **QuickStatements:**
  - Zeilen mit einzelnen ungültigen Werten werden mit den gültigen Teilen exportiert. Der Dialog meldet sie als „Zeilen mit ungültigen Werten (diese Werte fehlen)“.
  - Texte mit `"`, TAB oder Zeilenumbruch werden ausgelassen.
  - Item-Zellen mit mehreren QIDs werden übersprungen.
  - Hinweisspalten, die selbst Wikidata-Spalten sind, liefern ihre erste QID als Wert.
- **GREL `parseJson()`:** nicht umgesetzt. Die `wd…`-Funktionen decken die Wikidata-Zellen ab.
- **Tests:**
  - `WikidataTests` (CMCore) und `CMWikidataTests/ParsingTests` laufen mit aufgezeichneten Fixtures.
  - `LiveTests` fragt die echten Dienste ab und läuft nur mit `CSVANDME_LIVE=1 make test`.
- **Phase 5 ist offen:** Pfad-Properties, Formatter-URL-Links, Hinweise für die KI-Anweisung.

### Ergänzung nach dem ersten Test (2026-12-08)

- **Kandidaten direkt in der Zelle** wie in OpenRefine:
  - Zeilen mit offenen Kandidaten werden höher. Je Kandidat stehen ✓ (diese Zelle) und ✓✓ (alle byte-gleichen Zellen der Spalte) davor, darunter „Neues Item“ (✓/✓✓) und „Suchen …“.
  - Variable Zeilenhöhen gibt es nur bis 200.000 Zeilen und nur, solange es offene Kandidaten gibt. Der Delegate meldet `heightOfRow` sonst nicht, weil NSTableView es für jede Zeile abfragt.
  - Die Anzeige ist in der Seitenleiste abschaltbar.
- **Wikidata-Seitenleiste links** (⌃⌘S, erscheint beim ersten Abgleich von selbst): Funktionen für die Cursorspalte und die Auswahl, dazu QuickStatements und Facetten je Wikidata-Spalte.
  - Urteil zum Anhaken: bestätigt, Kandidaten, kein Treffer, neu, nicht abgefragt, leer.
  - „Score des besten Kandidaten“ als Histogramm mit Bereich und „ohne Score“.
  - Mehrere Facetten, auch über mehrere Spalten, werden mit UND verknüpft. Jede Facette zählt wie in OpenRefine über die Zeilen, die die anderen Facetten erfüllen.
- **Über Identifier abgleichen:**
  - SPARQL mit `VALUES` auf query.wikidata.org.
  - Ein Item → bestätigt, keins → kein Treffer, mehrere → Kandidaten (bis 10), die nie automatisch zugeordnet werden.
  - Properties vom Datentyp `url` (z. B. P856) werden über die Domain verglichen, mit 8 URL-Varianten der Startseite. Einträge, die auf Unterseiten zeigen, werden nicht gefunden.
  - Die Zellwerte gehen an query.wikidata.org, der Dialog nennt vorher die Anzahl.

### Zweite Testrunde (2026-12-08)

- **Bedingungen beim Abgleich:** Property = Spalte oder fester Wert für alle Zeilen (z. B. P17 = Q183).
- **Zellen ohne Treffer:** Sie zeigen in der Zelle direkt „Neues Item“ (✓/✓✓) und „Suchen …“.
- **Kandidaten-Fenster:** Die Suche ist mit dem Zellwert vorausgefüllt.
- **„Alle unbestätigten als neues Item“** für eine Spalte (Status `c` und `n`), ein Widerrufen-Schritt.
- **QuickStatements:**
  - Neue Wertquelle „Feste Q-ID“ mit Wikidata-Suche.
  - Fester Wert, feste Q-ID und Heute stehen in der Auswahl vor den Spalten.
  - Referenzen lassen sich kopieren und einfügen (app-weit) und auf alle Aussagen übertragen.
- **„Nur einfügen, wenn kein Wert vorhanden“** je Aussage. Vor dem Export prüft SPARQL (`p:Pxx`), welche Items die Property schon haben.
  - Je Item und Property gilt nur die erste Zeile.
  - Schlägt die Prüfung fehl, entfallen diese Aussagen, damit nichts doppelt eingetragen wird.
- **Dialoge neu gegliedert:**
  - Der Abgleich hat nummerierte Schritte: Typ, Bedingungen, Optionen, Vorschau als Tabelle.
  - Das Schema hat Abschnitte für Item, Bezeichnungen und Aussagen. Jede Aussage ist eine Karte mit eingerückten Qualifikatoren und Referenzen.
  - Der Export zeigt die Vorschau als Tabelle und kann den Text auch in die Zwischenablage kopieren.
