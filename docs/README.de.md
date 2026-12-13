CSVandMe – Advanced CSV Editor & Viewer
=======================================

*Deutsche Kurzübersicht für Anwenderinnen und Anwender. Englische Projektbeschreibung,
Build-Anleitung und Mitwirken: [README.md](../README.md).
Lizenz: Apache 2.0 ([LICENSE](../LICENSE)); Name und App-Icon sind
davon ausgenommen ([NOTICE](../NOTICE)).*

Native Mac-App zum schnellen Ansehen und Bearbeiten von Tabellen —
auch sehr großer CSV-Dateien (getestet: 10 Mio. Zeilen / 830 MB,
vollständig indiziert in rund 1–2 Sekunden).

Öffnen:    CSV, TSV, TXT (beliebig getrennt oder feste Breite),
           XLSX, ODS, XML (generisch und Excel-2003-XML), JSON — auch
           komprimiert (.csv.gz, .zip); bei mehreren Blättern fragt die
           App, welches; JSON-Listen zusammengefasst oder alle Ebenen
           flach (eine Spalte je Element); geänderte Dateien neu laden
Neu:       leere Tabelle (⌘N) oder aus der Zwischenablage (⌥⌘N) —
           Zellen aus Excel/Numbers, HTML-Tabellen aus dem Browser, CSV-Text
Sichern:   CSV, CSV für Excel, TSV, XLSX, ODS; Export auch als JSON,
           JSON Lines, Markdown, HTML, SQL, feste Breite; „Kopieren als …“
Reparieren: überzählige Felder zusammenführen, Zeichensalat (Ã¤ → ä),
           unsichtbare Zeichen entfernen
Prüfen:    Strukturprüfung beim Einlesen (abweichende Feldanzahl, offene
           Anführungszeichen, gemischte Zeilenenden), Spaltenprofil, Duplikate
Navigation: Gehe zu Zeile/Spalte (⌘J), Spalten fixieren, Ansicht teilen,
           Lesezeichen, Zeile als Formular (⇧⌘F), Zellinhalt mit
           eingerücktem JSON (⇧⌘I), bedingte Formatierung, VoiceOver
Füllen:    nach unten (⌘D), Reihe fortsetzen (Zahlen, Daten, „Posten 7“),
           Wert oder fortlaufende Nummern
Filtern:   AutoFilter, Schnellfilter in der Symbolleiste, Suche und
           GREL-Ausdrücke über mehrere Spalten; ein Filter-Chip in der
           Statusleiste zeigt alle aktiven Filter, einzeln entfernbar
Orientierung: Willkommensfenster mit zuletzt geöffneten Dateien und
           Beispieltabelle; Menüs nach Zweck (Tabelle, Daten, Analyse);
           Symbolleiste mit Menü „Analyse“ und optionalen Knöpfen
Mehrere Tabellen: Werte nachschlagen (SVERWEIS über Schlüsselspalten),
           Dateien anhängen, Gruppieren & Zusammenfassen (auch Kreuztabelle),
           in Dateien aufteilen, Vergleich mit Spaltenzuordnung
Abfragen: SQL über die offenen Tabellen (⌥⌘R), Prüfung gegen ein Schema
           (Frictionless Table Schema), Diagramme im Spaltenprofil
Automatisch: Kurzbefehle (umwandeln, Rezept anwenden, Profil, Tabelle
           aus Text), Dienste-Menü
Rezepte:   Verlauf aller Änderungen (⌥⌘Y); wiederholbare Schritte als
           Rezept (.cmrecipe) sichern und auf die nächste Lieferung oder
           einen ganzen Ordner anwenden; OpenRefine-Verläufe lesbar
Aussehen:  wie das System (Standard), hell, dunkel oder gemischt
           (Seitenleisten dunkel, Tabelle hell); Hervorhebungsfarbe (Rubinrot, in CSVandMe+ Smaragdgrün),
           Rahmen, Gitterlinien, Schrift, Zeilenhöhe (⌘, → Darstellung)
