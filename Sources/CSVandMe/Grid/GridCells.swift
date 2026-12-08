import AppKit
import CMCore

/// Schlanke Zellansicht: zeichnet nur Text + Auswahl, keine Subviews.
final class GridCellView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("cell")

    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isCursor = false { didSet { if isCursor != oldValue { needsDisplay = true } } }
    var isEdited = false { didSet { if isEdited != oldValue { needsDisplay = true } } }
    var isDiff = false { didSet { if isDiff != oldValue { needsDisplay = true } } }
    var alignRight = false { didSet { if alignRight != oldValue { needsDisplay = true } } }
    var isMatch = false { didSet { if isMatch != oldValue { needsDisplay = true } } }
    /// Wikidata-Zelle: eigene Darstellung mit Statuspunkt und QID-Links.
    var wd: WDCell? { didSet { if wd != oldValue { needsDisplay = true } } }
    /// Klickbare Stellen (QID-Links, ✓/✓✓, Suchen) aus dem letzten Zeichnen.
    private(set) var hotRects: [(rect: NSRect, action: WDCellAction)] = [] {
        didSet { if hotRects.map(\.rect) != oldValue.map(\.rect) { window?.invalidateCursorRects(for: self) } }
    }
    /// Kandidaten untereinander zeigen (Zeile ist dafür höher).
    var showsInlineCandidates = false { didSet { if showsInlineCandidates != oldValue { needsDisplay = true } } }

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
            // kleines Dreieck oben rechts: geänderte Zelle
            let p = NSBezierPath()
            p.move(to: NSPoint(x: bounds.maxX - 6, y: 0))
            p.line(to: NSPoint(x: bounds.maxX, y: 0))
            p.line(to: NSPoint(x: bounds.maxX, y: 6))
            p.close()
            Theme.editedMarker.setFill()
            p.fill()
        }
        if let wd {
            drawWikidata(wd)
        } else if !hotRects.isEmpty {
            hotRects = []
        }
        if !text.isEmpty && wd == nil {
            // Mehrzeilige Werte einzeilig darstellen
            let display = text.contains(where: \.isNewline)
                ? text.replacingOccurrences(of: "\r\n", with: " ⏎ ").replacingOccurrences(of: "\n", with: " ⏎ ")
                : text
            let font = Theme.gridFont
            let h = ceil(font.ascender - font.descender)
            // In hohen Zeilen (Kandidaten untereinander) oben ausrichten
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

    // MARK: Wikidata

    /// Höhe einer Zusatzzeile (Kandidaten untereinander).
    static var inlineLineHeight: CGFloat { ceil(Theme.gridFontSize * 1.5) }

    /// Erste Zeile: ● Label Q64 · Label Q1055 · +2 — Punkt in Statusfarbe, QIDs als Links.
    /// Bei offenen Kandidaten (und hoher Zeile) darunter je Kandidat ✓ ✓✓ Label (Score),
    /// zuletzt „Neues Item“ und „Suchen …“ — wie in OpenRefine.
    private func drawWikidata(_ c: WDCell) {
        let font = Theme.gridFont
        let small = NSFont.systemFont(ofSize: max(9, Theme.gridFontSize - 1.5))
        let idFont = NSFont.monospacedDigitSystemFont(ofSize: max(9, Theme.gridFontSize - 2), weight: .regular)
        let h = ceil(font.ascender - font.descender)
        let firstLine = min(bounds.height, Theme.rowHeight)
        let y = (firstLine - h) / 2
        var x: CGFloat = 5
        var hot: [(NSRect, WDCellAction)] = []

        // Statuspunkt
        let d: CGFloat = 7
        WDColors.color(c.status).setFill()
        let dot = NSRect(x: x, y: firstLine / 2 - d / 2, width: d, height: d)
        if c.status == .new {
            NSBezierPath(roundedRect: dot, xRadius: 1.5, yRadius: 1.5).fill()
        } else {
            NSBezierPath(ovalIn: dot).fill()
        }
        x += d + 5

        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let weak: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let italic: [NSAttributedString.Key: Any] = [
            .font: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let link: [NSAttributedString.Key: Any] = [.font: idFont, .foregroundColor: NSColor.linkColor]
        let maxX = bounds.width - 4

        func draw(_ s: String, _ a: [NSAttributedString.Key: Any], lineHeight: CGFloat? = nil) -> NSRect {
            let size = (s as NSString).size(withAttributes: a)
            let f = a[.font] as? NSFont ?? font
            let fh = ceil(f.ascender - f.descender)
            let r = NSRect(x: x, y: y + (h - fh) / 2 + (f === idFont ? 1 : 0), width: size.width, height: fh)
            (s as NSString).draw(at: r.origin, withAttributes: a)
            x += size.width
            return r
        }

        // Kandidaten untereinander; ohne Treffer nur die Zeile „Neues Item · Suchen …“
        let inline = showsInlineCandidates && ((c.status == .candidates && !c.candidates.isEmpty) || c.status == .none)
        var items: [(WDValue, Bool)] = c.values.map { ($0, false) }
        if c.status == .candidates, let best = c.candidates.first, items.isEmpty, !inline { items = [(best, true)] }

        if items.isEmpty {
            let t = c.query ?? ""
            _ = draw(t.isEmpty ? c.status.title : t, italic)
            if c.status == .pending { _ = draw("  nicht abgefragt", [.font: idFont, .foregroundColor: NSColor.systemOrange]) }
            if c.status == .new { _ = draw("  neu", [.font: idFont, .foregroundColor: NSColor.systemBlue]) }
        } else {
            for (i, (v, tentative)) in items.enumerated() {
                if x > maxX - 20 {
                    _ = draw(" · +\(items.count - i)", weak)
                    break
                }
                if i > 0 { _ = draw(" · ", weak) }
                let label = v.id != nil ? (v.label ?? "") : v.displayText
                if !label.isEmpty { _ = draw(label, tentative ? weak : normal) }
                if let id = v.id {
                    x += label.isEmpty ? 0 : 4
                    let r = draw(id, link)
                    if r.minX < maxX { hot.append((r.insetBy(dx: -2, dy: -2), .open(id))) }
                }
                if tentative {
                    _ = draw(" ?", weak)
                    if c.candidates.count > 1 { _ = draw("  +\(c.candidates.count - 1)", [.font: idFont, .foregroundColor: NSColor.tertiaryLabelColor]) }
                }
            }
            if c.more { _ = draw(" …", weak) }
            if c.status == .candidates && !c.values.isEmpty { _ = draw(" ?", weak) }
        }

        if inline {
            let lh = Self.inlineLineHeight
            let sh = ceil(small.ascender - small.descender)
            let smallWeak: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: NSColor.secondaryLabelColor]
            let smallLink: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: NSColor.linkColor]
            var lineTop = firstLine
            func button(_ title: String, _ action: WDCellAction, tip: Bool = false) {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(8, Theme.gridFontSize - 2.5), weight: .bold),
                                                        .foregroundColor: Theme.accent]
                let size = (title as NSString).size(withAttributes: a)
                let r = NSRect(x: x, y: lineTop + (lh - 14) / 2, width: max(16, size.width + 6), height: 14)
                Theme.accent.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
                (title as NSString).draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: a)
                hot.append((r.insetBy(dx: -1, dy: -1), action))
                x = r.maxX + 3
            }
            func text(_ s: String, _ a: [NSAttributedString.Key: Any]) -> NSRect {
                let size = (s as NSString).size(withAttributes: a)
                let r = NSRect(x: x, y: lineTop + (lh - sh) / 2, width: size.width, height: sh)
                (s as NSString).draw(at: r.origin, withAttributes: a)
                x += size.width
                return r
            }
            for (i, cand) in c.candidates.prefix(Self.maxInlineCandidates).enumerated() {
                if lineTop + lh > bounds.height + 0.5 { break }
                x = 17
                button("✓", .match(i, all: false))
                button("✓✓", .match(i, all: true))
                x += 2
                let r = text(cand.label ?? cand.id ?? "", smallLink)
                if let id = cand.id { hot.append((r.insetBy(dx: -1, dy: -1), .open(id))) }
                if let s = cand.score { _ = text("  (\(Int(s)))", smallWeak) }
                if let d = cand.desc, x < maxX - 30 { _ = text("  " + d, [.font: small, .foregroundColor: NSColor.tertiaryLabelColor]) }
                lineTop += lh
            }
            if lineTop + lh <= bounds.height + 0.5 {
                x = 17
                button("✓", .newItem(all: false))
                button("✓✓", .newItem(all: true))
                x += 2
                _ = text("Neues Item", smallWeak)
                if c.candidates.count > Self.maxInlineCandidates {
                    _ = text("   ", smallWeak)
                    let r = text("Alle \(c.candidates.count) …", smallLink)
                    hot.append((r, .search))
                }
                _ = text("   ", smallWeak)
                let r = text("Suchen …", smallLink)
                hot.append((r, .search))
            }
        }
        hotRects = hot
    }

    static let maxInlineCandidates = 5

    /// Zusätzliche Zeilen, die eine Zelle mit Kandidaten untereinander braucht.
    static func inlineExtraLines(_ c: WDCell) -> Int {
        guard c.status == .candidates, !c.candidates.isEmpty else { return 0 }
        return min(c.candidates.count, maxInlineCandidates) + 1
    }

    /// Klickbare Stelle unter dem Punkt (Ansichtskoordinaten).
    func action(at p: NSPoint) -> WDCellAction? {
        hotRects.first { $0.rect.contains(p) }?.action
    }

    override func resetCursorRects() {
        for l in hotRects { addCursorRect(l.rect, cursor: .pointingHand) }
    }
}

