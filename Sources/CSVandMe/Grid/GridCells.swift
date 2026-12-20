import AppKit
import CMCore

/// Lean cell view: draws only text + selection, no subviews.
final class GridCellView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("cell")

    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isCursor = false { didSet { if isCursor != oldValue { needsDisplay = true } } }
    var isEdited = false { didSet { if isEdited != oldValue { needsDisplay = true } } }
    var isDiff = false { didSet { if isDiff != oldValue { needsDisplay = true } } }
    /// Violates the table schema (Data → Check Against Schema).
    var isIssue = false { didSet { if isIssue != oldValue { needsDisplay = true } } }
    var alignRight = false { didSet { if alignRight != oldValue { needsDisplay = true } } }
    var isMatch = false { didSet { if isMatch != oldValue { needsDisplay = true } } }
    /// Conditional formatting (View → Conditional Formatting) — drawn below everything else.
    var fill: NSColor? { didSet { if fill != oldValue { needsDisplay = true } } }
    #if WIKIDATA
    /// Wikidata cell: own rendering with status dot and QID links.
    var wd: WDCell? { didSet { if wd != oldValue { needsDisplay = true } } }
    /// Clickable spots (QID links, ✓/✓✓, Search) from the last drawing.
    var hotRects: [(rect: NSRect, action: WDCellAction)] = [] {
        didSet { if hotRects.map(\.rect) != oldValue.map(\.rect) { window?.invalidateCursorRects(for: self) } }
    }
    /// Show candidates below each other (the row is taller for that).
    var showsInlineCandidates = false { didSet { if showsInlineCandidates != oldValue { needsDisplay = true } } }
    /// Tooltip of the cell's first line (query, status, values); candidate lines have their own.
    var wdCellTip: String? { didSet { if wdCellTip != oldValue { updateToolTipRegions() } } }
    /// Tooltip areas from the last drawing (first line, each candidate line, the ✓ buttons).
    var tipRegions: [(rect: NSRect, tip: String)] = [] {
        didSet {
            if tipRegions.map(\.rect) != oldValue.map(\.rect) || tipRegions.map(\.tip) != oldValue.map(\.tip) {
                updateToolTipRegions()
            }
        }
    }
    var tipTags: [NSView.ToolTipTag] = []
    /// A diff/schema tooltip (set by the grid) wins over the Wikidata regions.
    override var toolTip: String? {
        didSet { if toolTip != oldValue { updateToolTipRegions() } }
    }
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// Since macOS 14 views don't clip by default — long Wikidata lines would draw into the
    /// neighbouring columns.
    override var clipsToBounds: Bool {
        get { true }
        set {}
    }

    // MARK: Accessibility (the cell draws its text itself, so VoiceOver needs it explicitly)

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { WDCell.isCell(text) ? CellDisplay.text(text) : text }
    override func isAccessibilitySelected() -> Bool { isSelected }

    static var attributes: [NSAttributedString.Key: Any] = makeAttributes(right: false)
    static var attributesRight: [NSAttributedString.Key: Any] = makeAttributes(right: true)

    static func makeAttributes(right: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = right ? .right : .left
        return [.font: Theme.gridFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
    }

    static func refreshFonts() {
        attributes = makeAttributes(right: false)
        attributesRight = makeAttributes(right: true)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let fill {
            fill.setFill()
            bounds.fill()
        }
        if isMatch {
            NSColor.findHighlightColor.withAlphaComponent(0.45).setFill()
            bounds.fill()
        }
        if isIssue {
            NSColor.systemOrange.withAlphaComponent(0.22).setFill()
            bounds.fill()
        }
        if isDiff {
            Theme.diffFill.setFill()
            bounds.fill()
        }
        if isSelected {
            Theme.selectionFill.setFill()
            bounds.fill()
        }
        if isEdited {
            // small triangle at the top right: changed cell
            let p = NSBezierPath()
            p.move(to: NSPoint(x: bounds.maxX - 6, y: 0))
            p.line(to: NSPoint(x: bounds.maxX, y: 0))
            p.line(to: NSPoint(x: bounds.maxX, y: 6))
            p.close()
            Theme.editedMarker.setFill()
            p.fill()
        }
        #if WIKIDATA
        if let wd {
            drawWikidata(wd)
        } else {
            if !hotRects.isEmpty { hotRects = [] }
            if !tipRegions.isEmpty { tipRegions = [] }
        }
        let plain = wd == nil
        #else
        let plain = true
        #endif
        if !text.isEmpty && plain {
            // render multi-line values on one line
            let display = text.contains(where: \.isNewline)
                ? text.replacingOccurrences(of: "\r\n", with: " ⏎ ").replacingOccurrences(of: "\n", with: " ⏎ ")
                : text
            let font = Theme.gridFont
            let h = ceil(font.ascender - font.descender)
            // in tall rows (candidates below each other) align to the top
            let r = NSRect(x: 5, y: (min(bounds.height, Theme.rowHeight) - h) / 2, width: bounds.width - 10, height: h)
            (display as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                       attributes: alignRight ? Self.attributesRight : Self.attributes)
        }
        if isCursor && Theme.cursorWidth > 0 {
            Theme.cursorColor.setStroke()
            let w = Theme.cursorWidth
            let path = NSBezierPath(rect: bounds.insetBy(dx: w / 2, dy: w / 2))
            path.lineWidth = w
            path.stroke()
        }
    }

    #if WIKIDATA
    override func resetCursorRects() {
        for l in hotRects { addCursorRect(l.rect, cursor: .pointingHand) }
    }
    #endif
}