Wikidata:  Spalten abgleichen, Werte holen, QuickStatements exportieren
           (nur in CSVandMe+, siehe unten)

Zwei Varianten aus demselben Code:
- CSVandMe (App Store): ohne Wikidata, stellt keine Verbindung ins
  Internet her. Wikidata-Spalten aus CSVandMe+ werden als Text (Labels)
  angezeigt und beim Sichern unverändert übernommen.
- CSVandMe+: zusätzlich Menü „Wikidata“, Seitenleiste und
  QuickStatements. Eigene App (de.pluralog.csvandme.plus), lässt sich
  neben CSVandMe installieren; eigene Einstellungen.
- Die App-Store-Variante ist für die App Sandbox vorbereitet. In der
  Sandbox wird die Schema-Datei „‹Datei›.wikidata.json“ neben der Tabelle
  weder gelesen noch geschrieben (Zugriff nur auf die gewählte Datei).


Bauen und starten
-----------------

    make run        # baut build/CSVandMe.app (ohne Wikidata) und öffnet sie
    make install    # ersetzt /Applications/CSVandMe.app
    make run-plus   # baut build/CSVandMePlus.app (CSVandMe+, mit Wikidata)
    make install-plus   # ersetzt /Applications/CSVandMePlus.app
    make check      # baut beide Varianten (vor jedem Commit)
    make test       # Tests (braucht das volle Xcode)
    make strings    # String Catalog (Übersetzungen) mit dem Code abgleichen
    make app SANDBOX=1  # App-Store-Variante mit App Sandbox signieren

Sprache: Die Oberfläche gibt es auf Englisch, Deutsch, Französisch und
Spanisch; sie folgt der
Systemsprache und lässt sich unter Einstellungen (⌘,) → Allgemein →
Sprache ändern (gilt nach einem Neustart). Zahlen- und Datumsformate
folgen der Region in den Systemeinstellungen bzw. dem erkannten Format
der Datei, nicht der Sprache.
    CSVANDME_LIVE=1 make test   # zusätzlich gegen die echten Wikidata-Dienste


Öffnen
------

Zeichensatz (auch UTF-16 wie bei Matomo-Exporten), Trennzeichen,
Texttrenner, feste Breite, Kopfzeile und Zahlenformat (1.234,56 vs.
1,234.56) werden automatisch erkannt — die Datei öffnet sofort.

Stimmt etwas nicht: Importoptionen mit ⌥⌘I (oder Klick auf „UTF-8 ·
Komma · Kopfzeile“ unten rechts). Das Panel entspricht dem Import-
Dialog von LibreOffice; jede Änderung wirkt sofort. Bei Tabellen mit
mehreren Blättern wird dort das Blatt gewählt.

XML und JSON werden vereinfacht als Tabelle gezeigt:
- XML: das häufigste wiederholte Element wird die Zeile, Unterelemente
  und Attribute (@name) werden Spalten.
- JSON: jede Liste von Objekten wird ein Blatt (die größte zuerst),
  verschachtelte Felder werden Spalten mit Punkt („lobbyistIdentity.name“),
  Listen in einem Datensatz werden mit „; “ in einer Zelle
  zusammengefasst. Übrige Felder der obersten Ebene stehen im Blatt
  „Übrige Felder“. Spalten in Dateireihenfolge, Ganzzahlen exakt.
  Auch JSON Lines (.jsonl/.ndjson).


Betrachten
----------

- Doppelklick auf einen Spaltentitel sortiert: Text A–Z, Zahlen und
  Datumswerte absteigend (größte/neueste zuerst). Nochmal doppelklicken
  kehrt die Richtung um.
- Doppelklick auf den Trenner zwischen zwei Spaltenköpfen: die linke
  Spalte wird so breit wie ihr längster Text.
