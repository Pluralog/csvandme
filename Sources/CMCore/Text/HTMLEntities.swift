import Foundation

/// Named HTML character references: the full Latin-1 set of HTML 4 (U+00A0–U+00FF, so accented
/// letters of every Western European language) plus common typography. Used by GREL `unescape`
/// and the HTML table reader of “New from Clipboard”.
public enum HTMLEntities {
    public static let named: [String: String] = {
        var map: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "euro": "€", "trade": "™", "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•",
            "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "sbquo": "‚",
            "lsaquo": "‹", "rsaquo": "›", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š",
            "Yuml": "Ÿ", "thinsp": "\u{2009}", "ensp": "\u{2002}", "emsp": "\u{2003}", "zwnj": "\u{200C}",
            "zwj": "\u{200D}", "dagger": "†", "Dagger": "‡", "permil": "‰",
        ]
        // HTML 4 names of U+00A0 … U+00FF in code point order
        let latin1 = """
            nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr \
            deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest \
            Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml \
            ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig \
            agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml \
            eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
            """.split(separator: " ")
        for (i, name) in latin1.enumerated() {
            map[String(name)] = String(Character(Unicode.Scalar(0xA0 + UInt32(i))!))
        }
        return map
    }()
}
