csv|and|me
==========

Native Mac-App zum schnellen Ansehen und Bearbeiten von Tabellen —
auch sehr großer CSV-Dateien (getestet: 10 Mio. Zeilen / 830 MB,
vollständig indiziert in rund 1–2 Sekunden).

Öffnen:    CSV, TSV, TXT (beliebig getrennt oder feste Breite),
           XLSX, ODS, XML (generisch und Excel-2003-XML)
Sichern:   CSV, CSV (Excel, deutsch), TSV, XLSX, ODS


Bauen und starten
-----------------

    make run        # baut build/CSVandMe.app und öffnet sie
    make install    # ersetzt /Applications/CSVandMe.app
    make test       # Tests (braucht das volle Xcode)


Öffnen
------

Zeichensatz (auch UTF-16 wie bei Matomo-Exporten), Trennzeichen,
Texttrenner, feste Breite, Kopfzeile und Zahlenformat (1.234,56 vs.
1,234.56) werden automatisch erkannt — die Datei öffnet sofort.

Stimmt etwas nicht: Importoptionen mit ⌥⌘I (oder Klick auf „UTF-8 ·
Komma · Kopfzeile“ unten rechts). Das Panel entspricht dem Import-
Dialog von LibreOffice; jede Änderung wirkt sofort. Bei Tabellen mit
mehreren Blättern wird dort das Blatt gewählt.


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
  auch im Menü Bearbeiten).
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
- Alles ist mit ⌘Z widerrufbar. Geänderte Zellen haben ein rotes Eck.

Spalten (Rechtsklick auf den Kopf, Menüs Bearbeiten/Daten/Darstellung):
- Spalte links/rechts einfügen (Titel gleich vergeben).
- Ausblenden/einblenden — ausgeblendete Spalten bleiben beim Sichern
  erhalten; die Statusleiste zählt sie.
- Spalte teilen: an Komma, Semikolon, Leerzeichen, Tab, |, eigenem Text
  oder Regex; optional höchstens n Teile, Original entfernen.
- Spalten zusammenführen: Spalten anhaken und ordnen, Trenner wählen,
  leere Werte weglassen. Beides wirkt auf alle Zeilen, ein ⌘Z.

Spaltenprofil (⌥⌘P): Typ, gefüllt/leer, verschiedene Werte, Kennzahlen,
häufigste Werte (Klick filtert) und Auffälligkeiten — keine Zahl/kein
Datum, ungültige E-Mail/URL, PLZ ohne 5 Ziffern, abweichende
Schreibweisen, Leerzeichen am Rand, Zeilenumbrüche. „Zeilen zeigen“
blendet alle anderen aus, „Beheben mit GREL …“ schlägt eine Korrektur vor.

Mit Datei vergleichen (Menü Daten): gleich benannte Spalten zweier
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
Alle 75 Funktionen mit Beispielen: Hilfe → GREL-Hilfe (⌥⌘?) oder das
Fragezeichen im Fenster. 500.000 Zeilen dauern etwa eine Sekunde.

Duplikate suchen (⇧⌘D, Menü Daten): Spalten anhaken, in denen Zeilen
übereinstimmen müssen (vorausgewählt: markierte ganze Spalten, sonst alle).
Vergleich: genau, unscharf (Fingerprint wie in OpenRefine: Groß/klein,
Akzente, Satzzeichen und Wortreihenfolge egal) oder gleicher Klang
(Kölner Phonetik: Meier = Mayr). Optionen: Groß/klein ignorieren, Leerzeichen ignorieren, leere Zeilen nicht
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

Markiert man mehrere Zellen, zeigt die Statusleiste Anzahl der Zellen,
Zeichen, Wörter, Summe, Durchschnitt und Median (einstellbar unter ⌘,).


Sichern
-------

- CSV/TSV/TXT: ⌘S überschreibt die Datei im erkannten Format (gleicher
  Zeichensatz, gleiche Trennzeichen, gleiche Zeilenenden). Unveränderte
  Zeilen werden byte-genau übernommen.
- XLSX/ODS/XML werden nie überschrieben: ⌘S fragt nach einem neuen
  Namen (Vorgabe: gleicher Name als .csv im selben Ordner).
- Exportieren (⇧⌘E): Format wählbar, bei CSV auch Trennzeichen,
  Zeichensatz, Zeilenende und BOM — „CSV (Excel, deutsch)“ öffnet sich
  per Doppelklick sauber in einem deutschen Excel.
- In LibreOffice öffnen (⌥⌘L) / In Excel öffnen (⌥⌘X): unveränderte
  XLSX/ODS direkt, sonst als ODS bzw. XLSX-Kopie.

Gespeichert wird die aktuelle Sortierung; Filter blenden nur aus (beim
Export lässt sich „Nur gefilterte Zeilen“ wählen). Zeilen oberhalb von
„Ab Zeile“ werden — wie in LibreOffice — nicht mitgesichert.


Konvertieren per Kommandozeile
------------------------------

    CSVANDME_CONVERT=eingabe.xlsx CSVANDME_CONVERT_OUT=ausgabe.csv \
      build/CSVandMe.app/Contents/MacOS/CSVandMe

    CSVANDME_CONVERT_FORMAT=csvExcelGerman   (csv, csvExcelGerman, tsv, xlsx, ods)
    CSVANDME_BENCH=1                          misst Indizieren/Sortieren/Suche