- Sortierung von Text: Groß/klein egal, Umlaute direkt nach ihrem
  Grundbuchstaben (A < Ä < B, O < Ö < P, U < Ü < V), ß wie „ss“.
- Klick auf den Pfeil im Spaltenkopf: sortieren (⇧ = weiteres
  Sortierkriterium) und filtern (Werteliste mit Häkchen, Bedingungen wie
  „enthält“, „größer als“, regulärer Ausdruck …). Gefilterte Spalten
  zeigen ein rotes Trichtersymbol.
- Suchen & Ersetzen (Lupe oder ⌘F, mit Ersetzen ⌥⌘F): Leiste über der
  Tabelle. Rechts steht, wie viele Treffer es gibt („12 Treffer in 9
  Zellen“). ⌘G / ⇧⌘G springt zum nächsten/vorherigen Treffer, Treffer
  sind gelb markiert. Optionen für Suchen und Ersetzen:
    Regex        regulärer Ausdruck; beim Ersetzen $1, $2 … für Gruppen
    Aa           Groß-/Kleinschreibung beachten (sonst auch ä = a)
    Nur Auswahl  nur in den gerade markierten Zellen
    Trichter     nur Zeilen mit Treffern anzeigen (mit „Nur Auswahl“:
                 Treffer in den markierten Spalten)
  „Alle ersetzen“ (⌘↩) wirkt auf alle angezeigten Zeilen bzw. die
  Auswahl und ist ein einziger Widerrufen-Schritt.
- Rechtsklick auf eine Zelle: „Nur … zeigen“ / „… ausblenden“.
- Filter zurücksetzen: Trichter-Knopf in der Symbolleiste oder ⇧⌥⌘L;
  einzelne Spalte: Rechtsklick auf den Kopf → „Filter entfernen“ (beides
  auch im Menü Tabelle).
- ⌘A markiert alles; Klick auf Zeilennummern markiert ganze Zeilen.


Bearbeiten
----------

- Doppelklick, ↩ oder einfach lostippen bearbeitet eine Zelle;
  ↩ / ⇥ übernimmt und springt weiter, Esc bricht ab.
- Neue Zeilen: unter der letzten Zeile steht immer eine leere Zeile (im
  Zeilenlineal „＋“). Hineintippen legt eine neue Zeile an, darunter
  erscheint die nächste leere. ⇥ springt zur nächsten Spalte, ↩ nach
  einer mit ⇥ erfassten Zeile zurück an den Zeilenanfang. Einfügen (⌘V)
  über das Tabellenende hinaus legt die nötigen Zeilen ebenfalls an.
- ⌫ leert markierte Zellen, ⌘C/⌘X/⌘V kopieren/einfügen (als Tabelle,
  kompatibel mit Excel/Numbers).
- ⌘⌫ löscht markierte Zeilen, ⌥⌘⌫ markierte Spalten.
- Spalten per Drag im Kopf verschieben, Titel per Rechtsklick ändern.
- Alles ist mit ⌘Z widerrufbar. Geänderte Zellen haben ein Eck in der
  Hervorhebungsfarbe.

Spalten (Rechtsklick auf den Kopf, Menüs Tabelle/Daten):
- Spalte links/rechts einfügen (Titel gleich vergeben).
- Ausblenden/einblenden — ausgeblendete Spalten bleiben beim Sichern
  erhalten; die Statusleiste zählt sie.
- Spalte teilen: an Komma, Semikolon, Leerzeichen, Tab, |, eigenem Text
  oder Regex; optional höchstens n Teile, Original entfernen.
- Spalten zusammenführen: Spalten anhaken und ordnen, Trenner wählen,
  leere Werte weglassen. Beides wirkt auf alle Zeilen, ein ⌘Z.

