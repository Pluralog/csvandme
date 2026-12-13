import AppKit
import Combine
import SwiftUI

/// Window: grid on the left, import options as a native inspector panel on the right, unified
/// toolbar with search.
final class DocumentWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate, NSToolbarItemValidation {
    private let split = NSSplitViewController()
    private var grid: GridViewController!
    private weak var csvDocument: CSVDocument?
    private var inspectorItem: NSSplitViewItem!
    /// Sidebar-like panes: dark in the “mixed” appearance (Settings → Appearance).
    private var sidePanes: [NSView] = []
    private var sidebarItem: NSSplitViewItem!
    private var cancellables: Set<AnyCancellable> = []
    /// Search fields of this window's toolbar (one, or none if removed by customizing).
    private var searchFields: [NSSearchField] = []

    init(document: CSVDocument) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.minSize = NSSize(width: 520, height: 320)
        window.tabbingMode = .preferred
        window.toolbarStyle = .unified
        super.init(window: window)
        shouldCascadeWindows = true

        csvDocument = document
        grid = GridViewController(document: document)
        document.addGrid(grid)
        let main = NSSplitViewItem(viewController: PaneSplitController(document: document, primary: grid))
        main.canCollapse = false
        #if WIKIDATA
        // Wikidata-Seitenleiste links (Funktionen, Facetten)
        let sidebar = SidePaneController(NSHostingController(rootView: WikidataSidebarView(model: grid.wikidataPanel)))
        sidePanes.append(sidebar.view)
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 240
        sidebarItem.maximumThickness = 420
        sidebarItem.isCollapsed = true
        sidebarItem.canCollapse = true
        split.addSplitViewItem(sidebarItem)
        #endif
        let inspector = SidePaneController(NSHostingController(rootView: InspectorView(state: document.state, history: document.history)))
        sidePanes.append(inspector.view)
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 280
        inspectorItem.maximumThickness = 420
        inspectorItem.isCollapsed = true
        split.addSplitViewItem(main)
        split.addSplitViewItem(inspectorItem)
        split.splitView.autosaveName = "csvandme.split"
        window.contentViewController = split
        window.initialFirstResponder = grid.table
        applySidebarAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(applySidebarAppearance),
                                               name: Theme.didChange, object: nil)
        window.setContentSize(NSSize(width: 1100, height: 700))
        windowFrameAutosaveName = "csvandme.document"

        #if WIKIDATA
        document.state.revealWikidataSidebar = { [weak self] in
            guard let self, self.sidebarItem.isCollapsed else { return }
            self.sidebarItem.animator().isCollapsed = false
        }
        #endif
        document.state.toggleInspector = { [weak self] in
            guard let self else { return }
            self.split.toggleInspector(nil)
        }
        document.state.revealInspector = { [weak self] in
            guard let self, self.inspectorItem.isCollapsed else { return }
            self.split.toggleInspector(nil)
        }

        let toolbar = NSToolbar(identifier: "csvandme.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar

        // Subtitle under the title: what was detected (separator, character set) or the sheet.
        Publishers.CombineLatest4(document.state.$dialect, document.state.$isText,
                                  document.state.$sheet, document.state.$hasImportOptions)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak document] d, isText, sheet, hasOptions in
                guard let self, let state = document?.state else { return }
                let names = state.sheetNames
                self.window?.subtitle = !hasOptions ? ""
                    : isText ? d.summary
                    : names.count > 1 && sheet < names.count ? names[sheet] : ""
            }
            .store(in: &cancellables)
        // Every change of the quick filter (typing, ✕ in the filter chip, “Remove All Filters”) goes
        // through here: mirror it into the search field and let every pane re-filter and re-highlight.
        // Deferred, because @Published emits before the property holds the new value.
        document.state.$quickFilter
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self, weak document] text in
                for f in self?.searchFields ?? [] where f.stringValue != text { f.stringValue = text }
                document?.grids.forEach { $0.searchChanged() }
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func applySidebarAppearance() {
        for v in sidePanes { v.appearance = Theme.sidebarAppearance }
    }

    override func windowDidLoad() {
        super.windowDidLoad()
    }

    // MARK: Toolbar

    private enum ID {
        static let search = NSToolbarItem.Identifier("search")
        static let resetFilter = NSToolbarItem.Identifier("resetFilter")
        static let export = NSToolbarItem.Identifier("export")
        static let sort = NSToolbarItem.Identifier("sort")
        static let analyze = NSToolbarItem.Identifier("analyze")
        // optional (View → Customize Toolbar…)
        static let find = NSToolbarItem.Identifier("findReplace")
        static let grel = NSToolbarItem.Identifier("grel")
        static let ai = NSToolbarItem.Identifier("ai")
        static let splitColumn = NSToolbarItem.Identifier("splitColumn")
        static let mergeColumns = NSToolbarItem.Identifier("mergeColumns")
        static let profile = NSToolbarItem.Identifier("profile")
        static let duplicates = NSToolbarItem.Identifier("duplicates")
        static let sql = NSToolbarItem.Identifier("sql")
        static let history = NSToolbarItem.Identifier("history")
        static let applyRecipe = NSToolbarItem.Identifier("applyRecipe")
        static let bookmark = NSToolbarItem.Identifier("bookmark")
        static let splitView = NSToolbarItem.Identifier("splitView")
        static let freeze = NSToolbarItem.Identifier("freeze")
        static let formatting = NSToolbarItem.Identifier("formatting")
        static let fontBigger = NSToolbarItem.Identifier("fontBigger")
        static let fontSmaller = NSToolbarItem.Identifier("fontSmaller")
    }

    /// Sidebar button only with the Wikidata sidebar (CSVandMe+).
    #if WIKIDATA
    private static let sidebarItems: [NSToolbarItem.Identifier] = [.toggleSidebar, .sidebarTrackingSeparator]
    #else
    private static let sidebarItems: [NSToolbarItem.Identifier] = []
    #endif

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.sidebarItems + [ID.sort, ID.analyze, ID.resetFilter, .flexibleSpace, ID.search, ID.export,
                             .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.sidebarItems + [ID.search, ID.resetFilter, ID.sort, ID.analyze, ID.export, ID.find,
                             ID.grel, ID.ai, ID.splitColumn, ID.mergeColumns, ID.profile, ID.duplicates, ID.sql,
                             ID.history, ID.applyRecipe, ID.bookmark, ID.splitView, ID.freeze, ID.formatting,
                             ID.fontBigger, ID.fontSmaller,
                             .toggleInspector, .inspectorTrackingSeparator, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        typealias G = GridViewController
        switch id {
        case ID.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Filter Rows")
            item.paletteLabel = item.label
            item.toolTip = String(localized: "Show only rows containing this text (all columns)")
            item.searchField.placeholderString = String(localized: "Filter rows")
            item.searchField.sendsSearchStringImmediately = false
            item.searchField.delegate = self
            item.searchField.target = self
            item.searchField.action = #selector(quickFilterChanged(_:))
            item.searchField.stringValue = csvDocument?.state.quickFilter ?? ""
            item.preferredWidthForSearchField = 220
            if flag { searchFields.append(item.searchField) }
            return item
        case ID.resetFilter:
            // Fixed target: with the search field focused the grid isn't in the responder chain.
            let item = button(id, String(localized: "Remove All Filters"), "line.3.horizontal.decrease.circle",
                              #selector(removeAllFilters(_:)))
            item.target = self
            return item
        case ID.export:
            return button(id, String(localized: "Export"), "square.and.arrow.up", #selector(NSDocument.saveTo(_:)))
        case ID.sort:
            let m = NSMenu()
            m.addItem(MainMenu.item(String(localized: "Sort Ascending"), #selector(G.sortAscending(_:))))
            m.addItem(MainMenu.item(String(localized: "Sort Descending"), #selector(G.sortDescending(_:))))
            m.addItem(MainMenu.item(String(localized: "Clear Sort"), #selector(G.clearSort(_:))))
            return menuButton(id, String(localized: "Sort"), "arrow.up.arrow.down", m)
        case ID.analyze:
            let m = NSMenu()
            for i in MainMenu.analysisItems() { m.addItem(i) }
            return menuButton(id, String(localized: "Analyze"), "chart.bar.doc.horizontal", m)
        case ID.find:
            return button(id, String(localized: "Find & Replace"), "text.magnifyingglass", #selector(G.csvShowFindAndReplace(_:)))
        case ID.grel:
            return button(id, String(localized: "GREL"), "function", #selector(G.csvGRELTransform(_:)))
        case ID.ai:
            return button(id, String(localized: "AI Instruction"), "sparkles", #selector(G.csvAITransform(_:)))
        case ID.splitColumn:
            return button(id, String(localized: "Split Column"), "rectangle.split.2x1", #selector(G.csvSplitColumn(_:)))
        case ID.mergeColumns:
            return button(id, String(localized: "Merge Columns"), "rectangle.compress.vertical", #selector(G.csvMergeColumns(_:)))
        case ID.profile:
            return button(id, String(localized: "Column Profile"), "chart.bar.xaxis", #selector(G.csvShowProfile(_:)))
        case ID.duplicates:
            return button(id, String(localized: "Duplicates"), "square.on.square", #selector(G.csvFindDuplicates(_:)))
        case ID.sql:
            return button(id, String(localized: "SQL"), "cylinder.split.1x2", #selector(G.csvSQLConsole(_:)))
        case ID.history:
            return button(id, String(localized: "History"), "clock.arrow.circlepath", #selector(G.csvShowHistory(_:)))
        case ID.applyRecipe:
            return button(id, String(localized: "Apply Recipe"), "list.bullet.rectangle", #selector(CSVDocument.csvApplyRecipe(_:)))
        case ID.bookmark:
            return button(id, String(localized: "Bookmark"), "bookmark", #selector(G.csvToggleBookmark(_:)))
        case ID.splitView:
            return button(id, String(localized: "Split View"), "rectangle.split.1x2", #selector(PaneSplitController.csvToggleSplitView(_:)))
        case ID.freeze:
            return button(id, String(localized: "Freeze Columns"), "snowflake", #selector(G.csvFreezeColumns(_:)))
        case ID.formatting:
            return button(id, String(localized: "Conditional Formatting"), "paintpalette", #selector(G.csvConditionalFormatting(_:)))
        case ID.fontBigger:
            return button(id, String(localized: "Bigger Font"), "textformat.size.larger", #selector(G.increaseFontSize(_:)))
        case ID.fontSmaller:
            return button(id, String(localized: "Smaller Font"), "textformat.size.smaller", #selector(G.decreaseFontSize(_:)))
        default:
            return nil
        }
    }

    func toolbarDidRemoveItem(_ notification: Notification) {
        guard let item = notification.userInfo?["item"] as? NSSearchToolbarItem else { return }
        searchFields.removeAll { $0 === item.searchField }
    }

    private func button(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.action = action
        item.isBordered = true
        return item
    }

    private func menuButton(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String, _ menu: NSMenu) -> NSToolbarItem {
        let item = NSMenuToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.menu = menu
        item.showsIndicator = true
        return item
    }

    @objc private func removeAllFilters(_ sender: Any?) {
        csvDocument?.state.clearAllFilters?()
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.action == #selector(removeAllFilters(_:)) { return !(csvDocument?.state.activeFilters.isEmpty ?? true) }
        return true
    }

    // MARK: Quick filter (toolbar search field)

    @objc private func quickFilterChanged(_ sender: NSSearchField) {
        guard let doc = csvDocument, doc.state.quickFilter != sender.stringValue else { return }
        doc.state.quickFilter = sender.stringValue
    }

    /// Esc in the search field clears it; ↩ and ↓ go back to the table.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let field = control as? NSSearchField else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.moveDown(_:)) {
            window?.makeFirstResponder(csvDocument?.grid?.table ?? grid.table)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)), !field.stringValue.isEmpty {
            field.stringValue = ""
            quickFilterChanged(field)
            return true
        }
        return false
    }

    // MARK: Suche

    @objc func focusSearch(_ sender: Any?) {
        (csvDocument?.grid ?? grid).showFindBar(replace: false)
    }
}

/// The grid area of a window: one pane, or two above each other showing the same table (View →
/// Split View) — each with its own scroll position, selection and frozen columns. The lower pane is
/// the original one, so the status bar stays at the bottom of the window. A plain NSSplitView with
/// child view controllers (a nested NSSplitViewController raised NSRangeException on window setup).
final class PaneSplitController: NSViewController, NSMenuItemValidation, NSSplitViewDelegate {
    unowned let document: CSVDocument
    let primary: GridViewController
    private(set) var secondary: GridViewController?
    private let split = NSSplitView()

    init(document: CSVDocument, primary: GridViewController) {
        self.document = document
        self.primary = primary
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        split.isVertical = false
        split.dividerStyle = .paneSplitter
        split.delegate = self
        split.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(split)
        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: container.topAnchor),
            split.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            split.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        addChild(primary)
        split.addArrangedSubview(primary.view)
        view = container
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        max(proposed, 120)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        min(proposed, splitView.bounds.height - 120)
    }

    @objc func csvToggleSplitView(_ sender: Any?) {
        if let s = secondary {
            // the lower pane keeps the position of the pane that had the focus
            let source = document.activeGrid === s ? s : primary
            let sel = source.selection
            let origin = source.table.visibleRect.origin
            s.endEditing(commit: true)
            document.removeGrid(s)
            s.view.removeFromSuperview()
            s.removeFromParent()
            secondary = nil
            primary.selection = sel
            primary.updateSelectionDisplay()
            primary.table.scroll(origin)
            view.window?.makeFirstResponder(primary.table)
            return
        }
        primary.endEditing(commit: true)
        let g = GridViewController(document: document, secondary: true)
        g.widths = primary.widths
        for c in primary.table.tableColumns { g.widths[primary.sourceColumn(of: c)] = c.width }
        g.frozenColumns = primary.frozenColumns
        g.showsInvisible = primary.showsInvisible
        document.addGrid(g)
        addChild(g)
        split.insertArrangedSubview(g.view, at: 0)
        secondary = g
        g.selection = primary.selection
        let origin = primary.table.visibleRect.origin
        split.adjustSubviews()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.split.setPosition(self.split.bounds.height / 2, ofDividerAt: 0)
            g.table.scroll(origin)
            g.updateSelectionDisplay()
            self.view.window?.makeFirstResponder(g.table)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(csvToggleSplitView(_:)) {
            item.title = secondary == nil ? String(localized: "Split View") : String(localized: "Remove Split View")
        }
        return true
    }
}

/// Sidebar/inspector content on its own sidebar material. The split view item draws its background
/// in the window's appearance, so the dark “mixed” look needs a background that follows the pane's
/// own appearance (`Theme.sidebarAppearance`).
final class SidePaneController: NSViewController {
    let content: NSViewController

    init(_ content: NSViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        addChild(content)
        let v = content.view
        v.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: effect.topAnchor),
            v.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            v.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        ])
        view = effect
    }
}
