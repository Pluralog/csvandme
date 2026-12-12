import AppKit
import SwiftUI

/// Window: grid on the left, import options as a native inspector panel on the right, unified
/// toolbar with search.
final class DocumentWindowController: NSWindowController, NSToolbarDelegate {
    private let split = NSSplitViewController()
    private var grid: GridViewController!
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

        grid = GridViewController(document: document)
        document.grid = grid
        let main = NSSplitViewItem(viewController: grid)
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
        grid.showFindBar(replace: false)
    }
}