/// Column header with sort arrow and filter button (like LibreOffice's AutoFilter).
final class GridHeaderCell: NSTableHeaderCell {
    var sortAscending: Bool?
    var sortRank = 0
    var isFiltered = false
    var isColumnSelected = false
    #if WIKIDATA
    /// Wikidata column: proportions per status as a bar at the bottom edge.
    var wdStats: WDColumnStats?
    #endif

    static let buttonWidth: CGFloat = 18

    static func buttonRect(in cellFrame: NSRect) -> NSRect {
        NSRect(x: cellFrame.maxX - buttonWidth - 3, y: cellFrame.minY, width: buttonWidth, height: cellFrame.height)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        // filler area right of the last column: draw nothing
        if stringValue.isEmpty { return }
        if isColumnSelected {
            Theme.selectionFill.setFill()
            cellFrame.fill()
        }
        #if WIKIDATA
        if let s = wdStats, s.total > 0 {
            let bar = NSRect(x: cellFrame.minX + 4, y: cellFrame.maxY - 4, width: cellFrame.width - 8, height: 3)
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
            var x = bar.minX
            for (n, st) in [(s.matched, WDCell.Status.matched), (s.new, .new), (s.candidates, .candidates),
                            (s.pending, .pending), (s.none, .none)] where n > 0 {
                let w = bar.width * CGFloat(n) / CGFloat(s.total)
                WDColors.color(st).setFill()
                NSRect(x: x, y: bar.minY, width: w, height: bar.height).fill()
                x += w
            }
        }
        #endif
        var titleFrame = cellFrame.insetBy(dx: 5, dy: 0)
        titleFrame.size.width -= Self.buttonWidth + 4

        // Sortierpfeil
        if let asc = sortAscending {
            let name = asc ? "arrow.up" : "arrow.down"
            if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .bold)) {
                let r = NSRect(x: titleFrame.maxX - 10, y: cellFrame.midY - 5, width: 10, height: 10)
                tinted(img, Theme.accent).draw(in: r)
                titleFrame.size.width -= 13
            }
        }
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(11, Theme.gridFontSize - 0.5), weight: .semibold),
            .foregroundColor: NSColor.headerTextColor,
            .paragraphStyle: p,
        ]
        let font = attrs[.font] as! NSFont
        let h = ceil(font.ascender - font.descender)
        let tr = NSRect(x: titleFrame.minX, y: cellFrame.midY - h / 2, width: titleFrame.width, height: h)
        (stringValue as NSString).draw(with: tr, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)

        // Filter-Knopf
        let b = Self.buttonRect(in: cellFrame)
        let symbol = isFiltered ? "line.3.horizontal.decrease.circle.fill" : "chevron.down"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Filter")?
            .withSymbolConfiguration(.init(pointSize: isFiltered ? 11 : 9, weight: .semibold)) {
            let s = img.size
            let r = NSRect(x: b.midX - s.width / 2, y: b.midY - s.height / 2, width: s.width, height: s.height)
            tinted(img, isFiltered ? Theme.accent : .tertiaryLabelColor).draw(in: r)
        }
    }

    private func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        let img = image.copy() as! NSImage
        img.lockFocus()
        color.set()
        NSRect(origin: .zero, size: img.size).fill(using: .sourceAtop)
        img.unlockFocus()
        img.isTemplate = false
        return img
    }
}

