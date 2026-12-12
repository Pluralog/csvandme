import Foundation

/// Separator for splitting a column.
public enum SplitSeparator: Equatable, Sendable {
    case text(String)
    case regex(String)
    /// one or more spaces/tabs
    case whitespace
}

/// Splits cell values into parts (for “Split Column”).
public struct ColumnSplitter: @unchecked Sendable {
    public let separator: SplitSeparator
    /// At most this many parts; the rest stays in the last one (nil = any).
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
    /// Joins values (without surrounding spaces, otherwise doubles appear); `skipEmpty` omits empty
    /// ones (no double separators).
    public static func join(_ values: [String], separator: String, skipEmpty: Bool = true) -> String {
        let t = values.map { $0.trimmingCharacters(in: .whitespaces) }
        return (skipEmpty ? t.filter { !$0.isEmpty } : t).joined(separator: separator)
    }
}

/// Spreadsheet-style column names: 0 → “A”, 25 → “Z”, 26 → “AA”. Titles for new, empty
/// documents and for columns created by pasting past the last column.
public enum ColumnLetters {
    public static func name(_ index: Int) -> String {
        var n = max(0, index) + 1
        var s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(UInt8(65 + r))) + s
            n = (n - 1) / 26
        }
        return s
    }
}
