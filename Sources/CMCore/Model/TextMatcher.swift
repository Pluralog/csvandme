import Foundation

/// Suchauftrag für Suchen/Ersetzen und die Trefferzeilen-Filterung.
public struct SearchSpec: Equatable, Sendable {
    public var text: String
    public var regex = false
    public var caseSensitive = false
    /// Auf diese Quellspalten beschränken (nil = alle sichtbaren).
    public var columns: Set<Int>? = nil

    public init(text: String, regex: Bool = false, caseSensitive: Bool = false, columns: Set<Int>? = nil) {
        self.text = text
        self.regex = regex
        self.caseSensitive = caseSensitive
        self.columns = columns
    }
}

public enum TextMatcherError: Error, LocalizedError {
    case invalidRegex(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRegex(let m): "Ungültiger regulärer Ausdruck: \(m)"
        }
    }
}

/// Vorkompilierter Suchbegriff. Ohne Regex: Teilstring, bei „Groß/Klein
/// ignorieren“ auch akzentunabhängig (ä findet a). Mit Regex: NSRegularExpression,
/// Ersetzungen dürfen $1 … $9 verwenden.
public struct TextMatcher: @unchecked Sendable {
    public let spec: SearchSpec
    private let regex: NSRegularExpression?
    private let options: String.CompareOptions

    public init(_ spec: SearchSpec) throws {
        self.spec = spec
        if spec.regex {
            do {
                regex = try NSRegularExpression(pattern: spec.text, options: spec.caseSensitive ? [] : [.caseInsensitive])
            } catch {
                throw TextMatcherError.invalidRegex((error as NSError).localizedFailureReason ?? spec.text)
            }
        } else {
            regex = nil
        }
        options = spec.caseSensitive ? [] : [.caseInsensitive, .diacriticInsensitive]
    }

    public func matches(_ s: String) -> Bool {
        if s.isEmpty { return spec.regex && spec.text.isEmpty }
        if let regex {
            return regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        return s.range(of: spec.text, options: options) != nil
    }

    /// Anzahl der Vorkommen im Zellwert.
    public func count(in s: String) -> Int {
        if s.isEmpty { return 0 }
        if let regex {
            return regex.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
        }
        guard !spec.text.isEmpty else { return 0 }
        var n = 0
        var range = s.startIndex..<s.endIndex
        while let r = s.range(of: spec.text, options: options, range: range) {
            n += 1
            range = r.upperBound..<s.endIndex
            if r.isEmpty { break }
        }
        return n
    }

    /// Ersetzt alle Vorkommen im Zellwert; nil, wenn nichts passt.
    public func replace(_ s: String, with template: String) -> String? {
        if let regex {
            let range = NSRange(s.startIndex..., in: s)
            guard regex.firstMatch(in: s, range: range) != nil else { return nil }
            return regex.stringByReplacingMatches(in: s, range: range, withTemplate: template)
        }
        guard !spec.text.isEmpty, s.range(of: spec.text, options: options) != nil else { return nil }
        return s.replacingOccurrences(of: spec.text, with: template, options: options)
    }
}