/// Header view: clicking the arrow opens sort/filter, right-click a context menu, otherwise column
/// selection/moving/resizing.
final class GridHeaderView: NSTableHeaderView {
    weak var controller: GridViewController?

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let col = column(at: p)
        if col >= 0 {
            let rect = headerRect(ofColumn: col)
            if GridHeaderCell.buttonRect(in: rect).contains(p) {
                controller?.showColumnMenu(viewColumn: col)
                return
            }
            // Double-clicking the title sorts; at the column divider NSTableView takes over (→
            // sizeToFitWidthOfColumn: optimal width).
            let nearDivider = p.x - rect.minX < 5 || rect.maxX - p.x < 5
            if event.clickCount == 2 && !nearDivider {
                controller?.headerDoubleClicked(viewColumn: col)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        let col = column(at: p)
        guard col >= 0 else { return nil }
        return controller?.headerContextMenu(viewColumn: col)
    }
}

/// Row numbers as the scroll view's vertical ruler: stays in place while scrolling horizontally; a
/// click selects whole rows. With frozen columns the ruler is wider and also draws those columns'
/// cells (the table hides them) — clicks there select, double-clicks edit.
final class RowRulerView: NSRulerView {
    weak var table: NSTableView?
    weak var controller: GridViewController?
    private var dragAnchor: Int?
    private var dragAdds = false   // ⌘-drag: extend the newest rectangle only
    /// Dragging that started in a frozen cell (cell selection instead of row selection).
    private var draggingCells = false
    /// Widths of the frozen columns (view columns 0..<count).
    var frozenWidths: [CGFloat] = [] { didSet { if frozenWidths != oldValue { needsDisplay = true } } }
    /// Width of the row-number part.
    private(set) var numberWidth: CGFloat = 44
    private let scratch = GridCellView()

    init(scrollView: NSScrollView, table: NSTableView) {
        self.table = table
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = table
        ruleThickness = 44
    }

    required init(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var requiredThickness: CGFloat { ruleThickness }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .ruler }
    override func accessibilityLabel() -> String? { String(localized: "Row numbers") }

    func updateThickness(rowCount: Int) {
        let digits = max(3, String(rowCount).count)
        numberWidth = ceil(CGFloat(digits) * Theme.gridFontSize * 0.62) + 16
        let w = numberWidth + frozenWidths.reduce(0, +)
        if abs(w - ruleThickness) > 0.5 { ruleThickness = w }
    }

    func frozenColumnX(_ i: Int) -> CGFloat { numberWidth + frozenWidths.prefix(i).reduce(0, +) }

    func frozenCellRect(row: Int, col: Int) -> NSRect {
        guard let table, col < frozenWidths.count else { return .zero }
        let rr = convert(table.rect(ofRow: row), from: table)
        return NSRect(x: frozenColumnX(col), y: rr.minY, width: frozenWidths[col], height: rr.height)
    }

    /// Frozen column at an x position in the ruler.
    func frozenColumn(atX x: CGFloat) -> Int? {
        guard x >= numberWidth else { return nil }
        var left = numberWidth
        for (i, w) in frozenWidths.enumerated() {
            if x < left + w { return i }
            left += w
        }
        return nil
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let table else { return }
        Theme.rulerBackground.setFill()
        bounds.fill()

        let visible = table.visibleRect
        let range = table.rows(in: visible)
        let p = NSMutableParagraphStyle()
        p.alignment = .right
        let font = NSFont.monospacedDigitSystemFont(ofSize: max(9, Theme.gridFontSize - 1.5), weight: .regular)
        let selected = controller?.selectedRowSet ?? IndexSet()
        let frozen = !frozenWidths.isEmpty
        let backgrounds = NSColor.alternatingContentBackgroundColors
        if range.length > 0 {
            for row in range.location..<(range.location + range.length) {
                let rr = convert(table.rect(ofRow: row), from: table)
                if selected.contains(row) {
                    Theme.selectionFill.setFill()
                    NSRect(x: 0, y: rr.minY, width: numberWidth - 1, height: rr.height).fill()
                }
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: selected.contains(row) ? Theme.accent : Theme.rulerText,
                    .paragraphStyle: p,
                ]
                let h = ceil(font.ascender - font.descender)
                let r = NSRect(x: 2, y: rr.midY - h / 2, width: numberWidth - 8, height: h)
                // empty row at the end: typing here creates a new row
                let label = controller?.isNewRow(row) == true ? "＋" : "\(row + 1)"
                (label as NSString).draw(with: r, options: .usesLineFragmentOrigin, attributes: attrs)
                if controller?.isBookmarked(viewRow: row) == true {
                    // bookmark: a bar at the left edge of the row number
                    Theme.accent.setFill()
                    NSBezierPath(roundedRect: NSRect(x: 1, y: rr.minY + 2, width: 4, height: rr.height - 4), xRadius: 2, yRadius: 2).fill()
                }
                if frozen, let controller {
                    let area = NSRect(x: numberWidth, y: rr.minY, width: bounds.width - numberWidth, height: rr.height)
                    (Theme.zebra && backgrounds.count > 1 ? backgrounds[row % 2] : backgrounds[0]).setFill()
                    area.fill()
                    drawFrozenCells(row: row, rowRect: rr, controller: controller)
                }
            }
        }
        NSColor.separatorColor.setFill()
        NSRect(x: numberWidth - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        if frozen {
            // a stronger line marks the end of the frozen area
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.maxX - 2, y: bounds.minY, width: 2, height: bounds.height).fill()
        }
    }