Spaltenprofil (⌥⌘P): Typ, gefüllt/leer, verschiedene Werte, Kennzahlen,
häufigste Werte (Klick filtert) und Auffälligkeiten — keine Zahl/kein
Datum, ungültige E-Mail/URL, PLZ abweichend vom üblichen Format der Spalte, abweichende
Schreibweisen, Leerzeichen am Rand, Zeilenumbrüche. „Zeilen zeigen“
blendet alle anderen aus, „Beheben mit GREL …“ schlägt eine Korrektur vor.

Mit Datei vergleichen (Menü Analyse): gleich benannte Spalten zweier
Dateien über Schlüsselspalte(n) oder Zeilenposition vergleichen —
unverändert, geändert, nur hier, nur dort. „Unterschiede markieren“
färbt geänderte Zellen blau (Tooltip: Wert dort), Bericht und neue
Zeilen lassen sich exportieren.

Hilfe (⌘?): alle Funktionen mit Beispielen, Tastenkürzel und die
GREL-Referenz, durchsuchbar.

Spalte umwandeln mit GREL (⌥⌘U, Menü Daten oder Rechtsklick): ein
Ausdruck in der Sprache von OpenRefine wird auf jede markierte Zelle
angewendet, mit Live-Vorschau und Zähler für Änderungen und Fehler.
  value.trim().toTitlecase()
  value.toDate().toString("dd.MM.yyyy")
  [Strasse] + " " + [Hausnummer]          (andere Spalten per [Titel])
  round([einwohner_gemeinde].toNumber() / 1000, 1)
„Vorlagen“ enthält fertige Umwandlungen (Datum, Zahlen, Leerzeichen,
Domain aus URL …). Bei Fehlern: Original behalten, leeren oder
Fehlermeldung eintragen. Ergebnis auf Wunsch in eine neue Spalte.
Alle 77 Funktionen mit Beispielen: Hilfe → GREL-Hilfe (⌥⌘?) oder das
Fragezeichen im Fenster. 500.000 Zeilen dauern etwa eine Sekunde.

Duplikate suchen (⇧⌘D, Menü Analyse): Spalten anhaken, in denen Zeilen
übereinstimmen müssen (vorausgewählt: markierte ganze Spalten, sonst alle).
Vergleich: genau, unscharf (Fingerprint wie in OpenRefine: Groß/klein,
Akzente, Satzzeichen und Wortreihenfolge egal) oder gleicher Klang
(Kölner Phonetik für deutsche Namen: Meier = Mayr; Soundex für englische:
Smith = Smyth). Optionen: Groß/klein ignorieren, Leerzeichen ignorieren, leere Zeilen nicht
als Duplikat, bei Filter nur angezeigte Zeilen. Ergebnis mit den größten
Gruppen; dann
- „Wiederholungen löschen“: das erste Vorkommen bleibt (⌘Z widerruft),
- „Exportieren …“: alle betroffenen Zeilen oder nur die Wiederholungen
  als CSV, TSV, XLSX oder ODS.
500.000 Zeilen dauern etwa eine Sekunde.

KI-Anweisung (⌥⌘K, Menü Daten oder Rechtsklick auf den Spaltenkopf):
eine Anweisung in eigenen Worten, z. B. „Anonymisieren“, „Mit zufälligen
Tiernamen füllen“, „In Großbuchstaben“, „Ins Englische übersetzen“.
Wirkt auf genau die markierten Zellen — eine Zelle, ein Bereich, ganze
Zeilen (Klick auf die Zeilennummer) oder Spalten (Klick auf den Kopf),
auch mehrere Bereiche mit ⌘. Auch im Rechtsklick-Menü der Zellen. Erst kommt eine Vorschau, dann
„Übernehmen“ (ein Widerrufen-Schritt). Läuft lokal mit Apple Intelligence
(macOS 26, Apple Intelligence eingeschaltet) — keine Daten verlassen den Mac.
- Andere Spalten einbeziehen: einfach beim Namen nennen, z. B.
  „Erstelle einen Seitentitel aus der URL in Spalte loc“. Ist die genannte
  Spalte selbst markiert, landet das Ergebnis automatisch in einer neuen
  Spalte rechts daneben (Schalter „Ergebnis in neue Spalte“, Titel
  änderbar); sonst in der markierten Spalte, z. B. einer leeren.
