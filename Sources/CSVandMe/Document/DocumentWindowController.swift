import AppKit
import SwiftUI

/// Window: grid on the left, import options as a native inspector panel on the right, unified
/// toolbar with search.
final class DocumentWindowController: NSWindowController, NSToolbarDelegate {
    private let split = NSSplitViewController()
    private var grid: GridViewController!
    private weak var csvDocument: CSVDocument?
    private var inspectorItem: NSSplitViewItem!
    private var sidebarItem: NSSplitViewItem!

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
        let sidebar = NSHostingController(rootView: WikidataSidebarView(model: grid.wikidataPanel))
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 240
        sidebarItem.maximumThickness = 420
        sidebarItem.isCollapsed = true
        sidebarItem.canCollapse = true
        split.addSplitViewItem(sidebarItem)
        #endif
        let inspector = NSHostingController(rootView: InspectorView(state: document.state, history: document.history))
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 280
        inspectorItem.maximumThickness = 420
        inspectorItem.isCollapsed = true
        split.addSplitViewItem(main)
        split.addSplitViewItem(inspectorItem)
        split.splitView.autosaveName = "csvandme.split"
        window.contentViewController = split
        window.initialFirstResponder = grid.table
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
    }

    required init?(coder: NSCoder) { fatalError() }

    override func windowDidLoad() {
        super.windowDidLoad()
    }

    // MARK: Symbolleiste

    private enum ID {
        static let search = NSToolbarItem.Identifier("search")
        static let resetFilter = NSToolbarItem.Identifier("resetFilter")
        static let libre = NSToolbarItem.Identifier("libre")
        static let excel = NSToolbarItem.Identifier("excel")
        static let export = NSToolbarItem.Identifier("export")
    }

    /// Sidebar button only with the Wikidata sidebar (CSVandME+).
    #if WIKIDATA
    private static let sidebarItems: [NSToolbarItem.Identifier] = [.toggleSidebar, .sidebarTrackingSeparator]
    #else
    private static let sidebarItems: [NSToolbarItem.Identifier] = []
    #endif

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.sidebarItems + [ID.search, ID.resetFilter, .flexibleSpace, ID.libre, ID.excel, ID.export,
                             .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.sidebarItems + [ID.search, ID.resetFilter, ID.libre, ID.excel, ID.export, .toggleInspector,
                             .inspectorTrackingSeparator, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ID.search:
            return button(id, String(localized: "Find & Replace"), "magnifyingglass", #selector(GridViewController.csvShowFind(_:)))
        case ID.resetFilter:
            return button(id, String(localized: "Reset Filters"), "line.3.horizontal.decrease.circle",
                          #selector(GridViewController.clearFilters(_:)))
        case ID.libre:
            return appButton(id, .libreOffice, #selector(CSVDocument.openInLibreOffice(_:)))
        case ID.excel:
            return appButton(id, .excel, #selector(CSVDocument.openInExcel(_:)))
        case ID.export:
            return button(id, String(localized: "Export"), "square.and.arrow.up", #selector(NSDocument.saveTo(_:)))
        default:
            return nil
        }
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

    /// Button with the real app icon of LibreOffice/Excel.
    private func appButton(_ id: NSToolbarItem.Identifier, _ app: ExternalApp, _ action: Selector) -> NSToolbarItem {
        let label = String(localized: "Open in \(app.name)")
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        if let url = app.url {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 18, height: 18)
            item.image = icon
        } else {
            item.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: label)
        }
        item.action = action
        item.isBordered = true
        return item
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
