import AppKit
import CMCore
import SwiftUI

/// Hilfefenster der App (eins für alle Dokumente).
enum AppHelpWindow {
    private static var controller: NSWindowController?
    private static let nav = HelpNavigation()

    static func show(_ section: HelpSection = .overview) {
        nav.section = section
        nav.search = ""
        if let c = controller {
            c.window?.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: AppHelpView(nav: nav))
        let w = NSWindow(contentViewController: host)
        w.title = "csv|and|me-Hilfe"
        w.setContentSize(NSSize(width: 900, height: 680))
        w.styleMask.insert(.resizable)
        w.setFrameAutosaveName("AppHelp")
        let c = NSWindowController(window: w)
        controller = c
        c.showWindow(nil)
    }
}

final class HelpNavigation: ObservableObject {
    @Published var section: HelpSection? = .overview
    @Published var search = ""
}

enum HelpSection: Hashable {
    case overview, open, view, filter, find, edit, columns, profile, duplicates, compare, pseudonyms, wikidata, ai, save, shortcuts
    case grelBasics, grel(GRELCategory), grelTemplates

    static let app: [HelpSection] = [.overview, .open, .view, .filter, .find, .edit, .columns, .profile,
                                     .duplicates, .compare, .pseudonyms, .wikidata, .ai, .save, .shortcuts]
    static let grelSections: [HelpSection] = [.grelBasics] + GRELCategory.allCases.map { .grel($0) } + [.grelTemplates]

    var title: String {
        switch self {
        case .overview: "Überblick"
        case .open: "Öffnen & Importieren"
        case .view: "Ansehen & Sortieren"
        case .filter: "Filtern"
        case .find: "Suchen & Ersetzen"
        case .edit: "Bearbeiten"
        case .columns: "Spalten"
        case .profile: "Spaltenprofil"
        case .duplicates: "Duplikate"
        case .compare: "Dateien vergleichen"
        case .pseudonyms: "IDs statt Personendaten"
        case .wikidata: "Wikidata & QuickStatements"
        case .ai: "KI-Anweisung"
        case .save: "Sichern & Exportieren"
        case .shortcuts: "Tastenkürzel"
        case .grelBasics: "GREL – Grundlagen"
        case .grel(let c): c.rawValue
        case .grelTemplates: "GREL-Vorlagen"
        }
    }

    var icon: String {
        switch self {
        case .overview: "house"
        case .open: "folder"
        case .view: "arrow.up.arrow.down"
        case .filter: "line.3.horizontal.decrease.circle"
        case .find: "magnifyingglass"
        case .edit: "pencil"
        case .columns: "rectangle.split.3x1"
        case .profile: "chart.bar.doc.horizontal"
        case .duplicates: "square.on.square"
        case .compare: "arrow.left.arrow.right.square"
        case .pseudonyms: "person.badge.key"
        case .wikidata: "globe"
        case .ai: "apple.intelligence"
        case .save: "square.and.arrow.down"
        case .shortcuts: "keyboard"
        case .grelBasics: "function"
        case .grelTemplates: "wand.and.stars"
        case .grel(let c):
            switch c {
            case .text: "textformat"
            case .split: "scissors"
            case .search: "text.magnifyingglass"
            case .number: "number"
            case .date: "calendar"
            case .array: "list.bullet"
            case .logic: "arrow.triangle.branch"
            case .convert: "arrow.left.arrow.right"
            case .wikidata: "globe"
            }
        }
    }
}

/// Baustein eines Hilfetexts.
enum HelpBlock {
    case p(String)
    case h(String)
    case code(String)
    case bullets([String])
    case keys([(String, String)])
    /// Beispiel: Titel und Schritte
    case example(String, [String])

    var text: String {
        switch self {
        case .p(let s), .h(let s), .code(let s): s
        case .bullets(let b): b.joined(separator: " ")
        case .keys(let k): k.map { $0.0 + " " + $0.1 }.joined(separator: " ")
        case .example(let t, let s): t + " " + s.joined(separator: " ")
        }
    }
}

struct AppHelpView: View {
    @ObservedObject var nav: HelpNavigation

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.section) {
                Section("csv|and|me") {
                    ForEach(HelpSection.app, id: \.self) { s in Label(s.title, systemImage: s.icon).tag(s) }
                }
                Section("GREL-Ausdrücke") {
                    ForEach(HelpSection.grelSections, id: \.self) { s in Label(s.title, systemImage: s.icon).tag(s) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if nav.search.isEmpty {
                        page(nav.section ?? .overview)
                    } else {
                        searchResults
                    }
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .searchable(text: $nav.search, placement: .toolbar, prompt: "Hilfe durchsuchen")
    }

    @ViewBuilder private func page(_ s: HelpSection) -> some View {
        Text(s.title).font(.largeTitle.bold()).padding(.bottom, 4)
        switch s {
        case .grel(let c): functionList(GRELLibrary.docs.filter { $0.category == c })
        case .grelTemplates: templates
        default: ForEach(Array((HelpContent.pages[s] ?? []).enumerated()), id: \.offset) { _, b in block(b) }
        }
    }

    private var searchResults: some View {
        let q = nav.search
        let pages = (HelpSection.app + [.grelBasics]).filter { s in
            s.title.localizedCaseInsensitiveContains(q)
                || (HelpContent.pages[s] ?? []).contains { $0.text.localizedCaseInsensitiveContains(q) }
        }
        let fns = GRELLibrary.docs.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.summary.localizedCaseInsensitiveContains(q) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Suche „\(q)“").font(.title.bold())
            if pages.isEmpty && fns.isEmpty { Text("Nichts gefunden.").foregroundStyle(.secondary) }
            if !pages.isEmpty {
                Text("Themen").font(.headline)
                ForEach(pages, id: \.self) { s in
                    Button { nav.search = ""; nav.section = s } label: { Label(s.title, systemImage: s.icon) }
                        .buttonStyle(.link)
                }
            }
            if !fns.isEmpty {
                Text("GREL-Funktionen").font(.headline).padding(.top, 6)
                functionList(fns)
            }
        }
    }

    @ViewBuilder private func block(_ b: HelpBlock) -> some View {
        switch b {
        case .p(let s):
            Text(LocalizedStringKey(s)).fixedSize(horizontal: false, vertical: true)
        case .h(let s):
            Text(s).font(.title3.bold()).padding(.top, 10)
        case .code(let s):
            Text(s)
                .font(.system(.callout, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(LocalizedStringKey(i)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .keys(let pairs):
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    GridRow {
                        Text(p.0).font(.system(.body, design: .monospaced)).frame(minWidth: 90, alignment: .leading)
                        Text(p.1)
                    }
                }
            }
        case .example(let title, let steps):
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "lightbulb").font(.headline)
                ForEach(Array(steps.enumerated()), id: \.offset) { i, st in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(LocalizedStringKey(st)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
        }
    }

    private func functionList(_ docs: [GRELFunctionDoc]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(docs) { d in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(d.signature).font(.system(.body, design: .monospaced).bold())
                        if d.isExtension {
                            Text("csv|and|me")
                                .font(.caption2)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                .help("Erweiterung — in OpenRefine nicht vorhanden")
                        }
                    }
                    Text(d.summary).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(d.example).font(.system(.callout, design: .monospaced))
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                        Text(d.result).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                }
                Divider()
            }
        }
    }

    private var templates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Im Fenster „Spalte umwandeln (GREL)“ unter „Vorlagen“ mit einem Klick einsetzbar.")
                .foregroundStyle(.secondary)
            ForEach(GRELTemplate.all, id: \.group) { g in
                Text(g.group).font(.headline).padding(.top, 6)
                ForEach(g.items) { t in
                    HStack(alignment: .firstTextBaseline) {
                        Text(t.title).frame(width: 280, alignment: .leading)
                        Text(t.expression).font(.system(.callout, design: .monospaced))
                    }
                }
            }
        }
    }
}