    private func drawFrozenCells(row: Int, rowRect rr: NSRect, controller: GridViewController) {
        let mask = Theme.gridLines.mask
        for (i, w) in frozenWidths.enumerated() {
            let r = NSRect(x: frozenColumnX(i), y: rr.minY, width: w, height: rr.height)
            guard i < controller.model.columnCount else { break }
            controller.configure(scratch, row: row, sourceColumn: controller.model.sourceColumn(i))
            scratch.frame = NSRect(origin: .zero, size: r.size)
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: r.minX, yBy: r.minY)
            t.concat()
            NSRect(origin: .zero, size: r.size).clip()
            scratch.draw(scratch.bounds)
            NSGraphicsContext.restoreGraphicsState()
            Theme.gridLine.setFill()
            if mask.contains(.solidVerticalGridLineMask) {
                NSRect(x: r.maxX - 1, y: r.minY, width: 1, height: r.height).fill()
            }
            if mask.contains(.solidHorizontalGridLineMask) {
                NSRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1).fill()
            }
        }
    }

    private func row(at event: NSEvent) -> Int {
        guard let table else { return -1 }
        let p = table.convert(event.locationInWindow, from: nil)
        // On macOS 26 visibleRect starts left of the table (the clip view lies under the ruler) — x
        // must lie inside the table.
        return table.row(at: NSPoint(x: max(0, table.visibleRect.minX) + 1, y: p.y))
    }

    private func frozenColumn(at event: NSEvent) -> Int? {
        frozenColumn(atX: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDown(with event: NSEvent) {
        let r = row(at: event)
        guard r >= 0, let controller else { return }
        window?.makeFirstResponder(table)
        let shift = event.modifierFlags.contains(.shift)
        let cmd = event.modifierFlags.contains(.command)
        if let c = frozenColumn(at: event) {
            let p = CellPos(row: r, col: c)
            if event.clickCount == 2 {
                controller.beginEditing(at: p)
                return
            }
            controller.mouseSelect(p, extend: shift, add: cmd)
            draggingCells = true
            return
        }
        draggingCells = false
        dragAdds = cmd && !shift
        if shift, let a = controller.selection.anchor?.row {
            controller.selectRows(min(a, r)...max(a, r), adding: false, anchorRow: a)
            dragAnchor = a
        } else if cmd {
            // a deselected row must not be re-selected by a tiny drag
            dragAnchor = controller.toggleRow(r) ? nil : r
        } else {
            controller.selectRows(r...r, adding: cmd, anchorRow: r)
            dragAnchor = r
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let table else { return }
        table.autoscroll(with: event)
        var r = row(at: event)
        if r < 0 {
            let p = table.convert(event.locationInWindow, from: nil)
            r = p.y < table.visibleRect.minY ? max(0, table.rows(in: table.visibleRect).location) : table.numberOfRows - 1
        }
        if draggingCells {
            // inside the frozen area, or on into the table's columns
            let tp = table.convert(event.locationInWindow, from: nil)
            let c = frozenColumn(at: event) ?? max(table.column(at: tp), frozenWidths.count - 1)
            controller?.dragSelect(to: CellPos(row: r, col: max(0, c)))
            return
        }
        guard let a = dragAnchor else { return }
        controller?.selectRows(min(a, r)...max(a, r), adding: false, replacingLast: dragAdds, anchorRow: a)
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
        draggingCells = false
    }

    /// Right-click on a row number: row context menu; on a frozen cell: cell context menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        let r = row(at: event)
        guard r >= 0, let controller else { return nil }
        window?.makeFirstResponder(table)
        if let c = frozenColumn(at: event) { return controller.cellContextMenu(at: CellPos(row: r, col: c)) }
        return controller.rowContextMenu(at: r)
    }
}

/// Headers of the frozen columns, above the ruler (`GridScrollView` positions it).
final class FrozenHeaderView: NSView {
    weak var controller: GridViewController?

    override var isFlipped: Bool { true }

    private var ruler: RowRulerView? { controller?.ruler }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard let controller, let ruler else { return }
        // same appearance as the real header, so the semi-transparent chevrons match
        let appearance = controller.table.headerView?.effectiveAppearance ?? effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            for (i, w) in ruler.frozenWidths.enumerated() where i < controller.table.tableColumns.count {
                let r = NSRect(x: ruler.frozenColumnX(i), y: 0, width: w, height: bounds.height)
                controller.table.tableColumns[i].headerCell.draw(withFrame: r, in: self)
            }
        }
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.minX, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
        NSRect(x: bounds.maxX - 2, y: 0, width: 2, height: bounds.height).fill()
    }

    private func column(at event: NSEvent) -> (Int, NSRect)? {
        guard let ruler else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        guard let i = ruler.frozenColumn(atX: p.x) else { return nil }
        return (i, NSRect(x: ruler.frozenColumnX(i), y: 0, width: ruler.frozenWidths[i], height: bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller, let (vc, rect) = column(at: event) else { return }
        let p = convert(event.locationInWindow, from: nil)
        if GridHeaderCell.buttonRect(in: rect).contains(p) {
            controller.showColumnMenu(viewColumn: vc)
            return
        }
        controller.frozenHeaderClicked(viewColumn: vc, event: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller, let (vc, _) = column(at: event) else { return nil }
        return controller.headerContextMenu(viewColumn: vc)
    }
}

/// Scroll view that places the frozen columns' header above the ruler.
final class GridScrollView: NSScrollView {
    weak var frozenHeader: FrozenHeaderView?

    /// Width of the document area hidden under the row ruler. On macOS 26 the clip view extends
    /// under the ruler (left content inset), earlier versions place it beside the ruler (0).
    var obscuredLeft: CGFloat {
        guard rulersVisible, let r = verticalRulerView else { return 0 }
        return max(0, r.frame.maxX - contentView.frame.minX)
    }

    /// Smallest x the clip view may scroll to (−inset under the ruler on macOS 26).
    var leftmostX: CGFloat {
        let b = contentView.bounds
        return contentView.constrainBoundsRect(NSRect(x: -1e7, y: b.minY, width: b.width, height: b.height)).minX
    }

    func scrollToLeftEdge() {
        var o = contentView.bounds.origin
        guard abs(o.x - leftmostX) > 0.5 else { return }
        o.x = leftmostX
        contentView.scroll(to: o)
        reflectScrolledClipView(contentView)
    }

    /// Horizontally scrolls a document rect into the part not covered by the ruler
    /// (`NSTableView.scrollColumnToVisible` treats the area under the ruler as visible).
    func scrollHorizontallyToVisible(_ r: NSRect) {
        let b = contentView.bounds
        let left = b.minX + obscuredLeft
        var x = b.minX
        if r.minX < left || r.width > b.maxX - left {
            x = r.minX - obscuredLeft
        } else if r.maxX > b.maxX {
            x = r.maxX - b.width
        } else {
            return
        }
        let c = contentView.constrainBoundsRect(NSRect(x: x, y: b.minY, width: b.width, height: b.height))
        guard abs(c.minX - b.minX) > 0.5 else { return }
        contentView.scroll(to: c.origin)
        reflectScrolledClipView(contentView)
    }

    override func tile() {
        // When the ruler's thickness (and with it the left inset) changes — row count grew while
        // indexing, frozen columns, font size — a view scrolled to the left edge stays there
        // instead of leaving the first column partly under the ruler.
        let wasAtLeftEdge = contentView.bounds.minX <= leftmostX + 0.5
        super.tile()
        if wasAtLeftEdge { scrollToLeftEdge() }
        guard let frozenHeader, let ruler = verticalRulerView, rulersVisible,
              let headerClip = (documentView as? NSTableView)?.headerView?.superview else { return }
        frozenHeader.frame = NSRect(x: ruler.frame.minX, y: headerClip.frame.minY,
                                    width: ruler.frame.width, height: headerClip.frame.height)
        // The header clip view extends under the ruler and is re-added by tiling — keep the
        // frozen header on top so it gets the clicks.
        if subviews.last !== frozenHeader { addSubview(frozenHeader, positioned: .above, relativeTo: nil) }
    }
}
