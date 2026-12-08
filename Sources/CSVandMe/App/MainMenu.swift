import AppKit

/// Hauptmenü im Code (keine Nib). Standard-Selektoren (saveDocument:, undo:,
/// toggleInspector: …) laufen über die Responder-Kette; eigene Aktionen
/// landen beim GridViewController bzw. CSVDocument.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(dataMenu()))
        main.addItem(submenu(wikidataMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: "Hilfe")
        help.addItem(item("csv|and|me-Hilfe", #selector(AppDelegate.csvShowHelp(_:)), "?"))
        help.addItem(item("GREL-Ausdrücke", #selector(AppDelegate.csvShowGRELHelp(_:))))
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target
        return i
    }

    private static func appMenu() -> NSMenu {
        let m = NSMenu(title: "CSVandMe")
        m.addItem(item("Über csv|and|me", #selector(AppDelegate.showAbout(_:))))
        m.addItem(.separator())
        m.addItem(item("Einstellungen …", #selector(AppDelegate.showSettings(_:)), ","))
        m.addItem(.separator())
        let services = NSMenu(title: "Dienste")
        let s = item("Dienste", nil)
        s.submenu = services
        NSApp.servicesMenu = services
        m.addItem(s)
        m.addItem(.separator())
        m.addItem(item("CSVandMe ausblenden", #selector(NSApplication.hide(_:)), "h"))
        m.addItem(item("Andere ausblenden", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        m.addItem(item("Alle einblenden", #selector(NSApplication.unhideAllApplications(_:))))
        m.addItem(.separator())
        m.addItem(item("CSVandMe beenden", #selector(NSApplication.terminate(_:)), "q"))
        return m
    }

    private static func fileMenu() -> NSMenu {
        let m = NSMenu(title: "Ablage")
        m.addItem(item("Öffnen …", #selector(NSDocumentController.openDocument(_:)), "o"))
        // „Benutzte Dokumente“ befüllt NSDocumentController automatisch,
        // weil das Untermenü einen clearRecentDocuments:-Eintrag enthält.
        let recent = NSMenu(title: "Benutzte Dokumente")
        recent.addItem(item("Einträge löschen", #selector(NSDocumentController.clearRecentDocuments(_:))))
        let r = item("Benutzte Dokumente", nil)
        r.submenu = recent
        m.addItem(r)
        m.addItem(.separator())
        m.addItem(item("Schließen", #selector(NSWindow.performClose(_:)), "w"))
        m.addItem(item("Sichern …", #selector(NSDocument.save(_:)), "s"))
        m.addItem(item("Duplizieren", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]))
        let saveAs = item("Sichern unter …", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift, .option])
        saveAs.isAlternate = true
        m.addItem(saveAs)
        m.addItem(item("Umbenennen …", #selector(NSDocument.rename(_:))))
        m.addItem(item("Bewegen …", #selector(NSDocument.move(_:))))
        m.addItem(item("Zurück zur gesicherten Version", #selector(NSDocument.revertToSaved(_:))))
        m.addItem(.separator())
        m.addItem(item("Exportieren …", #selector(NSDocument.saveTo(_:)), "e", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("In LibreOffice öffnen", #selector(CSVDocument.openInLibreOffice(_:)), "l", [.command, .option]))
        m.addItem(item("In Excel öffnen", #selector(CSVDocument.openInExcel(_:)), "x", [.command, .option]))
        return m
    }

    private static func editMenu() -> NSMenu {
        let m = NSMenu(title: "Bearbeiten")
        m.addItem(item("Widerrufen", Selector(("undo:")), "z"))
        m.addItem(item("Wiederholen", Selector(("redo:")), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("Ausschneiden", #selector(NSText.cut(_:)), "x"))
        m.addItem(item("Kopieren", #selector(NSText.copy(_:)), "c"))
        m.addItem(item("Einfügen", #selector(NSText.paste(_:)), "v"))
        m.addItem(item("Löschen", #selector(NSText.delete(_:))))
        m.addItem(item("Alles auswählen", #selector(NSText.selectAll(_:)), "a"))
        m.addItem(.separator())
        m.addItem(item("Zeilen löschen", #selector(GridViewController.deleteSelectedRows(_:)), "\u{8}", .command))
        m.addItem(item("Spalten löschen", #selector(GridViewController.deleteSelectedColumns(_:)), "\u{8}", [.command, .option]))
        m.addItem(.separator())
        m.addItem(item("Zeilen oberhalb einfügen", #selector(GridViewController.csvInsertRowsAbove(_:))))
        m.addItem(item("Zeilen unterhalb einfügen", #selector(GridViewController.csvInsertRowsBelow(_:))))
        m.addItem(item("Zeilen duplizieren", #selector(GridViewController.csvDuplicateRows(_:))))
        m.addItem(.separator())
        m.addItem(item("Spaltentitel bearbeiten …", #selector(GridViewController.renameColumn(_:))))
        m.addItem(item("Spalte links einfügen", #selector(GridViewController.csvInsertColumnLeft(_:))))
        m.addItem(item("Spalte rechts einfügen", #selector(GridViewController.csvInsertColumnRight(_:))))
        m.addItem(.separator())
        m.addItem(item("Filter entfernen", #selector(GridViewController.clearColumnFilter(_:))))
        m.addItem(item("Alle Filter entfernen", #selector(GridViewController.clearFilters(_:)), "l", [.command, .shift, .option]))
        m.addItem(.separator())
        let find = NSMenu(title: "Suchen")
        find.addItem(item("Suchen …", #selector(GridViewController.csvShowFind(_:)), "f"))
        find.addItem(item("Suchen und ersetzen …", #selector(GridViewController.csvShowFindAndReplace(_:)), "f", [.command, .option]))
        find.addItem(item("Weitersuchen", #selector(GridViewController.csvFindNext(_:)), "g"))
        find.addItem(item("Rückwärts suchen", #selector(GridViewController.csvFindPrevious(_:)), "g", [.command, .shift]))
        let f = item("Suchen", nil)
        f.submenu = find
        m.addItem(f)
        return m
    }

    private static func dataMenu() -> NSMenu {
        let m = NSMenu(title: "Daten")
        m.addItem(item("Aufsteigend sortieren", #selector(GridViewController.sortAscending(_:)), "<", [.command, .option]))
        m.addItem(item("Absteigend sortieren", #selector(GridViewController.sortDescending(_:)), ">", [.command, .option]))
        m.addItem(item("Sortierung aufheben", #selector(GridViewController.clearSort(_:))))
        m.addItem(.separator())
        m.addItem(item("Filter für Spalte …", #selector(GridViewController.showFilter(_:)), "l", [.command, .shift]))
        m.addItem(item("Alle Filter entfernen", #selector(GridViewController.clearFilters(_:)), "l", [.command, .shift, .option]))
        m.addItem(.separator())
        m.addItem(item("Spaltenprofil …", #selector(GridViewController.csvShowProfile(_:)), "p", [.command, .option]))
        m.addItem(item("Duplikate suchen …", #selector(GridViewController.csvFindDuplicates(_:)), "d", [.command, .shift]))
        m.addItem(item("Mit Datei vergleichen …", #selector(GridViewController.csvCompareWithFile(_:))))
        m.addItem(item("Vergleichsmarkierungen entfernen", #selector(GridViewController.csvClearDiffMarks(_:))))
        m.addItem(.separator())
        m.addItem(item("Spalte teilen …", #selector(GridViewController.csvSplitColumn(_:))))
        m.addItem(item("Spalten zusammenführen …", #selector(GridViewController.csvMergeColumns(_:))))
        m.addItem(item("Spalte umwandeln (GREL) …", #selector(GridViewController.csvGRELTransform(_:)), "u", [.command, .option]))
        m.addItem(item("KI-Anweisung …", #selector(GridViewController.csvAITransform(_:)), "k", [.command, .option]))
        m.addItem(.separator())
        m.addItem(item("Durch IDs ersetzen …", #selector(GridViewController.csvPseudonymize(_:))))
        m.addItem(item("IDs auflösen …", #selector(GridViewController.csvResolveIDs(_:))))
        m.addItem(.separator())
        m.addItem(item("Erste Zeile ist Kopfzeile", #selector(CSVDocument.toggleHeaderRow(_:))))
        m.addItem(item("Importoptionen …", #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]))
        return m
    }

    private static func wikidataMenu() -> NSMenu {
        let m = NSMenu(title: "Wikidata")
        m.addItem(item("Spalte abgleichen …", #selector(GridViewController.csvWikidataReconcile(_:)), "w", [.command, .option]))
        m.addItem(item("Über Identifier abgleichen …", #selector(GridViewController.csvWikidataQuickReconcile(_:))))
        m.addItem(item("Spalte mit QIDs übernehmen", #selector(GridViewController.csvWikidataFromIDs(_:))))
        m.addItem(item("Werte hinzufügen …", #selector(GridViewController.csvWikidataExtend(_:))))
        m.addItem(.separator())
        m.addItem(item("Kandidaten …", #selector(GridViewController.csvWikidataShowCandidates(_:))))
        m.addItem(item("Besten Kandidaten bestätigen", #selector(GridViewController.csvWikidataConfirmBest(_:))))
        m.addItem(item("Als neues Item markieren", #selector(GridViewController.csvWikidataMarkNew(_:))))
        m.addItem(item("Alle unbestätigten als neues Item", #selector(GridViewController.csvWikidataMarkUnconfirmedNew(_:))))
        m.addItem(item("Abgleich zurücksetzen", #selector(GridViewController.csvWikidataReset(_:))))
        m.addItem(item("Kandidaten entfernen", #selector(GridViewController.csvWikidataRemoveCandidates(_:))))
        m.addItem(.separator())
        m.addItem(item("Unbestätigte zeigen", #selector(GridViewController.csvWikidataShowUnconfirmed(_:))))
        m.addItem(item("Als Text (QID, Label)", #selector(GridViewController.csvWikidataAsText(_:))))
        m.addItem(item("Als Text kopieren", #selector(GridViewController.csvCopyAsText(_:))))
        m.addItem(.separator())
        m.addItem(item("QuickStatements-Schema …", #selector(GridViewController.csvQuickStatementsSchema(_:))))
        m.addItem(item("QuickStatements exportieren …", #selector(GridViewController.csvQuickStatementsExport(_:))))
        m.addItem(.separator())
        m.addItem(item("Seitenleiste ein/aus", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]))
        return m
    }

    private static func viewMenu() -> NSMenu {
        let m = NSMenu(title: "Darstellung")
        m.addItem(item("Symbolleiste einblenden", #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option]))
        m.addItem(item("Symbolleiste anpassen …", #selector(NSWindow.runToolbarCustomizationPalette(_:))))
        m.addItem(.separator())
        m.addItem(item("Schrift vergrößern", #selector(GridViewController.increaseFontSize(_:)), "+"))
        m.addItem(item("Schrift verkleinern", #selector(GridViewController.decreaseFontSize(_:)), "-"))
        m.addItem(item("Originalgröße", #selector(GridViewController.resetFontSize(_:)), "0"))
        m.addItem(item("Spaltenbreiten anpassen", #selector(GridViewController.autosizeColumns(_:))))
        m.addItem(.separator())
        m.addItem(item("Spalten ausblenden", #selector(GridViewController.csvHideColumns(_:))))
        m.addItem(item("Alle Spalten einblenden", #selector(GridViewController.csvShowAllColumns(_:))))
        m.addItem(.separator())
        m.addItem(item("Vollbildmodus", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: "Fenster")
        m.addItem(item("Im Dock ablegen", #selector(NSWindow.performMiniaturize(_:)), "m"))
        m.addItem(item("Zoomen", #selector(NSWindow.performZoom(_:))))
        m.addItem(.separator())
        m.addItem(item("Alle nach vorne bringen", #selector(NSApplication.arrangeInFront(_:))))
        return m
    }
}
