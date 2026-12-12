import Foundation

/// Character sets offered by the import panel. Internally CMCore always works on UTF-8 — everything
/// else is transcoded once when loading.
public enum TextEncoding: String, CaseIterable, Codable, Sendable {
    case utf8
    case utf16LE
    case utf16BE
    case windows1252
    case isoLatin1
    case isoLatin9
    case macRoman
    case dos850

    public var displayName: String {
        switch self {
        case .utf8: String(localized: "Unicode (UTF-8)")
        case .utf16LE: String(localized: "Unicode (UTF-16 LE)")
        case .utf16BE: String(localized: "Unicode (UTF-16 BE)")
        case .windows1252: String(localized: "Western European (Windows-1252)")
        case .isoLatin1: String(localized: "Western European (ISO-8859-1)")
        case .isoLatin9: String(localized: "Western European (ISO-8859-15)")
        case .macRoman: String(localized: "Western European (Mac Roman)")
        case .dos850: String(localized: "Western European (DOS 850)")
        }
    }

    /// Short form for the status bar.
    public var shortName: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16LE, .utf16BE: "UTF-16"
        case .windows1252: "Windows-1252"
        case .isoLatin1: "ISO-8859-1"
        case .isoLatin9: "ISO-8859-15"
        case .macRoman: "Mac Roman"
        case .dos850: "DOS 850"
        }
    }

    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LE: .utf16LittleEndian
        case .utf16BE: .utf16BigEndian
        case .windows1252: .windowsCP1252
        case .isoLatin1: .isoLatin1
        case .isoLatin9:
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.isoLatin9.rawValue)))
        case .macRoman: .macOSRoman
        case .dos850:
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.dosLatin1.rawValue)))
        }
    }

    public var isUTF16: Bool { self == .utf16LE || self == .utf16BE }

    /// Byte order mark written in front when saving (if wanted).
    public var bom: [UInt8] {
        switch self {
        case .utf8: [0xEF, 0xBB, 0xBF]
        case .utf16LE: [0xFF, 0xFE]
        case .utf16BE: [0xFE, 0xFF]
        default: []
        }
    }

    public var supportsBOM: Bool { !bom.isEmpty }
}
