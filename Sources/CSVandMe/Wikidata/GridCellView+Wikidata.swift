import AppKit
import CMCore

// Wikidata rendering of the grid cell — CSVandMe+ only (the folder is not compiled otherwise).
extension GridCellView {

    /// Height of an extra line (candidates below each other).
    static var inlineLineHeight: CGFloat { ceil(Theme.gridFontSize * 1.5) }

    /// First line: ● Label Q64 · Label Q1055 · +2 — dot in status color, QIDs as links. With open
    /// candidates (and a tall row) below it one line per candidate ✓ ✓✓ label (score), finally “New
    /// item” and “Search…” — as in OpenRefine.
    func drawWikidata(_ c: WDCell) {
        let font = Theme.gridFont
        let small = NSFont.systemFont(ofSize: max(9, Theme.gridFontSize - 1.5))
        let idFont = NSFont.monospacedDigitSystemFont(ofSize: max(9, Theme.gridFontSize - 2), weight: .regular)
        let h = ceil(font.ascender - font.descender)
        let firstLine = min(bounds.height, Theme.rowHeight)
        let y = (firstLine - h) / 2
        var x: CGFloat = 5
        var hot: [(NSRect, WDCellAction)] = []
        var tips: [(NSRect, String)] = []
        if let t = wdCellTip, !t.isEmpty { tips.append((NSRect(x: 0, y: 0, width: bounds.width, height: firstLine), t)) }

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

        // candidates below each other; without a match only the line “New item · Search…”
        let inline = showsInlineCandidates && ((c.status == .candidates && !c.candidates.isEmpty) || c.status == .none)
        var items: [(WDValue, Bool)] = c.values.map { ($0, false) }
        if c.status == .candidates, let best = c.candidates.first, items.isEmpty, !inline { items = [(best, true)] }

        if items.isEmpty {
            let t = c.query ?? ""
            _ = draw(t.isEmpty ? c.status.title : t, italic)
            if c.status == .pending { _ = draw(String(localized: "  not queried"), [.font: idFont, .foregroundColor: NSColor.systemOrange]) }
            if c.status == .new { _ = draw(String(localized: "  new"), [.font: idFont, .foregroundColor: NSColor.systemBlue]) }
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
            func button(_ title: String, _ action: WDCellAction, tip: String) {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(8, Theme.gridFontSize - 2.5), weight: .bold),
                                                        .foregroundColor: Theme.accent]
                let size = (title as NSString).size(withAttributes: a)
                let r = NSRect(x: x, y: lineTop + (lh - 14) / 2, width: max(16, size.width + 6), height: 14)
                Theme.accent.withAlphaComponent(0.12).setFill()
                NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
                (title as NSString).draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: a)
                hot.append((r.insetBy(dx: -1, dy: -1), action))
                tips.append((NSRect(x: x, y: lineTop, width: r.maxX + 3 - x, height: lh), tip))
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
                button("✓", .match(i, all: false), tip: String(localized: "Confirm this candidate for this cell"))
                button("✓✓", .match(i, all: true), tip: String(localized: "Confirm this candidate for all identical cells in the column"))
                x += 2
                // the description is only in the tooltip — inline it covered the neighbouring columns
                let textStart = x
                let r = text(cand.label ?? cand.id ?? "", smallLink)
                if let id = cand.id { hot.append((r.insetBy(dx: -1, dy: -1), .open(id))) }
                if let s = cand.score { _ = text("  (\(Int(s)))", smallWeak) }
                tips.append((NSRect(x: textStart, y: lineTop, width: max(0, bounds.width - textStart), height: lh), Self.candidateTip(cand)))
                lineTop += lh
            }
            if lineTop + lh <= bounds.height + 0.5 {
                x = 17
                button("✓", .newItem(all: false), tip: String(localized: "New item for this cell"))
                button("✓✓", .newItem(all: true), tip: String(localized: "New item for all identical cells in the column"))
                x += 2
                _ = text(String(localized: "New item"), smallWeak)
                if c.candidates.count > Self.maxInlineCandidates {
                    _ = text("   ", smallWeak)
                    let r = text(String(localized: "All \(c.candidates.count) …"), smallLink)
                    hot.append((r, .search))
                }
                _ = text("   ", smallWeak)
                let r = text(String(localized: "Search…"), smallLink)
                hot.append((r, .search))
            }
        }
        hotRects = hot
        tipRegions = tips
    }

    /// Tooltip of a candidate line: label and QID, description, score.
    static func candidateTip(_ c: WDValue) -> String {
        var lines = [[c.label, c.id.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")]
        if let d = c.desc, !d.isEmpty { lines.append(d) }
        if let s = c.score { lines.append(String(localized: "Score \(Int(s))")) }
        return lines.joined(separator: "\n")
    }

    /// Re-registers the tooltip areas. A tooltip set on the whole view (comparison or schema
    /// mark) takes precedence; then no areas are registered.
    func updateToolTipRegions() {
        for t in tipTags { removeToolTip(t) }
        tipTags = []
        guard toolTip == nil else { return }
        for r in tipRegions where r.rect.width > 0 && r.rect.height > 0 {
            tipTags.append(addToolTip(r.rect, owner: self, userData: nil))
        }
    }

    static let maxInlineCandidates = 5

    /// Width a Wikidata cell needs untruncated — the same layout as `drawWikidata` (dot, label,
    /// QID, separator); with candidates also the lines below (without description).
    static func wikidataFitWidth(_ c: WDCell) -> CGFloat {
        let font = Theme.gridFont
        let small = NSFont.systemFont(ofSize: max(9, Theme.gridFontSize - 1.5))
        let idFont = NSFont.monospacedDigitSystemFont(ofSize: max(9, Theme.gridFontSize - 2), weight: .regular)
        let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        func w(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }

        func firstLine(inline: Bool) -> CGFloat {
            var x: CGFloat = 5 + 7 + 5
            var items: [(WDValue, Bool)] = c.values.map { ($0, false) }
            if c.status == .candidates, let best = c.candidates.first, items.isEmpty, !inline { items = [(best, true)] }
            if items.isEmpty {
                let t = c.query ?? ""
                x += w(t.isEmpty ? c.status.title : t, italic)
                if c.status == .pending { x += w(String(localized: "  not queried"), idFont) }
                if c.status == .new { x += w(String(localized: "  new"), idFont) }
            } else {
                for (i, (v, tentative)) in items.enumerated() {
                    if i > 0 { x += w(" · ", font) }
                    let label = v.id != nil ? (v.label ?? "") : v.displayText
                    if !label.isEmpty { x += w(label, font) }
                    if let id = v.id { x += (label.isEmpty ? 0 : 4) + w(id, idFont) }
                    if tentative {
                        x += w(" ?", font)
                        if c.candidates.count > 1 { x += w("  +\(c.candidates.count - 1)", idFont) }
                    }
                }
                if c.more { x += w(" …", font) }
                if c.status == .candidates && !c.values.isEmpty { x += w(" ?", font) }
            }
            return x
        }

        // candidate lines: two buttons (≈ 16 + 3 and 22 + 3) from x = 17, then label (score)
        var width = max(firstLine(inline: false), inlineExtraLines(c) > 0 ? firstLine(inline: true) : 0)
        if inlineExtraLines(c) > 0 {
            for cand in c.candidates.prefix(maxInlineCandidates) {
                var x: CGFloat = 17 + 19 + 25 + 2 + w(cand.label ?? cand.id ?? "", small)
                if let s = cand.score { x += w("  (\(Int(s)))", small) }
                width = max(width, x)
            }
        }
        return ceil(width) + 4 + 14
    }

    /// Additional lines a cell with candidates below each other needs.
    static func inlineExtraLines(_ c: WDCell) -> Int {
        guard c.status == .candidates, !c.candidates.isEmpty else { return 0 }
        return min(c.candidates.count, maxInlineCandidates) + 1
    }

    /// Clickable spot under the point (view coordinates).
    func action(at p: NSPoint) -> WDCellAction? {
        hotRects.first { $0.rect.contains(p) }?.action
    }
}

/// Click in a Wikidata cell.
enum WDCellAction: Equatable {
    case open(String)
    case match(Int, all: Bool)
    case newItem(all: Bool)
    case search
}

extension GridCellView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        tipRegions.first { $0.rect.contains(point) }?.tip ?? ""
    }
}