/// Klick in einer Wikidata-Zelle.
enum WDCellAction: Equatable {
    case open(String)
    case match(Int, all: Bool)
    case newItem(all: Bool)
    case search
}

/// Spaltenkopf mit Sortierpfeil und Filter-Knopf (wie LibreOffice-AutoFilter).
final class GridHeaderCell: NSTableHeaderCell {
    var sortAscending: Bool?
    var sortRank = 0
    var isFiltered = false
    var isColumnSelected = false
    /// Wikidata-Spalte: Anteile je Status als Balken am unteren Rand.
    var wdStats: WDColumnStats?

    static let buttonWidth: CGFloat = 18

    static func buttonRect(in cellFrame: NSRect) -> NSRect {
        NSRect(x: cellFrame.maxX - buttonWidth - 3, y: cellFrame.minY, width: buttonWidth, height: cellFrame.height)
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        // Füllbereich rechts neben der letzten Spalte: nichts zeichnen
        if stringValue.isEmpty { return }
        if isColumnSelected {
            Theme.selectionFill.setFill()
            cellFrame.fill()
        }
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

/// Kopfzeilen-View: Klick auf den Pfeil öffnet Sortieren/Filtern,
/// Rechtsklick ein Kontextmenü, sonst Spaltenauswahl/Verschieben/Breite.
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
            // Doppelklick auf den Titel sortiert; am Spaltentrenner übernimmt
            // NSTableView (→ sizeToFitWidthOfColumn: optimale Breite).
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

/// Zeilennummern als vertikales Lineal der Scroll-View: bleibt beim
/// horizontalen Scrollen stehen; Klick markiert ganze Zeilen.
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
            // Leere Zeile am Ende: hier tippen legt eine neue Zeile an
            let label = controller?.isNewRow(row) == true ? "＋" : "\(row + 1)"
            (label as NSString).draw(with: r, options: .usesLineFragmentOrigin, attributes: attrs)
        }
    }

    private func row(at event: NSEvent) -> Int {
        guard let table else { return -1 }
        let p = table.convert(event.locationInWindow, from: nil)
        // visibleRect beginnt unter macOS 26 links vom Tisch (Clip-View liegt
        // unter dem Lineal) — x muss innerhalb der Tabelle liegen.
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

    /// Rechtsklick auf eine Zeilennummer: Zeilen-Kontextmenü.
    override func menu(for event: NSEvent) -> NSMenu? {
        let r = row(at: event)
        guard r >= 0, let controller else { return nil }
        window?.makeFirstResponder(table)
        return controller.rowContextMenu(at: r)
    }
}
