import AppKit
import SwiftUI

/// Pluralog-Farben (wie tada/markdeck); sonst Systemfarben für Hell/Dunkel.
enum Theme {
    static let accent = NSColor(hex: 0xD14D49)
    static let accentSwiftUI = Color(nsColor: accent)
    static let selectionFill = accent.withAlphaComponent(0.16)
    static let editedMarker = accent.withAlphaComponent(0.85)
    /// Zelle unterscheidet sich von der verglichenen Datei.
    static let diffFill = NSColor.systemBlue.withAlphaComponent(0.18)
    static let rulerBackground = NSColor.windowBackgroundColor
    static let rulerText = NSColor.secondaryLabelColor
    /// Dezente Gitterlinien, hell/dunkel.
    static let gridLine = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.09)
    }

    static var gridFontSize: CGFloat {
        let v = UserDefaults.standard.double(forKey: "gridFontSize")
        return v > 0 ? v : 12
    }

    static var gridFont: NSFont { .monospacedDigitSystemFont(ofSize: gridFontSize, weight: .regular) }
    static var rowHeight: CGFloat { ceil(gridFontSize * 1.75) }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}
