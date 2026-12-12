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
    var alignRight = false { didSet { if alignRight != oldValue { needsDisplay = true } } }
    var isMatch = false { didSet { if isMatch != oldValue { needsDisplay = true } } }
    #if WIKIDATA
    /// Wikidata cell: own rendering with status dot and QID links.
    var wd: WDCell? { didSet { if wd != oldValue { needsDisplay = true } } }
    /// Clickable spots (QID links, ✓/✓✓, Search) from the last drawing.
    var hotRects: [(rect: NSRect, action: WDCellAction)] = [] {
        didSet { if hotRects.map(\.rect) != oldValue.map(\.rect) { window?.invalidateCursorRects(for: self) } }
    }
    /// Show candidates below each other (the row is taller for that).
    var showsInlineCandidates = false { didSet { if showsInlineCandidates != oldValue { needsDisplay = true } } }
    #endif

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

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
        if isMatch {
            NSColor.findHighlightColor.withAlphaComponent(0.45).setFill()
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
        } else if !hotRects.isEmpty {
            hotRects = []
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
        if isCursor {
            Theme.accent.setStroke()
            let path = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
            path.lineWidth = 2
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
/// click selects whole rows.
final class RowRulerView: NSRulerView {
    weak var table: NSTableView?
    weak var controller: GridViewController?
    private var dragAnchor: Int?

    init(scrollView: NSScrollView, table: NSTableView) {
        self.table = table
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = table
        ruleThickness = 44
    }

    required init(coder: NSCoder) { fatalError() }

    override var requiredThickness: CGFloat { ruleThickness }

    func updateThickness(rowCount: Int) {
        let digits = max(3, String(rowCount).count)
        let w = ceil(CGFloat(digits) * Theme.gridFontSize * 0.62) + 16
        if abs(w - ruleThickness) > 0.5 { ruleThickness = w }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let table else { return }
        Theme.rulerBackground.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        let visible = table.visibleRect
        let range = table.rows(in: visible)
        guard range.length > 0 else { return }
        let p = NSMutableParagraphStyle()
        p.alignment = .right
        let font = NSFont.monospacedDigitSystemFont(ofSize: max(9, Theme.gridFontSize - 1.5), weight: .regular)
        let selected = controller?.selectedRowSet ?? IndexSet()
        for row in range.location..<(range.location + range.length) {
            let rr = convert(table.rect(ofRow: row), from: table)
            if selected.contains(row) {
                Theme.selectionFill.setFill()
                NSRect(x: 0, y: rr.minY, width: bounds.width - 1, height: rr.height).fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: selected.contains(row) ? Theme.accent : Theme.rulerText,
                .paragraphStyle: p,
            ]
            let h = ceil(font.ascender - font.descender)
            let r = NSRect(x: 2, y: rr.midY - h / 2, width: bounds.width - 8, height: h)
            // empty row at the end: typing here creates a new row
            let label = controller?.isNewRow(row) == true ? "＋" : "\(row + 1)"
            (label as NSString).draw(with: r, options: .usesLineFragmentOrigin, attributes: attrs)
        }
    }

    private func row(at event: NSEvent) -> Int {
        guard let table else { return -1 }
        let p = table.convert(event.locationInWindow, from: nil)
        // On macOS 26 visibleRect starts left of the table (the clip view lies under the ruler) — x
        // must lie inside the table.
        return table.row(at: NSPoint(x: max(0, table.visibleRect.minX) + 1, y: p.y))
    }

    override func mouseDown(with event: NSEvent) {
        let r = row(at: event)
        guard r >= 0, let controller else { return }
        window?.makeFirstResponder(table)
        let shift = event.modifierFlags.contains(.shift)
        let cmd = event.modifierFlags.contains(.command)
        if shift, let a = controller.selection.anchor?.row {
            controller.selectRows(min(a, r)...max(a, r), adding: false, anchorRow: a)
            dragAnchor = a
        } else {
            controller.selectRows(r...r, adding: cmd, anchorRow: r)
            dragAnchor = r
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let a = dragAnchor, let table else { return }
        table.autoscroll(with: event)
        var r = row(at: event)
        if r < 0 {
            let p = table.convert(event.locationInWindow, from: nil)
            r = p.y < table.visibleRect.minY ? max(0, table.rows(in: table.visibleRect).location) : table.numberOfRows - 1
        }
        controller?.selectRows(min(a, r)...max(a, r), adding: false, anchorRow: a)
    }

    override func mouseUp(with event: NSEvent) { dragAnchor = nil }

    /// Right-click on a row number: row context menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        let r = row(at: event)
        guard r >= 0, let controller else { return nil }
        window?.makeFirstResponder(table)
        return controller.rowContextMenu(at: r)
    }
}