- Anonymisieren: Namen → „Person 1, 2 …“, E-Mails → nutzer1@example.com,
  Telefon/IBAN/Nummern → Ziffern zufällig (Format bleibt). Gleiche Werte
  bekommen dasselbe Ergebnis. Art in der Vorschau umstellbar.
- Füllen, fester Wert, Groß/klein, Leerzeichen, Muster: schnell, auch bei
  Millionen Zeilen (die KI plant nur, rechnen tut die App).
- Umformen nach festen Regeln (Datum, Teile, Rechnen): die KI schreibt
  einen GREL-Ausdruck, prüft ihn am ersten Wert und zeigt ihn an —
  „Im GREL-Editor bearbeiten“ öffnet ihn zum Nachbessern.
- Übersetzen, korrigieren, kategorisieren …: die KI bearbeitet jeden
  verschiedenen Wert einzeln (höchstens 10.000, etwa 1 s je
  12 Werte; die Restzeit wird angezeigt). Das lokale Modell ist klein — Vorschau prüfen, besonders bei
  Datumsangaben und Zahlen.

Wikidata (nur CSVandMe+; Menü Wikidata, ⌥⌘W):
- Spalte abgleichen: wie „Reconcile“ in OpenRefine über den Dienst
  wikidata-reconciliation.wmcloud.org. Typ (z. B. Stadt Q515) und
  weitere Spalten als Hinweis (z. B. „Land“ → P17) verbessern die
  Treffer — als Bedingung auch ein fester Wert für alle Zeilen (P17 =
  Q183, bei Item-Properties per Suche: „Deutschland“ → Q183); „Vorschau laden“ fragt 8 Werte ab und schlägt Typen vor.
  Mehrere Werte je Zelle („Berlin; Hamburg“) gehen auch. Das Ergebnis
  landet immer in einer NEUEN Spalte „… (Wikidata)“, ein ⌘Z.
- Über Identifier abgleichen: Website (Domain), EU-Transparenzregister,
  LEI, GND, Lobbyregister … per SPARQL. Genau ein Item mit dem Wert →
  bestätigt, keins → kein Treffer, mehrere → Kandidaten zur Auswahl.
  Eine Namensspalte liefert den Namen für die Zelle; ohne Treffer wird
  auf Wunsch über den Namen gesucht (nur Vorschläge, nie bestätigt).
- Seitenleiste (⌃⌘S): Funktionen und Facetten je Wikidata-Spalte wie in
  OpenRefine — Urteil zum Anhaken, Score als Histogramm mit Bereich;
  mehrere Facetten/Spalten gleichzeitig (UND).
- Kandidaten stehen direkt in der Zelle (Zeile wird höher): ✓ bestätigt
  diese Zelle, ✓✓ alle gleichen Zellen; „Neues Item“, „Suchen …“ (auch
  bei Zellen ohne Treffer). Abschaltbar; über 200.000 Zeilen nur per
  Doppelklick. „Alle unbestätigten als neues Item“ für eine ganze Spalte.
- In der Wikidata-Spalte: Punkt grün = bestätigt, gelb = Kandidaten,
  grau = kein Treffer, blau = neues Item, orange = nicht abgefragt
  (z. B. nach Abbruch — „Abgleich fortsetzen“ holt sie nach). Der
  Balken im Spaltenkopf zeigt die Anteile. Klick auf die QID öffnet
  wikidata.org; Doppelklick oder ↩ zeigt die Kandidaten zum Bestätigen
  (für alle gleichen Zellen), Suchen, „Neues Item“, „Kein Treffer“.
  „Unbestätigte zeigen“ blendet den Rest aus.
- Werte hinzufügen: je Property eine neue Spalte, mehrere Werte pro
  Feld, wahlweise mit Qualifikatoren (z. B. P580 Startzeitpunkt).
