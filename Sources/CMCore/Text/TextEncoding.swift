import Foundation

/// Zeichensätze, die das Import-Panel anbietet. Intern arbeitet CMCore immer
/// auf UTF-8 — alles andere wird beim Laden einmal umkodiert.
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
        case .utf8: "Unicode (UTF-8)"
        case .utf16LE: "Unicode (UTF-16 LE)"
        case .utf16BE: "Unicode (UTF-16 BE)"
        case .windows1252: "Westeuropäisch (Windows-1252)"
        case .isoLatin1: "Westeuropäisch (ISO-8859-1)"
        case .isoLatin9: "Westeuropäisch (ISO-8859-15)"
        case .macRoman: "Westeuropäisch (Mac Roman)"
        case .dos850: "Westeuropäisch (DOS 850)"
        }
    }

    /// Kurzform für die Statusleiste.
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

    /// Byte Order Mark, die beim Schreiben vorangestellt wird (falls gewünscht).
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
