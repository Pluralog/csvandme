import AppKit
import SwiftUI

/// Grid colors and fonts. Defaults are the Pluralog look; everything can be changed under
/// Settings → Appearance. Values are cached and refreshed by `reload()` (called on
/// `UserDefaults.didChangeNotification`) — cells read them on every draw.
enum Theme {
    // MARK: Defaults

    static let pluralogAccent = NSColor(hex: 0xD14D49)
    static let defaultSelectionOpacity = 16.0  // percent
    static let defaultCursorWidth = 2.0
    static let defaultRowHeightFactor = 1.75
    static let defaultDiffColor = NSColor.systemBlue

    /// Keys in UserDefaults (also used by `SettingsView` via @AppStorage).
    enum Key {
        static let accent = "appearanceAccent"            // "" Pluralog, "system", or "#RRGGBB"
        static let selectionOpacity = "appearanceSelectionOpacity"
        static let cursorWidth = "appearanceCursorWidth"
        static let gridLines = "appearanceGridLines"      // GridLines.rawValue
        static let zebra = "appearanceZebra"
        static let diffColor = "appearanceDiffColor"      // "" default or "#RRGGBB"
        static let fontStyle = "appearanceFontStyle"      // FontStyle.rawValue
        static let rowHeightFactor = "appearanceRowHeight"
        static let fontSize = "gridFontSize"

        static let all = [accent, selectionOpacity, cursorWidth, gridLines, zebra, diffColor, fontStyle,
                          rowHeightFactor, fontSize]
    }

    enum GridLines: String, CaseIterable {
        case both, horizontal, vertical, none

        var mask: NSTableView.GridLineStyle {
            switch self {
            case .both: [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
            case .horizontal: [.solidHorizontalGridLineMask]
            case .vertical: [.solidVerticalGridLineMask]
            case .none: []
            }
        }
    }

    enum FontStyle: String, CaseIterable {
        /// System font with equal-width digits (numbers line up) — the default.
        case digits
        case system
        case monospaced
    }

    static var defaults: [String: Any] {
        [Key.accent: "", Key.selectionOpacity: defaultSelectionOpacity, Key.cursorWidth: defaultCursorWidth,
         Key.gridLines: GridLines.both.rawValue, Key.zebra: true, Key.diffColor: "",
         Key.fontStyle: FontStyle.digits.rawValue, Key.rowHeightFactor: defaultRowHeightFactor, Key.fontSize: 12.0]
    }

    // MARK: Current values

    private(set) static var accent = pluralogAccent
    static var accentSwiftUI: Color { Color(nsColor: accent) }
    private(set) static var selectionFill = pluralogAccent.withAlphaComponent(0.16)
    private(set) static var editedMarker = pluralogAccent.withAlphaComponent(0.85)
    /// Border of the active cell.
    private(set) static var cursorColor = pluralogAccent
    private(set) static var cursorWidth: CGFloat = 2
    /// Cell differs from the compared file.
    private(set) static var diffFill = defaultDiffColor.withAlphaComponent(0.18)
    private(set) static var gridLines = GridLines.both
    private(set) static var zebra = true
    private(set) static var gridFontSize: CGFloat = 12
    private(set) static var gridFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private(set) static var rowHeight: CGFloat = 21

    static let rulerBackground = NSColor.windowBackgroundColor
    static let rulerText = NSColor.secondaryLabelColor
    /// Subtle grid lines, light/dark.
    static let gridLine = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.09)
    }

    /// Posted after `reload()` found a visible change.
    static let didChange = Notification.Name("CSVandMeThemeDidChange")

    /// Everything that requires relayout (row height, fonts) or redraw — for change detection.
    private(set) static var signature = ""

    /// Re-reads the settings; returns true if anything visible changed.
    @discardableResult
    static func reload(_ ud: UserDefaults = .standard) -> Bool {
        let accentSetting = ud.string(forKey: Key.accent) ?? ""
        let a: NSColor = switch accentSetting {
        case "": pluralogAccent
        case "system": .controlAccentColor
        default: NSColor(hexString: accentSetting) ?? pluralogAccent
        }
        let opacity = clamp(ud.object(forKey: Key.selectionOpacity) as? Double ?? defaultSelectionOpacity, 4, 50)
        let width = clamp(ud.object(forKey: Key.cursorWidth) as? Double ?? defaultCursorWidth, 0, 4)
        let lines = ud.string(forKey: Key.gridLines).flatMap(GridLines.init(rawValue:)) ?? .both
        let zebraOn = ud.object(forKey: Key.zebra) as? Bool ?? true
        let diff = (ud.string(forKey: Key.diffColor)).flatMap(NSColor.init(hexString:)) ?? defaultDiffColor
        let style = ud.string(forKey: Key.fontStyle).flatMap(FontStyle.init(rawValue:)) ?? .digits
        let size = clamp(ud.double(forKey: Key.fontSize) > 0 ? ud.double(forKey: Key.fontSize) : 12, 9, 24)
        let factor = clamp(ud.object(forKey: Key.rowHeightFactor) as? Double ?? defaultRowHeightFactor, 1.3, 2.5)

        let sig = [accentSetting, "\(opacity)", "\(width)", lines.rawValue, "\(zebraOn)",
                   ud.string(forKey: Key.diffColor) ?? "", style.rawValue, "\(size)", "\(factor)"].joined(separator: "|")
        guard sig != signature else { return false }
        signature = sig

        accent = a
        selectionFill = a.withAlphaComponent(opacity / 100)
        editedMarker = a.withAlphaComponent(0.85)
        cursorColor = a
        cursorWidth = width
        diffFill = diff.withAlphaComponent(0.18)
        gridLines = lines
        zebra = zebraOn
        gridFontSize = size
        gridFont = switch style {
        case .digits: .monospacedDigitSystemFont(ofSize: size, weight: .regular)
        case .system: .systemFont(ofSize: size)
        case .monospaced: .monospacedSystemFont(ofSize: size, weight: .regular)
        }
        rowHeight = ceil(size * factor)
        return true
    }

    /// Back to the Pluralog defaults (font size included).
    static func resetToDefaults(_ ud: UserDefaults = .standard) {
        for k in Key.all { ud.removeObject(forKey: k) }
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }

    /// “#RRGGBB” (the “#” is optional).
    convenience init?(hexString: String) {
        var s = Substring(hexString.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("#") { s = s.dropFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    /// “#RRGGBB” in sRGB.
    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        func b(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}