- „Spalte mit QIDs übernehmen“: Spalte mit Q64 oder Wikidata-URLs wird
  ohne Suche zur Wikidata-Spalte.
- Gespeichert wird jede Zelle als kleines JSON ({"wd":1,…}) — übersteht
  CSV, XLSX und ODS. Sortieren/Filtern nutzt die Labels; „Als Text (QID,
  Label)“ macht zwei einfache Spalten. GREL: wdIds(value), wdLabels(value)…
- QuickStatements: im Schema Item-Spalte, Bezeichnungen und Aussagen
  (Property = fester Wert, feste Q-ID, „heute“ oder Spalte, mit
  Qualifikatoren und Referenzen; bei einsprachigem Text wie Titel P1476
  wird die Sprache abgefragt, bei Mengen wie Spenden P8093 die
  Währung bzw. Einheit (Pflicht, wenn die Property eine verlangt) —
  Der Export prüft die Einschränkungen der Properties (Format, Einheit,
  Wertebereich, Pflicht-Qualifikatoren, Referenz, nur ein Wert …) und
  listet Verstöße als Warnungen mit „Zeilen zeigen“ —
  Referenzen kopier- und auf alle
  Aussagen übertragbar; „nur wenn noch kein Wert vorhanden“ prüft per
  SPARQL, wahlweise je Qualifikatorwert, z. B. Spenden je Jahr) festlegen; es liegt als „Datei.wikidata.json“ neben der
  Tabelle. Der Export zeigt Vorschau und übersprungene Zeilen und sichert
  eine .qs.txt (Name mit Datum und Uhrzeit) für quickstatements.toolforge.org. Bei Item-Properties
  werden Werte ohne QID (Text, Kandidaten, kein Treffer) still ignoriert.
- Datenschutz: nur beim Abgleich (und in der Vorschau) gehen Zellwerte an
  den Abgleichsdienst; der Dialog nennt vorher die Anzahl. Sonst werden
  nur QIDs/Property-Nummern bei www.wikidata.org abgefragt. Dienst,
  Sprache und parallele Anfragen: Einstellungen (⌘,) → Wikidata.

Markiert man mehrere Zellen, zeigt die Statusleiste Anzahl der Zellen,
Zeichen, Wörter, Summe, Durchschnitt und Median (einstellbar unter ⌘,).


Sichern
-------

- CSV/TSV/TXT: ⌘S überschreibt die Datei im erkannten Format (gleicher
  Zeichensatz, gleiche Trennzeichen, gleiche Zeilenenden). Unveränderte
  Zeilen werden byte-genau übernommen.
- XLSX/ODS/XML/JSON werden nie überschrieben: ⌘S fragt nach einem neuen
  Namen (Vorgabe: gleicher Name als .csv im selben Ordner).
- Exportieren (⇧⌘E): Format wählbar, bei CSV auch Trennzeichen,
  Zeichensatz, Zeilenende und BOM — „CSV für Excel“ öffnet sich per
  Doppelklick sauber in Excel (UTF-8 mit BOM, Listentrennzeichen der
  Region: Semikolon bei Dezimalkomma, sonst Komma).

Gespeichert wird die aktuelle Sortierung; Filter blenden nur aus (beim
Export lässt sich „Nur gefilterte Zeilen“ wählen). Zeilen oberhalb von
„Ab Zeile“ werden — wie in LibreOffice — nicht mitgesichert.


Konvertieren per Kommandozeile
------------------------------

    CSVANDME_CONVERT=eingabe.xlsx CSVANDME_CONVERT_OUT=ausgabe.csv \
      build/CSVandMe.app/Contents/MacOS/CSVandMe

    CSVANDME_CONVERT_FORMAT=csvExcel         (csv, csvExcel, tsv, xlsx, ods)
    CSVANDME_BENCH=1                          misst Indizieren/Sortieren/Suche
