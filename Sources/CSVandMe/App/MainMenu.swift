import AppKit

/// Main menu in code (no nib). Standard selectors (saveDocument:, undo:, toggleInspector: …) travel
/// the responder chain; custom actions end up at GridViewController or CSVDocument.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(tableMenu()))
        main.addItem(submenu(dataMenu()))
        main.addItem(submenu(analyzeMenu()))
        #if WIKIDATA
        main.addItem(submenu(wikidataMenu()))
        #endif
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: String(localized: "Help"))
        help.addItem(item(String(localized: "\(AppVariant.name) Help"), #selector(AppDelegate.csvShowHelp(_:)), "?"))
        help.addItem(item(String(localized: "GREL Expressions"), #selector(AppDelegate.csvShowGRELHelp(_:))))
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target
        return i
    }

    private static func appMenu() -> NSMenu {
        let m = NSMenu(title: "CSVandMe")
        m.addItem(item(String(localized: "About \(AppVariant.name)"), #selector(AppDelegate.showAbout(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Settings…"), #selector(AppDelegate.showSettings(_:)), ","))
        m.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services"))
        let s = item(String(localized: "Services"), nil)
        s.submenu = services
        NSApp.servicesMenu = services
        m.addItem(s)
        m.addItem(.separator())
        m.addItem(item(String(localized: "Hide \(AppVariant.name)"), #selector(NSApplication.hide(_:)), "h"))
        m.addItem(item(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        m.addItem(item(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Quit \(AppVariant.name)"), #selector(NSApplication.terminate(_:)), "q"))
        return m
    }

    private static func fileMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "File"))
        m.addItem(item(String(localized: "New"), #selector(NSDocumentController.newDocument(_:)), "n"))
        m.addItem(item(String(localized: "New from Clipboard"), #selector(DocumentController.csvNewFromClipboard(_:)), "n", [.command, .option]))
        m.addItem(item(String(localized: "Open…"), #selector(NSDocumentController.openDocument(_:)), "o"))
        // NSDocumentController fills “Open Recent” automatically because the submenu contains a
        // clearRecentDocuments: item.
        let recent = NSMenu(title: String(localized: "Open Recent"))
        recent.addItem(item(String(localized: "Clear Menu"), #selector(NSDocumentController.clearRecentDocuments(_:))))
        let r = item(String(localized: "Open Recent"), nil)
        r.submenu = recent
        m.addItem(r)
        m.addItem(.separator())
        m.addItem(item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"))
        m.addItem(item(String(localized: "Save…"), #selector(NSDocument.save(_:)), "s"))
        m.addItem(item(String(localized: "Duplicate"), #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]))
        let saveAs = item(String(localized: "Save As…"), #selector(NSDocument.saveAs(_:)), "s", [.command, .shift, .option])
        saveAs.isAlternate = true
        m.addItem(saveAs)
        m.addItem(item(String(localized: "Rename…"), #selector(NSDocument.rename(_:))))
        m.addItem(item(String(localized: "Move To…"), #selector(NSDocument.move(_:))))
        m.addItem(item(String(localized: "Revert to Saved"), #selector(NSDocument.revertToSaved(_:))))
        m.addItem(item(String(localized: "Reload from Disk"), #selector(CSVDocument.csvReloadFromDisk(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Export…"), #selector(NSDocument.saveTo(_:)), "e", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Split into Files…"), #selector(GridViewController.csvSplitIntoFiles(_:))))
        m.addItem(item(String(localized: "Append Files…"), #selector(DocumentController.csvAppendFiles(_:))))
        return m
    }

    private static func editMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Edit"))
        m.addItem(item(String(localized: "Undo"), Selector(("undo:")), "z"))
        m.addItem(item(String(localized: "Redo"), Selector(("redo:")), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"))
        m.addItem(item(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"))
        let copyAs = NSMenuItem(title: String(localized: "Copy As"), action: nil, keyEquivalent: "")
        copyAs.submenu = GridViewController.copyAsMenu()
        m.addItem(copyAs)
        m.addItem(item(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"))
        m.addItem(item(String(localized: "Delete"), #selector(NSText.delete(_:))))
        m.addItem(item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Fill Down"), #selector(GridViewController.csvFillDown(_:)), "d"))
        m.addItem(item(String(localized: "Fill Series"), #selector(GridViewController.csvFillSeries(_:))))
        m.addItem(item(String(localized: "Fill Cells…"), #selector(GridViewController.csvFillCells(_:))))
        m.addItem(.separator())
        let find = NSMenu(title: String(localized: "Find"))
        find.addItem(item(String(localized: "Find…"), #selector(GridViewController.csvShowFind(_:)), "f"))
        find.addItem(item(String(localized: "Find and Replace…"), #selector(GridViewController.csvShowFindAndReplace(_:)), "f", [.command, .option]))
        find.addItem(item(String(localized: "Find Next"), #selector(GridViewController.csvFindNext(_:)), "g"))
        find.addItem(item(String(localized: "Find Previous"), #selector(GridViewController.csvFindPrevious(_:)), "g", [.command, .shift]))
        let f = item(String(localized: "Find"), nil)
        f.submenu = find
        m.addItem(f)
        return m
    }

    /// Rows, columns, sorting and filters — the structure of the table.
    private static func tableMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Table"))
        m.addItem(item(String(localized: "Insert Rows Above"), #selector(GridViewController.csvInsertRowsAbove(_:))))
        m.addItem(item(String(localized: "Insert Rows Below"), #selector(GridViewController.csvInsertRowsBelow(_:))))
        m.addItem(item(String(localized: "Duplicate Rows"), #selector(GridViewController.csvDuplicateRows(_:))))
        m.addItem(item(String(localized: "Delete Rows"), #selector(GridViewController.deleteSelectedRows(_:)), "\u{8}", .command))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Insert Column Left"), #selector(GridViewController.csvInsertColumnLeft(_:))))
        m.addItem(item(String(localized: "Insert Column Right"), #selector(GridViewController.csvInsertColumnRight(_:))))
        m.addItem(item(String(localized: "Edit Column Title…"), #selector(GridViewController.renameColumn(_:))))
        m.addItem(item(String(localized: "Delete Columns"), #selector(GridViewController.deleteSelectedColumns(_:)), "\u{8}", [.command, .option]))
        m.addItem(item(String(localized: "Hide Columns"), #selector(GridViewController.csvHideColumns(_:))))
        m.addItem(item(String(localized: "Show All Columns"), #selector(GridViewController.csvShowAllColumns(_:))))
        m.addItem(item(String(localized: "Freeze Columns up to Here"), #selector(GridViewController.csvFreezeColumns(_:))))
        m.addItem(item(String(localized: "Unfreeze Columns"), #selector(GridViewController.csvUnfreezeColumns(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Sort Ascending"), #selector(GridViewController.sortAscending(_:)), "<", [.command, .option]))
        m.addItem(item(String(localized: "Sort Descending"), #selector(GridViewController.sortDescending(_:)), ">", [.command, .option]))
        m.addItem(item(String(localized: "Clear Sort"), #selector(GridViewController.clearSort(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Filter Column…"), #selector(GridViewController.showFilter(_:)), "l", [.command, .shift]))
        m.addItem(item(String(localized: "Filter by Expression…"), #selector(GridViewController.csvFilterByExpression(_:))))
        m.addItem(item(String(localized: "Remove Filter"), #selector(GridViewController.clearColumnFilter(_:))))
        m.addItem(item(String(localized: "Remove All Filters"), #selector(GridViewController.clearFilters(_:)), "l", [.command, .shift, .option]))
        m.addItem(item(String(localized: "Delete Visible Rows"), #selector(GridViewController.csvDeleteVisibleRows(_:))))
        m.addItem(item(String(localized: "Keep Only Visible Rows"), #selector(GridViewController.csvKeepVisibleRows(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "First Row Is Header"), #selector(CSVDocument.toggleHeaderRow(_:))))
        return m
    }

    /// Changing values: transformations, repair, pseudonyms, recipes.
    private static func dataMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Data"))
        m.addItem(item(String(localized: "Transform Column (GREL)…"), #selector(GridViewController.csvGRELTransform(_:)), "u", [.command, .option]))
        m.addItem(item(String(localized: "AI Instruction…"), #selector(GridViewController.csvAITransform(_:)), "k", [.command, .option]))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Split Column…"), #selector(GridViewController.csvSplitColumn(_:))))
        m.addItem(item(String(localized: "Merge Columns…"), #selector(GridViewController.csvMergeColumns(_:))))
        m.addItem(.separator())
        let repair = NSMenu(title: String(localized: "Repair"))
        repair.addItem(item(String(localized: "Fix Mojibake (Ã¤ → ä)"), #selector(GridViewController.csvFixMojibake(_:))))
        repair.addItem(item(String(localized: "Remove Invisible Characters"), #selector(GridViewController.csvCleanInvisible(_:))))
        let repairItem = NSMenuItem(title: String(localized: "Repair"), action: nil, keyEquivalent: "")
        repairItem.submenu = repair
        m.addItem(repairItem)
        m.addItem(.separator())
        m.addItem(item(String(localized: "Replace with IDs…"), #selector(GridViewController.csvPseudonymize(_:))))
        m.addItem(item(String(localized: "Resolve IDs…"), #selector(GridViewController.csvResolveIDs(_:))))
        m.addItem(.separator())
        let recipes = NSMenu(title: String(localized: "Recipes"))
        recipes.addItem(item(String(localized: "Show History"), #selector(GridViewController.csvShowHistory(_:)), "y", [.command, .option]))
        recipes.addItem(.separator())
        recipes.addItem(item(String(localized: "Save Recipe…"), #selector(CSVDocument.saveRecipe(_:))))
        recipes.addItem(item(String(localized: "Apply Recipe…"), #selector(CSVDocument.csvApplyRecipe(_:))))
        recipes.addItem(item(String(localized: "Apply Recipe to Folder…"), #selector(AppDelegate.csvApplyRecipeToFolder(_:))))
        let r = NSMenuItem(title: String(localized: "Recipes"), action: nil, keyEquivalent: "")
        r.submenu = recipes
        m.addItem(r)
        return m
    }

    /// Looking at the data without changing it: checks, comparisons, queries.
    private static func analyzeMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Analyze"))
        for i in analysisItems() { m.addItem(i) }
        m.addItem(.separator())
        m.addItem(item(String(localized: "Remove Comparison & Schema Marks"), #selector(GridViewController.csvClearDiffMarks(_:))))
        return m
    }

    /// Shared by the Analyze menu and the toolbar's tools menu.
    static func analysisItems() -> [NSMenuItem] {
        [
            item(String(localized: "Column Profile…"), #selector(GridViewController.csvShowProfile(_:)), "p", [.command, .option]),
            item(String(localized: "Check Structure…"), #selector(GridViewController.csvShowStructure(_:))),
            item(String(localized: "Find Duplicates…"), #selector(GridViewController.csvFindDuplicates(_:)), "d", [.command, .shift]),
            .separator(),
            item(String(localized: "Compare with File…"), #selector(GridViewController.csvCompareWithFile(_:))),
            item(String(localized: "Look Up Values…"), #selector(GridViewController.csvLookupValues(_:)), "j", [.command, .option]),
            item(String(localized: "Group & Aggregate…"), #selector(GridViewController.csvGroupAggregate(_:)), "g", [.command, .option]),
            .separator(),
            item(String(localized: "SQL…"), #selector(GridViewController.csvSQLConsole(_:)), "r", [.command, .option]),
            item(String(localized: "Check Against Schema…"), #selector(GridViewController.csvCheckSchema(_:))),
        ]
    }

    #if WIKIDATA
    private static func wikidataMenu() -> NSMenu {
        let m = NSMenu(title: "Wikidata")
        m.addItem(item(String(localized: "Reconcile Column…"), #selector(GridViewController.csvWikidataReconcile(_:)), "w", [.command, .option]))
        m.addItem(item(String(localized: "Reconcile via Identifier…"), #selector(GridViewController.csvWikidataQuickReconcile(_:))))
        m.addItem(item(String(localized: "Use Column with QIDs"), #selector(GridViewController.csvWikidataFromIDs(_:))))
        m.addItem(item(String(localized: "Add Values…"), #selector(GridViewController.csvWikidataExtend(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Candidates…"), #selector(GridViewController.csvWikidataShowCandidates(_:))))
        m.addItem(item(String(localized: "Confirm Best Candidate"), #selector(GridViewController.csvWikidataConfirmBest(_:))))
        m.addItem(item(String(localized: "Mark as New Item"), #selector(GridViewController.csvWikidataMarkNew(_:))))
        m.addItem(item(String(localized: "All Unconfirmed as New Item"), #selector(GridViewController.csvWikidataMarkUnconfirmedNew(_:))))
        m.addItem(item(String(localized: "Reset Reconciliation"), #selector(GridViewController.csvWikidataReset(_:))))
        m.addItem(item(String(localized: "Remove Candidates"), #selector(GridViewController.csvWikidataRemoveCandidates(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Show Unconfirmed"), #selector(GridViewController.csvWikidataShowUnconfirmed(_:))))
        m.addItem(item(String(localized: "As Text (QID, Label)"), #selector(GridViewController.csvWikidataAsText(_:))))
        m.addItem(item(String(localized: "Copy as Text"), #selector(GridViewController.csvCopyAsText(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "QuickStatements Schema…"), #selector(GridViewController.csvQuickStatementsSchema(_:))))
        m.addItem(item(String(localized: "Export QuickStatements…"), #selector(GridViewController.csvQuickStatementsExport(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Toggle Sidebar"), #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]))
        return m
    }
    #endif

    private static func viewMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "View"))
        m.addItem(item(String(localized: "Show Toolbar"), #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option]))
        m.addItem(item(String(localized: "Customize Toolbar…"), #selector(NSWindow.runToolbarCustomizationPalette(_:))))
        m.addItem(item(String(localized: "Show Inspector"), #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Bigger Font"), #selector(GridViewController.increaseFontSize(_:)), "+"))
        m.addItem(item(String(localized: "Smaller Font"), #selector(GridViewController.decreaseFontSize(_:)), "-"))
        m.addItem(item(String(localized: "Actual Size"), #selector(GridViewController.resetFontSize(_:)), "0"))
        m.addItem(item(String(localized: "Fit Column Widths"), #selector(GridViewController.autosizeColumns(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Cell Contents…"), #selector(GridViewController.csvShowCellDetail(_:)), "i", [.command, .shift]))
        m.addItem(item(String(localized: "Row as Form…"), #selector(GridViewController.csvShowRowForm(_:)), "f", [.command, .shift]))
        let bookmarks = NSMenu(title: String(localized: "Bookmarks"))
        bookmarks.addItem(item(String(localized: "Toggle Bookmark"), #selector(GridViewController.csvToggleBookmark(_:)), "b"))
        bookmarks.addItem(item(String(localized: "Next Bookmark"), #selector(GridViewController.csvNextBookmark(_:)), "b", [.command, .option]))
        bookmarks.addItem(item(String(localized: "Previous Bookmark"), #selector(GridViewController.csvPreviousBookmark(_:)), "b", [.command, .option, .shift]))
        bookmarks.addItem(.separator())
        bookmarks.addItem(item(String(localized: "Show Only Bookmarked Rows"), #selector(GridViewController.csvShowBookmarkedRows(_:))))
        bookmarks.addItem(item(String(localized: "Remove All Bookmarks"), #selector(GridViewController.csvClearBookmarks(_:))))
        let b = item(String(localized: "Bookmarks"), nil)
        b.submenu = bookmarks
        m.addItem(b)
        m.addItem(.separator())
        m.addItem(item(String(localized: "Conditional Formatting…"), #selector(GridViewController.csvConditionalFormatting(_:))))
        m.addItem(item(String(localized: "Split View"), #selector(PaneSplitController.csvToggleSplitView(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Go To…"), #selector(GridViewController.csvGoTo(_:)), "j"))
        m.addItem(item(String(localized: "Follow End of File"), #selector(CSVDocument.csvFollowFile(_:))))
        m.addItem(item(String(localized: "Show Invisible Characters"), #selector(GridViewController.csvShowInvisible(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: String(localized: "Window"))
        m.addItem(item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        m.addItem(item(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))
        m.addItem(.separator())
        m.addItem(item(String(localized: "Welcome to \(AppVariant.name)"), #selector(AppDelegate.csvShowWelcome(_:)), "1", [.command, .shift]))
        return m
    }
}
