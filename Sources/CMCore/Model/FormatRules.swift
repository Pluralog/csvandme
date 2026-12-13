import Foundation

/// Conditional formatting (View → Conditional Formatting): cells — or whole rows — get a fill color
/// when their value meets a condition. View-only: rules belong to the window, not to the file.
public struct FormatRule: Codable, Equatable, Identifiable, Sendable {
    public enum Condition: String, Codable, CaseIterable, Sendable {
        case always, empty, notEmpty, equals, notEquals, contains, beginsWith, endsWith
        case greater, less, between, matches, duplicate, unique, colorScale

        /// Needs a comparison value.
        public var needsValue: Bool {
            switch self {
            case .equals, .notEquals, .contains, .beginsWith, .endsWith, .greater, .less, .between, .matches: true
            default: false
            }
        }
        public var needsSecondValue: Bool { self == .between }
        public var isNumeric: Bool { self == .greater || self == .less || self == .between || self == .colorScale }
        /// Needs a pass over the whole column first (minimum/maximum, value counts).
        public var needsStats: Bool { self == .duplicate || self == .unique || self == .colorScale }
        public var isTextual: Bool {
            switch self {
            case .equals, .notEquals, .contains, .beginsWith, .endsWith, .duplicate, .unique: true
            default: false
            }
        }
    }

    public var id: UUID
    /// Source column; nil = every column (not with `wholeRow`).
    public var column: Int?
    public var condition: Condition
    public var value: String
    public var value2: String
    public var caseSensitive: Bool
    /// Fill color as `#RRGGBB`.
    public var color: String
    /// Color the whole row when the column's value matches.
    public var wholeRow: Bool
    public var enabled: Bool

    public init(id: UUID = UUID(), column: Int?, condition: Condition, value: String = "", value2: String = "",
                caseSensitive: Bool = false, color: String = "#F2C94C", wholeRow: Bool = false, enabled: Bool = true) {
        self.id = id
        self.column = column
        self.condition = condition
        self.value = value
        self.value2 = value2
        self.caseSensitive = caseSensitive
        self.color = color
        self.wholeRow = wholeRow
        self.enabled = enabled
    }

    /// Applies to cells of this source column (not counting whole-row rules).
    public func applies(toColumn sc: Int) -> Bool { !wholeRow && (column == nil || column == sc) }
}

/// Per-rule facts from a pass over the column: minimum/maximum (color scale) and the values that
/// occur more than once (duplicates/unique).
public struct FormatRuleStats: Sendable, Equatable {
    public var min: Double = .infinity
    public var max: Double = -.infinity
    public var repeated: Set<String> = []

    public init(min: Double = .infinity, max: Double = -.infinity, repeated: Set<String> = []) {
        self.min = min
        self.max = max
        self.repeated = repeated
    }

    /// One background pass per rule that needs it (all rows, also those hidden by filters).
    public static func compute(_ rules: [FormatRule], input: PipelineInput, cancel: CancelToken? = nil) -> [UUID: FormatRuleStats] {
        let reader = ValueReader(input)
        let numbers = NumberParser(dialect: input.dialect)
        var out: [UUID: FormatRuleStats] = [:]
        let n = input.rowCount
        let chunk = 32_768
        let chunks = Swift.max(1, (n + chunk - 1) / chunk)
        for rule in rules where rule.enabled && rule.condition.needsStats {
            guard let sc = rule.column else { continue }
            if rule.condition == .colorScale {
                var parts = [(Double, Double)](repeating: (.infinity, -.infinity), count: chunks)
                parts.withUnsafeMutableBufferPointer { buf in
                    let base = buf.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                        if cancel?.isCancelled == true { return }
                        var lo = Double.infinity, hi = -Double.infinity
                        for r in (ci * chunk)..<Swift.min(n, ci * chunk + chunk) where !input.deleted.contains(r) {
                            if let v = numbers.parse(reader.display(r, sc)) {
                                lo = Swift.min(lo, v)
                                hi = Swift.max(hi, v)
                            }
                        }
                        (base + ci).pointee = (lo, hi)
                    }
                }
                out[rule.id] = FormatRuleStats(min: parts.map(\.0).min() ?? .infinity, max: parts.map(\.1).max() ?? -.infinity)
            } else {
                var parts = [[String: Int]](repeating: [:], count: chunks)
                parts.withUnsafeMutableBufferPointer { buf in
                    let base = buf.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: chunks) { ci in
                        if cancel?.isCancelled == true { return }
                        var d: [String: Int] = [:]
                        for r in (ci * chunk)..<Swift.min(n, ci * chunk + chunk) where !input.deleted.contains(r) {
                            let v = reader.display(r, sc)
                            if !v.isEmpty { d[rule.caseSensitive ? v : v.lowercased(), default: 0] += 1 }
                        }
                        (base + ci).pointee = d
                    }
                }
                var all: [String: Int] = [:]
                for p in parts { all.merge(p, uniquingKeysWith: +) }
                out[rule.id] = FormatRuleStats(repeated: Set(all.filter { $0.value > 1 }.keys))
            }
            if cancel?.isCancelled == true { return [:] }
        }
        return out
    }
}