/// Texte der Hilfe. Markdown (**fett**, `Code`) in Absätzen und Aufzählungen.
enum HelpContent {
    static let pages: [HelpSection: [HelpBlock]] = [
        .overview: [
            .p("csv|and|me ist ein schneller Betrachter und Editor für Tabellen — auch für sehr große CSV-Dateien (10 Mio. Zeilen öffnen in wenigen Sekunden). Alles bleibt auf dem Mac — nur wenn du einen Wikidata-Abgleich startest, gehen die Werte dieser Spalte an den Abgleichsdienst."),
            .h("Was die App kann"),
            .bullets([
                "**Öffnen:** CSV, TSV, TXT (beliebige Trenner, feste Breite), XLSX, ODS, XML, JSON — Zeichensatz, Trenner und Kopfzeile werden erkannt.",
                "**Ansehen:** sortieren, filtern wie in Excel (AutoFilter), suchen und ersetzen mit regulären Ausdrücken.",
                "**Bearbeiten:** Zellen, Zeilen und Spalten; Spalten teilen, zusammenführen, ausblenden.",
                "**Prüfen:** Spaltenprofil mit Auffälligkeiten, Duplikate (auch unscharf), Vergleich mit einer zweiten Datei.",
                "**Umwandeln:** GREL-Ausdrücke wie in OpenRefine, oder eine KI-Anweisung in eigenen Worten (Apple Intelligence, lokal).",
                "**Wikidata:** Spalten mit Wikidata abgleichen (wie in OpenRefine), Werte wie „ist ein(e)“ oder Einwohnerzahl holen und Aussagen für QuickStatements exportieren.",
                "**Sichern:** CSV, „CSV (Excel, deutsch)“, TSV, XLSX, ODS.",
            ]),
            .h("Grundprinzip"),
            .p("Die Originaldatei bleibt unverändert, bis du sicherst. Jede Änderung lässt sich mit **⌘Z** widerrufen; geänderte Zellen haben ein rotes Eck. Filter und Suche blenden nur aus — gesichert wird immer die ganze Tabelle in der aktuellen Sortierung."),
            .example("Erste Schritte", [
                "Datei per Doppelklick oder **⌘O** öffnen.",
                "Stimmt die Erkennung nicht (z. B. alles in einer Spalte), unten rechts auf „UTF-8 · Komma · Kopfzeile“ klicken und Trenner/Zeichensatz ändern.",
                "Doppelklick auf einen Spaltenkopf sortiert, Klick auf den Pfeil im Kopf filtert.",
                "Mit **⌘S** sichern.",
            ]),
        ],
        .open: [
            .p("Beim Öffnen erkennt die App Zeichensatz (auch UTF-16), Trennzeichen, Texttrenner, feste Breite, Kopfzeile und Zahlenformat (1.234,56 oder 1,234.56). Das Fenster erscheint sofort; sehr große Dateien werden im Hintergrund fertig eingelesen (Fortschritt unten rechts)."),
            .h("Importoptionen (⌥⌘I)"),
            .p("Das Seitenfeld entspricht dem Importdialog von LibreOffice; jede Änderung wirkt sofort:"),
            .bullets([
                "**Zeichensatz** und **Sprache** (Zahl- und Datumsformat).",
                "**Ab Zeile** — Zeilen davor werden übersprungen (z. B. Titelzeilen über der Tabelle).",
                "**Erste Zeile ist Kopfzeile.**",
                "**Getrennt** (Tabulator, Komma, Semikolon, Leerzeichen, eigenes Zeichen) oder **feste Breite**.",
                "**Felder in Anführung als Text** — „00123“ bleibt Text statt Zahl.",
                "Bei XLSX/ODS/JSON mit mehreren Blättern wird hier das **Blatt** gewählt.",
            ]),
            .example("Matomo-Export mit Umlautsalat", [
                "Datei öffnen — UTF-16 wird automatisch erkannt.",
                "Sieht es trotzdem falsch aus: ⌥⌘I → Zeichensatz auf „UTF-16“ bzw. „Windows-1252“ stellen.",
            ]),
            .h("XML und JSON"),
            .p("Beide werden vereinfacht als Tabelle gezeigt. Bei **XML** wird das häufigste wiederholte Element zur Zeile, Unterelemente und Attribute (`@name`) werden Spalten; Excel-2003-XML wird blattweise gelesen."),
            .p("Bei **JSON** wird jede Liste von Objekten ein eigenes **Blatt** — die größte zuerst, Auswahl unter ⌥⌘I. Übrige Felder der obersten Ebene (z. B. Quelle, Datum, Anzahl) stehen im Blatt „Übrige Felder“."),
            .bullets([
                "Verschachtelte Felder werden Spalten mit Punkt: `lobbyistIdentity.name`, `donators.totalDonationsEuro.from`.",
                "Listen innerhalb eines Datensatzes werden in einer Zelle mit „; “ zusammengefasst, z. B. „Kultur; Digitalisierung; Urheberrecht“.",
                "Spalten erscheinen in der Reihenfolge der Datei. Ganzzahlen bleiben exakt (auch sehr lange IDs), Dezimalzahlen bekommen das Dezimalzeichen der Sprache, Wahrheitswerte stehen als `true`/`false`.",
                "Auch **JSON Lines** (.jsonl/.ndjson, ein Datensatz pro Zeile) und Listen von Listen (Zeilen direkt) werden gelesen.",
                "XML und JSON werden nie überschrieben — ⌘S fragt nach einem neuen Namen, z. B. als CSV oder XLSX.",
            ]),
            .example("Export aus dem Lobbyregister", [
                "Die .json-Datei öffnen — das Blatt „results“ zeigt eine Zeile pro Eintrag.",
                "Spalte `activitiesAndInterests.fieldsOfInterest.de` enthält alle Interessenbereiche; mit dem Filter „enthält“ z. B. nach „Klimaschutz“ suchen.",
                "Mit **⇧⌘E** als „CSV (Excel, deutsch)“ oder XLSX exportieren.",
            ]),
        ],
        .view: [
            .bullets([
                "**Doppelklick auf einen Spaltenkopf** sortiert: Text A–Z, Zahlen und Datumswerte absteigend. Nochmal: umgekehrt.",
                "**Mehrere Sortierkriterien:** im Spaltenmenü (Pfeil im Kopf) mit gedrückter ⇧-Taste sortieren.",
                "Text wird ohne Rücksicht auf Groß/Klein sortiert, Umlaute direkt nach dem Grundbuchstaben (A < Ä < B), ß wie „ss“.",
                "**Doppelklick auf den Trenner zwischen zwei Köpfen:** Spalte so breit wie ihr längster Text.",
                "**Schrift:** ⌘+ / ⌘− / ⌘0. **Spaltenbreiten anpassen** im Menü Darstellung.",
                "**Zeilen markieren:** Klick auf die Zeilennummer, ⇧-Klick für einen Bereich, ⌘-Klick für einzelne. **Spalten:** Klick auf den Kopf. **Alles:** ⌘A.",
            ]),
            .h("Statusleiste"),
            .p("Unten links stehen für die Markierung Anzahl, Zeichen, Wörter, Summe, Durchschnitt und Median (einstellbar unter **⌘,**). Ein oranges Warnzeichen vor Σ, Ø und Median heißt: Nicht alle gefüllten markierten Zellen sind Zahlen, ein Teil fehlt also in der Berechnung (Tooltip zeigt, wie viele). Steckt dahinter eine falsch erkannte Sprache (Dezimalkomma vs. Dezimalpunkt), im Inspektor (⌥⌘I) umstellen. Rechts: Zeilen (bei Filter „x von y“), Spalten und ausgeblendete Spalten, Format der Datei."),
            .p("Sortieren ändert die Reihenfolge beim Sichern und ist widerrufbar; „Sortierung aufheben“ stellt die Originalreihenfolge her."),
            .h("Einstellungen (⌘,)"),
            .bullets([
                "**Schriftgröße** der Tabelle für alle Fenster (⌘+ / ⌘− ändern sie ebenfalls).",
                "**Zeichensatz, wenn kein UTF-8:** gilt für Dateien ohne erkennbares UTF-8 oder UTF-16 — meist Windows-1252 (ältere Excel-Exporte), sonst z. B. ISO-8859-1 oder Mac Roman. UTF-8 und UTF-16 werden immer automatisch erkannt.",
                "**Statistik in der Statusleiste:** welche Werte (Zeichen, Wörter, Summe, Durchschnitt, Median) für die Markierung angezeigt werden.",
            ]),
        ],
        .filter: [
            .p("Klick auf den kleinen Pfeil im Spaltenkopf (oder **⇧⌘L**) öffnet den AutoFilter der Spalte. Gefilterte Spalten zeigen ein rotes Trichtersymbol."),
            .bullets([
                "**Werteliste:** Häkchen an/aus. „Keine“ blendet alles aus, dann gezielt anhaken — das funktioniert auch bei Spalten mit sehr vielen verschiedenen Werten.",
                "**Bedingungen:** enthält, beginnt mit, ist gleich, größer/kleiner als, ist leer, regulärer Ausdruck …",
                "**Rechtsklick auf eine Zelle:** „Nur … zeigen“ oder „… ausblenden“.",
                "**Filter entfernen:** im Spaltenmenü bzw. Rechtsklick auf den Kopf; **alle Filter:** ⇧⌥⌘L oder Trichter-Knopf in der Symbolleiste.",
            ]),
            .p("Spaltenprofil und Dateivergleich können ebenfalls „nur bestimmte Zeilen zeigen“ — der Grund steht dann unten in der Statusleiste, „Alle Filter entfernen“ hebt es auf."),
            .example("Nur Organisationen in Köln ohne Geodaten", [
                "Filter der Spalte „Ort“: „Keine“, dann „Köln“ anhaken, „Anwenden“.",
                "Filter der Spalte „lat“: Bedingung „ist leer“.",
            ]),
        ],
        .find: [
            .p("**⌘F** öffnet die Suchleiste über der Tabelle, **⌥⌘F** mit Ersetzen. Treffer sind gelb, rechts steht „12 Treffer in 9 Zellen“. **⌘G / ⇧⌘G** springt zum nächsten/vorherigen Treffer."),
            .keys([("Regex", "regulärer Ausdruck; beim Ersetzen $1, $2 … für Gruppen"),
                   ("Aa", "Groß-/Kleinschreibung beachten (sonst findet a auch ä)"),
                   ("Nur Auswahl", "nur in den markierten Zellen"),
                   ("Trichter", "nur Zeilen mit Treffern anzeigen")]),
            .p("„Alle ersetzen“ (**⌘↩**) wirkt auf alle angezeigten Zeilen bzw. die Auswahl und ist ein einziger Widerrufen-Schritt."),
            .example("Datum 2024-03-12 → 12.03.2024 mit Ersetzen", [
                "⌥⌘F, „Regex“ einschalten.",
                "Suchen: `(\\d{4})-(\\d{2})-(\\d{2})` — Ersetzen: `$3.$2.$1`",
                "„Alle ersetzen“. (Alternativ: GREL-Vorlage „Datum → 12.03.2024“.)",
            ]),
        ],
        .edit: [
            .bullets([
                "**Zelle bearbeiten:** Doppelklick, ↩ oder einfach lostippen. ↩ / ⇥ übernimmt und springt weiter, Esc bricht ab.",
                "**⌫** leert markierte Zellen; **⌘C / ⌘X / ⌘V** kopieren und einfügen als Tabelle — kompatibel mit Excel und Numbers. Längere Einfügungen legen neue Zeilen an.",
                "**Neue Zeile:** in die letzte Zeile mit „＋“ tippen.",
                "**Zeilen löschen:** ⌘⌫, **Spalten löschen:** ⌥⌘⌫.",
                "**Rechtsklick auf eine Zeilennummer** (oder mehrere markierte): ausschneiden, kopieren (auch mit Spaltentiteln, z. B. für E-Mails), einfügen, Inhalte löschen; **Zeilen oberhalb/unterhalb einfügen** (so viele wie markiert), **duplizieren**, löschen; **nur diese Zeilen zeigen** oder **exportieren**. Zeilen einfügen und duplizieren geht auch über das Menü Bearbeiten.",
                "Eingefügte Zeilen bleiben an ihrer Stelle — auch nach Filtern und „Sortierung aufheben“. Eine neue Sortierung ordnet sie wie alle anderen ein.",
                "**Spaltentitel ändern:** Rechtsklick auf den Kopf.",
                "Alles ist mit **⌘Z** widerrufbar; geänderte Zellen haben ein rotes Eck.",
            ]),
        ],
        .columns: [
            .h("Einfügen, verschieben, löschen"),
            .bullets([
                "**Spalte links/rechts einfügen:** Rechtsklick auf den Kopf oder Menü Bearbeiten — danach gleich den Titel vergeben.",
                "**Verschieben:** Spaltenkopf ziehen.",
                "**Löschen:** ⌥⌘⌫ — die Spalte fehlt dann auch beim Sichern.",
            ]),
            .h("Ausblenden und einblenden"),
            .p("Rechtsklick auf den Kopf → **„Spalte ausblenden“** (auch für mehrere markierte). Ausgeblendete Spalten bleiben beim Sichern erhalten — sie sind nur aus dem Weg. Einblenden: Rechtsklick auf einen Kopf → „Ausgeblendete Spalten“ oder Darstellung → „Alle Spalten einblenden“. Die Statusleiste zeigt, wie viele ausgeblendet sind."),
            .h("Spalte teilen"),
            .p("Daten → **„Spalte teilen …“**: an Komma, Semikolon, Leerzeichen, Tabulator, |, eigenem Text oder regulärem Ausdruck. Optional höchstens n Teile (Rest bleibt im letzten), Leerzeichen um die Teile entfernen, Original danach entfernen. Die neuen Spalten heißen „Titel 1“, „Titel 2“ …"),
            .example("„Max Muster“ in Vor- und Nachname", [
                "Spalte „Name“ markieren, Daten → Spalte teilen.",
                "Trennen an: Leerzeichen, „Höchstens 2 Teile“ (sonst wird „Anna Maria Muster“ dreigeteilt).",
                "Titel z. B. „Name“ → ergibt „Name 1“ und „Name 2“; danach per Rechtsklick umbenennen.",
            ]),
            .h("Spalten zusammenführen"),
            .p("Daten → **„Spalten zusammenführen …“**: Spalten anhaken (vorausgewählt: die markierten), Reihenfolge mit ↑ ↓, Trenner (z. B. Leerzeichen oder „, “). „Leere Werte weglassen“ verhindert doppelte Trenner. Das Ergebnis kommt in eine neue Spalte rechts der letzten gewählten."),
            .example("Adresse aus Straße, Hausnummer und Zusatz", [
                "Spaltenköpfe „Strasse“, „Hausnummer“, „Hausnummerzusatz“ mit ⌘-Klick markieren.",
                "Daten → Spalten zusammenführen, Trenner: Leerzeichen, Titel: „Adresse“.",
            ]),
            .p("Teilen und Zusammenführen wirken auf **alle** Zeilen (auch weggefilterte) und sind ein Widerrufen-Schritt. Für komplexere Fälle: GREL, z. B. `[Strasse] + \" \" + [Hausnummer]`."),
        ],
        .profile: [
            .p("Daten → **„Spaltenprofil …“** (⌥⌘P) oder Rechtsklick auf den Kopf zeigt für eine Spalte (oben umschaltbar):"),
            .bullets([
                "**Typ** (Zahl, Datum, Text), **gefüllt/leer**, **verschiedene Werte** und ob alle eindeutig sind.",
                "Bei Zahlen **Minimum, Maximum, Summe, Mittelwert, Median**; die Textlänge.",
                "**Häufigste Werte** mit Balken — ein Klick filtert die Tabelle auf diesen Wert.",
                "**Auffälligkeiten:** keine Zahl/kein Datum in einer Zahlen-/Datumsspalte, ungültige E-Mail-Adressen und URLs, Postleitzahlen ohne 5 Ziffern, abweichende Schreibweisen („KÖLN“ neben „Köln“), Leerzeichen am Rand, doppelte Leerzeichen, Zeilenumbrüche.",
            ]),
            .p("Zu jeder Auffälligkeit zeigt **„Zeilen zeigen“** genau die betroffenen Zeilen. Wo es eine klare Korrektur gibt, öffnet **„Beheben mit GREL …“** den GREL-Editor mit passendem Ausdruck (z. B. Leerzeichen bereinigen, PLZ mit führender Null)."),
            .p("Ist ein Filter aktiv, beschreibt das Profil die angezeigten Zeilen."),
            .example("PLZ ohne führende Null reparieren", [
                "Rechtsklick auf „Postleitzahl“ → Spaltenprofil.",
                "„Keine 5-stellige Postleitzahl — 1.234 Zeilen“: „Zeilen zeigen“ zum Ansehen, dann erneut öffnen und „Beheben mit GREL …“.",
                "Ausdruck `if(isNumeric(value.trim()), value.trim().padLeft(5), value)` prüfen, „Übernehmen“.",
            ]),
        ],
        .duplicates: [
            .p("Daten → **„Duplikate suchen …“** (⇧⌘D). Zeilen gelten als gleich, wenn sie in allen angehakten Spalten übereinstimmen (vorausgewählt: markierte ganze Spalten, sonst alle)."),
            .keys([("Genau", "gleicher Text (optional Groß/klein und Leerzeichen ignorieren)"),
                   ("Unscharf", "Fingerprint wie in OpenRefine: Groß/klein, Akzente, Satzzeichen, Wortreihenfolge egal — „Müller, Anna“ = „anna MÜLLER“"),
                   ("Gleicher Klang", "Kölner Phonetik: „Meier“ = „Mayr“, „Schmidt“ = „Schmitt“")]),
            .p("Das Ergebnis zeigt die größten Gruppen. **„Wiederholungen löschen“** behält jeweils das erste Vorkommen (⌘Z widerruft); **„Exportieren …“** schreibt alle betroffenen Zeilen oder nur die Wiederholungen in eine neue Datei."),
            .example("Doppelte Organisationen am selben Ort", [
                "⇧⌘D, nur „Organisation“ und „Ort“ anhaken, Vergleich „Unscharf“.",
                "„Suchen“ — die Liste zeigt z. B. „7× AWO KV Essen e.V. · Essen“.",
                "Erst exportieren und prüfen, dann „Wiederholungen löschen“.",
            ]),
        ],
        .pseudonyms: [
            .p("Daten → **„Durch IDs ersetzen …“** ersetzt eine oder mehrere Spalten (z. B. Name, Vorname, E-Mail) durch eine ID-Spalte. So kann die Tabelle zur Bearbeitung weitergegeben werden, ohne die Personendaten mitzugeben."),
            .bullets([
                "Jede **Wertekombination** der gewählten Spalten bekommt eine zufällige ID wie `ID-7K3QX9AB` — dieselbe Person hat in allen Zeilen dieselbe ID. Zeilen, in denen alle gewählten Spalten leer sind, bleiben ohne ID.",
                "Die Zuordnung wird als **Schlüsseldatei** (CSV: ID und Originalspalten) gesichert, standardmäßig neben dem Original. Erst danach wird die Tabelle geändert (⌘Z widerruft).",
                "**„Bestehende fortführen …“**: bei wiederholter Weitergabe dieselbe Schlüsseldatei wählen — bekannte Personen behalten ihre ID, neue kommen hinzu.",
                "Die Schlüsseldatei **nie** mitgeben. Rechtlich ist das eine Pseudonymisierung; auch übrige Spalten (PLZ, Geburtsdatum …) können Personen erkennbar machen.",
            ]),
            .p("Kommt die Datei zurück: Daten → **„IDs auflösen …“** und die Schlüsseldatei wählen. Die ID-Spalte wird über ihren Titel gefunden (oder über ihren Inhalt, falls umbenannt) und wieder durch die Originalspalten ersetzt. Sortierung, neue Spalten und Änderungen der Empfängerseite bleiben erhalten."),
            .p("Zeilen mit einer ID, die nicht in der Schlüsseldatei steht (z. B. neu hinzugefügte), bleiben leer; die ID-Spalte bleibt dann stehen und die Zeilen lassen sich anzeigen."),
        ],
        .wikidata: [
            .p("Das Menü **Wikidata** gleicht eine Spalte mit Wikidata ab (wie „Reconcile“ in OpenRefine), holt Werte aus Wikidata und exportiert Aussagen für **QuickStatements**. Der Abgleich landet immer in einer **neuen Spalte** — die Ausgangsspalte bleibt unverändert."),
            .h("Spalte abgleichen (⌥⌘W)"),
            .bullets([
                "**Typ** (optional) schränkt die Suche ein, z. B. Stadt (Q515) oder Mensch (Q5). „Vorschau laden“ fragt 8 Werte ab und schlägt die häufigsten Typen vor.",
                "**Bedingungen:** Property = Wert aus einer Spalte (z. B. Staat P17 = Spalte „Land“, Geburtsdatum P569 = Spalte „Geboren“) oder als **fester Wert** für alle Zeilen (z. B. P17 = Q183) — das trennt gleichnamige Orte und Personen.",
                "**Mehrere Werte je Zelle** („Berlin; Hamburg“): jeder Teil wird einzeln abgeglichen und in derselben Zelle gesammelt.",
                "**Automatisch bestätigen:** nur wenn der Dienst eindeutig ist (Standard), zusätzlich bei Score ≥ 90 mit Abstand ≥ 10, oder nie.",
                "Jeder verschiedene Wert wird nur einmal abgefragt. Abbrechen fragt, ob das Bisherige übernommen werden soll; nicht abgefragte Zellen (orange) holt **„Abgleich fortsetzen“** auf der Wikidata-Spalte nach.",
            ]),
            .h("Über Identifier abgleichen"),
            .p("Für eindeutige Kennungen wie **Website (Domain)**, EU-Transparenzregister, LEI, GND, Lobbyregister- oder Steuernummer: Wikidata → **„Über Identifier abgleichen …“**, Property wählen (Vorschläge oder Suche). Es gibt nur Treffer oder keinen: **genau ein** Item mit diesem Wert wird bestätigt, keins ergibt „kein Treffer“. Haben **mehrere** Items denselben Wert, stehen sie als Kandidaten zur Auswahl und werden nicht zugeordnet. Die **Namensspalte** (wird erraten) steht als Name in der Zelle und dient für „Neues Item“ und die Suche; ohne Identifier-Treffer wird auf Wunsch über den Namen gesucht — das ergibt nur Kandidaten, nie eine Zuordnung. Websites werden über die Domain verglichen (ohne http(s), www. und Pfad) — Einträge auf Wikidata, die auf eine Unterseite zeigen, findet das nicht. Abgefragt wird per SPARQL bei query.wikidata.org."),
            .h("Seitenleiste und Facetten"),
            .bullets([
                "**⌃⌘S** oder das Seitenleisten-Symbol links in der Symbolleiste blendet die Wikidata-Seitenleiste ein (beim ersten Abgleich automatisch): die wichtigsten Funktionen für die Spalte mit dem Cursor und die markierten Zellen.",
                "**Facetten** wie in OpenRefine, je Wikidata-Spalte eine Karte: **Urteil** (bestätigt, Kandidaten, kein Treffer, neu, nicht abgefragt, leer) zum Anhaken und **Score des besten Kandidaten** als Histogramm mit Bereich (zwei Regler) und „ohne Score“.",
                "Mehrere Facetten — auch verschiedener Spalten — gelten gleichzeitig (UND). Jede Karte zählt über die Zeilen, die alle *anderen* Facetten erfüllen. „Alle Filter entfernen“ (⇧⌥⌘L) setzt auch die Facetten zurück.",
            ]),
            .h("Die Wikidata-Spalte"),
            .bullets([
                "Punkt am Zellenanfang: **grün** bestätigt, **gelb** Kandidaten, **grau** kein Treffer, **blau** neues Item, **orange** nicht abgefragt. Der Balken im Spaltenkopf zeigt die Anteile.",
                "**Klick auf die QID** öffnet das Item auf wikidata.org. Der Tooltip zeigt Beschreibung und Qualifikatoren.",
                "**Kandidaten direkt in der Zelle** (wie OpenRefine): Zeilen mit offenen Kandidaten werden höher; je Kandidat **✓** bestätigt diese Zelle, **✓✓** alle gleichen Zellen der Spalte. Darunter „Neues Item“ (✓/✓✓) und „Suchen …“ — auch bei Zellen **ohne Treffer**. Der Name öffnet das Item. Abschaltbar in der Seitenleiste; bei mehr als 200.000 Zeilen nur per Doppelklick.",
                "**„Alle unbestätigten als neues Item“** (Menü Wikidata, Seitenleiste, Spaltenkopf) markiert alle Zellen der Spalte mit Kandidaten oder ohne Treffer auf einmal — ein ⌘Z.",
                "**Doppelklick oder ↩** öffnet die Kandidaten als Fenster (die Suche ist mit dem Zellwert vorausgefüllt): übernehmen, als weiteren Wert hinzufügen (+), anderes Item suchen, „Neues Item“, „Kein Treffer“ — standardmäßig für alle gleichen Zellen der Spalte.",
                "Für die Auswahl im Menü: besten Kandidaten bestätigen, als neues Item markieren, zurücksetzen, Kandidaten entfernen (macht die Datei kleiner). **„Unbestätigte zeigen“** blendet alles andere aus.",
                "Sortieren, Filtern, Statistik und Duplikate arbeiten mit den **Labels**; der Dateivergleich vergleicht die **QIDs**.",
                "**„Spalte mit QIDs übernehmen“** macht aus einer Spalte mit `Q64` oder `https://www.wikidata.org/wiki/Q64` eine Wikidata-Spalte (ohne Suche).",
            ]),
            .h("Werte hinzufügen"),
            .p("Auf einer Wikidata-Spalte: eine oder mehrere Properties wählen (z. B. ist ein(e) P31, Einwohnerzahl P1082). Je Property entsteht eine neue Spalte; ein Feld kann **mehrere Werte** enthalten, jeweils mit Qualifikatoren (keine, alle oder ausgewählte wie P580 Startzeitpunkt). Rang „Beste“ nimmt bevorzugte Aussagen, sonst normale; höchstens 50 Werte je Zelle."),
            .h("Speicherformat"),
            .p("Eine Wikidata-Zelle ist ein kleines JSON, das mit `{\"wd\":1` beginnt, z. B. `{\"wd\":1,\"q\":\"Berlin\",\"s\":\"m\",\"m\":[{\"id\":\"Q64\",\"l\":\"Berlin\"}]}` — `q` Anfrage, `s` Status, `m` Werte, `c` bis zu drei Kandidaten, `p` Property. So übersteht der Abgleich Sichern als CSV, XLSX oder ODS. ⌘C kopiert das JSON, „Als Text kopieren“ die Labels; **„Als Text (QID, Label)“** legt zwei einfache Spalten für Empfänger ohne csv|and|me an. In GREL: `wdIds(value)`, `wdLabels(value)`, `wdStatus(value)`, `wdQualifier(value, \"P580\")`, `wdValue(\"Q64\")`."),
            .h("QuickStatements"),
            .bullets([
                "**„QuickStatements-Schema …“**: Item-Spalte (eine Wikidata-Spalte), Bezeichnungen (Label, Beschreibung, Alias je Sprache) und Aussagen: Property = **fester Wert**, **feste Q-ID** (mit Wikidata-Suche), **heute** oder Wert aus einer Spalte — jeweils mit Qualifikatoren und Referenzen (z. B. P854 Referenz-URL, P813 abgerufen am).",
                "**Referenzen** einer Aussage lassen sich über ⋯ kopieren, bei anderen Aussagen (auch in anderen Dokumenten) einfügen oder auf alle Aussagen übertragen.",
                "**„Nur einfügen, wenn das Item für diese Property noch keinen Wert hat“** je Aussage: vor dem Export wird per SPARQL geprüft, welche Items die Property schon haben (nur QIDs werden abgefragt); dafür entsteht keine Zeile. Bei mehreren Zeilen desselben Items gilt nur die erste. Klappt die Prüfung nicht, fehlen diese Aussagen (lieber weglassen als doppelt eintragen).",
                "Das Schema wird als `‹Datei›.wikidata.json` **neben der Tabelle** gesichert und beim Öffnen wieder geladen; Spalten werden über ihren Titel gefunden.",
                "**„QuickStatements exportieren …“** zeigt Vorschau, Zähler und übersprungene Zeilen (unbestätigt, ungültige Werte — „Zeilen zeigen“) als Tabelle, kopiert in die Zwischenablage oder sichert eine `.qs.txt`-Datei (Format v1) zum Einfügen bei quickstatements.toolforge.org.",
                "Mehrere Werte in einem Feld ergeben je eine Aussage. Zeilen mit „Neues Item“ ergeben `CREATE` und `LAST`-Zeilen; gleiche Neu-Zellen werden **ein** Item. Texte mit Anführungszeichen, Tabulator oder Zeilenumbruch werden ausgelassen und gemeldet.",
            ]),
            .h("Datenschutz"),
            .p("Beim Abgleich (und in der Vorschau) gehen die **Werte der Spalte** und der Hinweisspalten an den Abgleichsdienst (Standard: wikidata-reconciliation.wmcloud.org, einstellbar unter Einstellungen → Wikidata). Der Dialog nennt vorher die Anzahl. Antworten mit Zellwerten werden nicht auf dem Mac zwischengespeichert. „Werte hinzufügen“, „QIDs übernehmen“ und der Export fragen nur QIDs und Property-Nummern bei www.wikidata.org ab. Personendaten nur abgleichen, wenn das erlaubt ist."),
            .example("Orte mit Wikidata verknüpfen und das Land eintragen", [
                "Spalte „Ort“ markieren, **⌥⌘W**, „Vorschau laden“, Typ „Gemeinde in Deutschland“ wählen, Spalte „Land“ → Staat (P17) als Hinweis, „Abgleichen“.",
                "Wikidata → „Unbestätigte zeigen“ und die gelben Zellen per Doppelklick prüfen.",
                "Wikidata → „QuickStatements-Schema …“: Item-Spalte „Ort (Wikidata)“, Aussage P17 → fester Wert Q183, Referenz P813 → heute.",
                "„Sichern und exportieren …“ → `.qs.txt` bei QuickStatements einfügen.",
            ]),
        ],
        .compare: [
            .p("Daten → **„Mit Datei vergleichen …“** vergleicht die offene Tabelle mit einer zweiten Datei (CSV, XLSX, ODS, XML, JSON) — z. B. zwei Exporte desselben Systems."),
            .bullets([
                "Verglichen werden **gleich benannte Spalten**; Spalten, die es nur auf einer Seite gibt, werden angezeigt.",
                "**Schlüssel:** Spalte(n), über die Zeilen einander zugeordnet werden (z. B. „ID“, wird oft erraten). Ohne Schlüssel wird nach Zeilenposition verglichen.",
                "Optionen: Leerzeichen am Rand und Groß-/Kleinschreibung ignorieren.",
            ]),
            .p("Ergebnis: unverändert, geändert (Zeilen und Zellen), nur hier, nur in der anderen Datei — mit Beispielen. Doppelte Schlüssel werden gemeldet und der Reihe nach zugeordnet."),
            .bullets([
                "**„Unterschiede markieren“** färbt geänderte Zellen blau (der Tooltip zeigt den Wert in der anderen Datei) und zeigt nur geänderte und nur hier vorhandene Zeilen. Entfernen: Daten → „Vergleichsmarkierungen entfernen“.",
                "**„Bericht exportieren …“**: eine Zeile je Unterschied (Status, Schlüssel, Spalte, Wert hier, Wert dort).",
                "**„Neue Zeilen exportieren …“**: Zeilen, die nur in der anderen Datei stehen.",
            ]),
            .example("Was hat sich seit dem letzten Export geändert?", [
                "Neuen Export öffnen, Daten → Mit Datei vergleichen, alten Export wählen.",
                "Schlüssel „ID“ anhaken, „Vergleichen“.",
                "„Unterschiede markieren“ und durch die blauen Zellen gehen — oder den Bericht exportieren.",
            ]),
        ],
        .ai: [
            .p("Daten → **„KI-Anweisung …“** (⌥⌘K): eine Anweisung in eigenen Worten für die markierten Zellen. Läuft mit Apple Intelligence **lokal auf dem Mac** (macOS 26, Apple Intelligence eingeschaltet) — keine Daten verlassen das Gerät."),
            .bullets([
                "**Anonymisieren:** Namen → „Person 1, 2 …“, E-Mails → nutzer1@example.com, Telefon/IBAN → Ziffern ersetzt. Gleiche Werte bekommen dasselbe Ergebnis; die Art ist in der Vorschau umstellbar.",
                "**Füllen:** „Mit zufälligen Tiernamen füllen“ — die KI erzeugt eine Liste, die App verteilt sie.",
                "**Umformen nach Regeln:** die KI schreibt einen GREL-Ausdruck, prüft ihn am ersten Wert und zeigt ihn — „Im GREL-Editor bearbeiten“ zum Nachbessern.",
                "**Übersetzen, korrigieren, kategorisieren:** jeder verschiedene Wert einzeln (bis 10.000, etwa 1 s je 12 Werte, Restzeit wird angezeigt).",
                "**Andere Spalten einbeziehen:** beim Namen nennen — „Erstelle einen Seitentitel aus der URL in Spalte loc“. Ist die genannte Spalte selbst markiert, kommt das Ergebnis in eine neue Spalte.",
            ]),
            .p("Erst kommt eine Vorschau, dann „Übernehmen“ (ein Widerrufen-Schritt). Das lokale Modell ist klein — Vorschau prüfen, besonders bei Zahlen."),
        ],
        .save: [
            .bullets([
                "**CSV/TSV/TXT:** ⌘S überschreibt im erkannten Format (gleicher Zeichensatz, Trenner, Zeilenenden). Unveränderte Zeilen werden byte-genau übernommen.",
                "**XLSX/ODS/XML/JSON** werden nie überschrieben: ⌘S fragt nach einem neuen Namen.",
                "**Exportieren (⇧⌘E):** Format wählbar, bei CSV auch Trenner, Zeichensatz, Zeilenende, BOM. „CSV (Excel, deutsch)“ öffnet sich per Doppelklick sauber in deutschem Excel. Optional „Nur gefilterte Zeilen“.",
                "**In LibreOffice öffnen (⌥⌘L) / In Excel öffnen (⌥⌘X).** Bei geänderten Tabellen wird dafür eine Kopie (XLSX/ODS) im Cache-Ordner der App abgelegt; Kopien, die älter als eine Stunde sind, löscht die App beim Start und Beenden.",
            ]),
            .h("Formeln in CSV-Dateien"),
            .p("Excel und LibreOffice werten Zellen, die mit **=**, **+**, **−** oder **@** beginnen, beim Öffnen einer CSV-Datei als Formel aus. Stammen die Daten aus fremder Quelle (Webformular, Export), kann so eine Formel ungewollt ausgeführt werden. csv|and|me speichert die Werte unverändert; wer die Datei in Excel weitergibt, exportiert besser als **XLSX** — dort sind alle Zellen Text bzw. Zahl, nie Formel."),
            .p("Gesichert wird die aktuelle Sortierung und alle Spalten — auch ausgeblendete. Filter blenden nur aus. Zeilen oberhalb von „Ab Zeile“ werden nicht mitgesichert."),
            .h("Kommandozeile"),
            .code("CSVANDME_CONVERT=eingabe.xlsx CSVANDME_CONVERT_OUT=ausgabe.csv \\\n  /Applications/CSVandMe.app/Contents/MacOS/CSVandMe\n\nCSVANDME_CONVERT_FORMAT=csvExcelGerman   (csv, csvExcelGerman, tsv, xlsx, ods)"),
        ],
        .shortcuts: [
            .keys([
                ("⌘O / ⌘S", "Öffnen / Sichern"), ("⇧⌘S / ⌥⇧⌘S", "Duplizieren / Sichern unter"),
                ("⇧⌘E", "Exportieren"), ("⌥⌘L / ⌥⌘X", "In LibreOffice / Excel öffnen"), ("⌥⌘I", "Importoptionen"),
                ("⌘F / ⌥⌘F", "Suchen / Suchen und ersetzen"), ("⌘G / ⇧⌘G", "Nächster / vorheriger Treffer"),
                ("⌘A", "Alles markieren"), ("⌘C ⌘X ⌘V", "Kopieren, Ausschneiden, Einfügen"),
                ("⌫", "Zellen leeren"), ("⌘⌫ / ⌥⌘⌫", "Zeilen / Spalten löschen"), ("⌘Z / ⇧⌘Z", "Widerrufen / Wiederholen"),
                ("⌥⌘< / ⌥⌘>", "Aufsteigend / absteigend sortieren"), ("⇧⌘L", "Filter der Spalte"), ("⇧⌥⌘L", "Alle Filter entfernen"),
                ("⌥⌘P", "Spaltenprofil"), ("⇧⌘D", "Duplikate suchen"), ("⌥⌘U", "Spalte umwandeln (GREL)"),
                ("⌥⌘K", "KI-Anweisung"), ("⌥⌘W", "Wikidata: Spalte abgleichen"), ("⌃⌘S", "Wikidata-Seitenleiste"), ("⌘+ ⌘− ⌘0", "Schriftgröße"), ("⌥⌘T", "Symbolleiste ein/aus"),
                ("⌃⌘F", "Vollbild"), ("⌘,", "Einstellungen"), ("⌘?", "Diese Hilfe"),
            ]),
        ],
        .grelBasics: [
            .p("GREL (General Refine Expression Language) ist die Ausdruckssprache aus OpenRefine. Ein Ausdruck wird für jede markierte Zelle ausgewertet; das Ergebnis ersetzt den Wert oder landet in einer neuen Spalte. Daten → **„Spalte umwandeln (GREL) …“** (⌥⌘U) — mit Live-Vorschau und Zähler für Änderungen und Fehler."),
            .h("Werte der Zeile"),
            .code("value                     Wert der aktuellen Zelle (Text)\ncells[\"Ort\"].value        Wert der Spalte „Ort“ in derselben Zeile\ncells.Ort.value           dasselbe, wenn der Titel keine Leer-/Sonderzeichen hat\n[Ort]                     Kurzform (csv|and|me), auch mit Leerzeichen\nrow.index, rowIndex       Zeilennummer ab 0 · columnName  Titel der Spalte"),
            .h("Schreibweisen"),
            .p("Funktionen lassen sich auf zwei Arten aufrufen — beide sind gleich:"),
            .code("value.trim().toUppercase()\ntoUppercase(trim(value))"),
            .code("\"Text\" oder 'Text'      \\n Zeilenumbruch, \\\" Anführungszeichen\n/[0-9]+/   /köln/i       Regulärer Ausdruck (i = Groß/Klein egal)\n[1, 2, 3]                Liste · liste[0] erstes, liste[-1] letztes Element\nvalue[0, 3]              Zeichen 0 bis vor 3 · true, false, null"),
            .h("Rechnen und Vergleichen"),
            .code("+ - * / %                 \"a\" + \"b\" verbindet Text, 2 + 3 rechnet\n== != < <= > >=          Vergleiche (\"5\" == 5 ist true)\n&& || !                  und, oder, nicht"),
            .p("Achtung: `value` ist immer Text. `value + 1` hängt „1“ an; zum Rechnen erst `value.toNumber()`."),
            .h("Ergebnis und Fehler"),
            .p("Zahlen werden im Zahlformat der Datei geschrieben (deutsch: 3,5), Datumswerte als 2024-03-12 (eigenes Format mit `toString(\"dd.MM.yyyy\")`), Listen mit „, “ verbunden. Fehler (z. B. `toNumber()` bei Text) behandelt die Einstellung „Bei Fehler“: Original behalten, leeren oder Fehlermeldung eintragen."),
            .h("Beispiele"),
            .code("[Strasse] + \" \" + [Hausnummer]\nround([einwohner_gemeinde].toNumber() / 1000, 1)\nif(isBlank([lat]), \"ohne Geo\", \"ok\")\nvalue.toDate().toString(\"dd.MM.yyyy\")\nforEach(value.split(\",\"), x, x.trim()).uniques().join(\"; \")"),
            .h("Unterschiede zu OpenRefine"),
            .bullets([
                "Leere Zellen sind \"\" statt null (`isBlank()` erkennt beides).",
                "Alle Zahlen sind Kommazahlen: 7 / 2 = 3,5.",
                "`toNumber()` liest das Zahlformat der Datei (1.234,56); Ausgaben ebenso.",
                "Erweiterungen sind mit „csv|and|me“ markiert (z. B. `[Spalte]`, `padLeft`, `formatNumber`).",
                "Nicht vorhanden: Jython/Clojure, cross(), recon, record, facetCount, Web-Abrufe.",
                "Grenzen zum Schutz vor Hängern: Ausdrücke bis 200 Ebenen tief (Klammern, Funktionsketten, Verknüpfungen mit + usw.), `padLeft`/`padRight` bis 100.000 Zeichen, `forRange` bis 100.000 Schritte.",
            ]),
        ],
    ]
}
