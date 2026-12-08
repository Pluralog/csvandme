import Foundation

/// Trenner zum Teilen einer Spalte.
public enum SplitSeparator: Equatable, Sendable {
    case text(String)
    case regex(String)
    /// Ein oder mehrere Leerzeichen/Tabs.
    case whitespace
}

/// Teilt Zellwerte in Teile (für „Spalte teilen“).
public struct ColumnSplitter: @unchecked Sendable {
    public let separator: SplitSeparator
    /// Höchstens so viele Teile; der Rest bleibt im letzten (nil = beliebig).
    public let maxParts: Int?
    public let trim: Bool
    private let regex: NSRegularExpression?

    public init(_ separator: SplitSeparator, maxParts: Int? = nil, trim: Bool = true) throws {
        self.separator = separator
        self.maxParts = maxParts.map { max(1, $0) }
        self.trim = trim
        switch separator {
        case .regex(let p):
            do { regex = try NSRegularExpression(pattern: p) } catch {
                throw TextMatcherError.invalidRegex((error as NSError).localizedFailureReason ?? p)
            }
        case .whitespace:
            regex = try NSRegularExpression(pattern: "\\s+")
        case .text:
            regex = nil
        }
    }

    public func split(_ s: String) -> [String] {
        guard !s.isEmpty else { return [] }
        let limit = maxParts ?? .max
        var parts: [String] = []
        let source = separator == .whitespace ? s.trimmingCharacters(in: .whitespaces) : s
        if let regex {
            var last = source.startIndex
            for m in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                guard parts.count < limit - 1, let r = Range(m.range, in: source), !r.isEmpty else { continue }
                parts.append(String(source[last..<r.lowerBound]))
                last = r.upperBound
            }
            parts.append(String(source[last...]))
        } else if case .text(let sep) = separator, !sep.isEmpty {
            var rest = source[...]
            while parts.count < limit - 1, let r = rest.range(of: sep) {
                parts.append(String(rest[..<r.lowerBound]))
                rest = rest[r.upperBound...]
            }
            parts.append(String(rest))
        } else {
            parts = [source]
        }
        return trim ? parts.map { $0.trimmingCharacters(in: .whitespaces) } : parts
    }
}

public enum ColumnMerge {
    /// Verbindet Werte (ohne Leerzeichen am Rand, sonst entstehen doppelte);
    /// `skipEmpty` lässt leere weg (keine doppelten Trenner).
    public static func join(_ values: [String], separator: String, skipEmpty: Bool = true) -> String {
        let t = values.map { $0.trimmingCharacters(in: .whitespaces) }
        return (skipEmpty ? t.filter { !$0.isEmpty } : t).joined(separator: separator)
    }
}