/// Evaluates rules while drawing. Built once per rule change; cheap per cell.
public struct FormatEvaluator {
    public struct Fill: Equatable {
        public let color: String
        /// 0…1 — color scales vary the strength, other rules use 1.
        public let strength: Double
    }

    private struct Prepared {
        let rule: FormatRule
        let needle: String
        let number: Double?
        let number2: Double?
        let regex: NSRegularExpression?
        let stats: FormatRuleStats?
    }

    private let cellRules: [Prepared]
    private let rowRules: [Prepared]
    private let numbers: NumberParser
    public var isEmpty: Bool { cellRules.isEmpty && rowRules.isEmpty }
    public var hasRowRules: Bool { !rowRules.isEmpty }

    public init(rules: [FormatRule], numbers: NumberParser, stats: [UUID: FormatRuleStats] = [:]) {
        self.numbers = numbers
        let fallback = NumberParser(localeIdentifier: "en_US")
        let prepared: [Prepared] = rules.filter(\.enabled).compactMap { r in
            if r.condition.needsStats && stats[r.id] == nil { return nil }
            if r.wholeRow && r.column == nil { return nil }
            let num: (String) -> Double? = { s in
                let t = s.trimmingCharacters(in: .whitespaces)
                return numbers.parse(t) ?? fallback.parse(t)
            }
            var regex: NSRegularExpression?
            if r.condition == .matches {
                regex = try? NSRegularExpression(pattern: r.value, options: r.caseSensitive ? [] : [.caseInsensitive])
                if regex == nil { return nil }
            }
            if r.condition.isNumeric && r.condition != .colorScale && num(r.value) == nil { return nil }
            if r.condition == .between && num(r.value2) == nil { return nil }
            return Prepared(rule: r, needle: r.caseSensitive ? r.value : r.value.lowercased(),
                            number: num(r.value), number2: num(r.value2), regex: regex, stats: stats[r.id])
        }
        cellRules = prepared.filter { !$0.rule.wholeRow }
        rowRules = prepared.filter(\.rule.wholeRow)
    }

    /// Fill for a cell: its own column's rules first, then whole-row rules (value of the rule's
    /// column in the same row via `rowValue`). The first matching rule wins.
    public func fill(column sc: Int, value: String, rowValue: (Int) -> String) -> Fill? {
        for p in cellRules where p.rule.column == nil || p.rule.column == sc {
            if let s = strength(p, value) { return Fill(color: p.rule.color, strength: s) }
        }
        for p in rowRules {
            guard let c = p.rule.column else { continue }
            let v = c == sc ? value : rowValue(c)
            if let s = strength(p, v) { return Fill(color: p.rule.color, strength: s) }
        }
        return nil
    }

    /// Whether one rule matches a value (tests, rule list preview).
    public func matches(_ rule: FormatRule, _ value: String) -> Bool {
        (cellRules + rowRules).first { $0.rule.id == rule.id }.flatMap { strength($0, value) } != nil
    }

    private func strength(_ p: Prepared, _ value: String) -> Double? {
        let r = p.rule
        switch r.condition {
        case .always: return 1
        case .empty: return value.isEmpty ? 1 : nil
        case .notEmpty: return value.isEmpty ? nil : 1
        case .greater, .less, .between:
            guard let v = numbers.parse(value), let a = p.number else { return nil }
            switch r.condition {
            case .greater: return v > a ? 1 : nil
            case .less: return v < a ? 1 : nil
            default:
                guard let b = p.number2 else { return nil }
                return v >= Swift.min(a, b) && v <= Swift.max(a, b) ? 1 : nil
            }
        case .colorScale:
            guard let v = numbers.parse(value), let st = p.stats, st.max >= st.min else { return nil }
            return st.max == st.min ? 1 : (v - st.min) / (st.max - st.min)
        case .matches:
            guard let re = p.regex else { return nil }
            return re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil ? 1 : nil
        case .duplicate, .unique:
            guard !value.isEmpty, let st = p.stats else { return nil }
            let key = r.caseSensitive ? value : value.lowercased()
            return st.repeated.contains(key) == (r.condition == .duplicate) ? 1 : nil
        case .equals, .notEquals, .contains, .beginsWith, .endsWith:
            let v = r.caseSensitive ? value : value.lowercased()
            let hit: Bool = switch r.condition {
            case .equals: v == p.needle
            case .notEquals: v != p.needle
            case .contains: !p.needle.isEmpty && v.contains(p.needle)
            case .beginsWith: v.hasPrefix(p.needle)
            default: v.hasSuffix(p.needle)
            }
            return hit ? 1 : nil
        }
    }
}
