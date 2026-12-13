import Foundation

/// Repairs of damaged text (Data → Repair, GREL `fixMojibake()` / `cleanInvisible()`).
public enum TextRepair {
    /// UTF-8 that was read as Windows-1252/Latin-1 and saved again: “GrÃ¶ÃŸe” → “Größe”. Applied
    /// up to twice (double damage); text without the typical sequences comes back unchanged, and a
    /// result that isn't valid UTF-8 is discarded.
    public static func fixMojibake(_ s: String) -> String {
        var current = s
        for _ in 0..<2 {
            guard looksBroken(current), let fixed = reinterpret(current), fixed != current else { break }
            current = fixed
        }
        return current
    }

    /// Typical lead characters of double-decoded UTF-8: Ã Â Å Ä Æ Ð Ñ Ø â Ã followed by a
    /// character from the Windows-1252 upper half.
    static func looksBroken(_ s: String) -> Bool {
        let leads: Set<Unicode.Scalar> = ["\u{C2}", "\u{C3}", "\u{C5}", "\u{C4}", "\u{C6}", "\u{D0}", "\u{D1}", "\u{E2}", "\u{EF}"]
        let scalars = Array(s.unicodeScalars)
        for i in 0..<max(0, scalars.count - 1) where leads.contains(scalars[i]) {
            let next = scalars[i + 1].value
            if (0x80...0xBF).contains(next) || cp1252Upper.keys.contains(scalars[i + 1]) { return true }
        }
        return false
    }

    /// Windows-1252 characters in 0x80…0x9F (where Latin-1 has control characters).
    static let cp1252Upper: [Unicode.Scalar: UInt8] = [
        "€": 0x80, "‚": 0x82, "ƒ": 0x83, "„": 0x84, "…": 0x85, "†": 0x86, "‡": 0x87, "ˆ": 0x88, "‰": 0x89,
        "Š": 0x8A, "‹": 0x8B, "Œ": 0x8C, "Ž": 0x8E, "‘": 0x91, "’": 0x92, "“": 0x93, "”": 0x94, "•": 0x95,
        "–": 0x96, "—": 0x97, "˜": 0x98, "™": 0x99, "š": 0x9A, "›": 0x9B, "œ": 0x9C, "ž": 0x9E, "Ÿ": 0x9F,
    ]

    /// Characters back to Windows-1252 bytes, those decoded as UTF-8.
    static func reinterpret(_ s: String) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(s.unicodeScalars.count)
        for u in s.unicodeScalars {
            if u.value < 0x100 { bytes.append(UInt8(u.value)) }
            else if let b = cp1252Upper[u] { bytes.append(b) }
            else { return nil } // a character that can't come from the damage
        }
        return String(validatingUTF8: bytes.map { CChar(bitPattern: $0) } + [0])
    }

    /// Invisible characters that disturb comparisons: zero-width space/joiners, soft hyphen, BOM,
    /// word joiner, directional marks; NBSP and other special spaces become a normal space.
    public static func cleanInvisible(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        var changed = false
        for u in s.unicodeScalars {
            switch u.value {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
                changed = true
            case 0x00A0, 0x2007, 0x202F, 0x2000...0x200A, 0x3000:
                out.append(" ")
                changed = true
            default:
                out.append(u)
            }
        }
        return changed ? String(out) : s
    }

    /// Visible stand-ins for the display (View → Show Invisible Characters): · for special spaces,
    /// ¬ for removable ones, ⏎ for line breaks, → for tabs.
    public static func visualized(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { $0.value >= 0x80 || $0 == "\t" || $0 == "\n" || $0 == "\r" }) else { return s }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0x00A0, 0x2007, 0x202F, 0x2000...0x200A, 0x3000: out.append("·")
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: out.append("¬")
            case 0x09: out.append("→")
            case 0x0A: out.append("⏎")
            case 0x0D: break
            default: out.append(u)
            }
        }
        return String(out)
    }
}

/// Rows with more fields than the header (an unquoted separator inside a value): the surplus
/// fields are merged back into one column.
public enum StructureRepair {
    /// For every row with `n > expected` fields: fields `column … column + (n - expected)` joined
    /// with `separator` into `column`, the following ones shifted left, the surplus cleared.
    /// Returns cell changes (source row, source column, new value).
    public static func mergeExtraFields(_ source: SourceTable, rows: [Int32], expected: Int, column: Int,
                                        separator: String) -> [(row: Int, col: Int, value: String?)] {
        var changes: [(row: Int, col: Int, value: String?)] = []
        guard expected > 0, column >= 0, column < expected else { return changes }
        for r in rows {
            let f = source.row(Int(r))
            let extra = f.count - expected
            guard extra > 0 else { continue }
            var fixed = Array(f[..<column])
            fixed.append(f[column...(column + extra)].joined(separator: separator))
            fixed += f[(column + extra + 1)...]
            for (c, v) in fixed.enumerated() where v != f[c] { changes.append((Int(r), c, v)) }
            for c in expected..<f.count where !f[c].isEmpty { changes.append((Int(r), c, "")) }
        }
        return changes
    }
}
