import Foundation

/// A row filter that survives in a recipe: AutoFilter settings and search per column **title**, plus
/// an optional GREL expression. All parts are combined with AND.
public struct RowFilterSpec: Codable, Equatable, Sendable {
    public struct Column: Codable, Equatable, Sendable {
        public var column: String
        /// Hidden values (value list).
        public var excluded: [String]?
        /// Only these values (after “None” + ticks).
        public var included: [String]?
        public var condition: Condition?

        public init(column: String, filter: ColumnFilter) {
            self.column = column
            excluded = filter.excluded.isEmpty ? nil : filter.excluded.sorted()
            included = filter.included.map { $0.sorted() }
            condition = Condition(filter.condition)
        }

        public var filter: ColumnFilter {
            ColumnFilter(excluded: Set(excluded ?? []), included: included.map(Set.init),
                         condition: condition?.filterCondition ?? .none)
        }
    }

    /// `FilterCondition` as JSON: `{"kind": "contains", "text": "x"}` / `{"kind": "greater", "number": 3}`.
    public struct Condition: Codable, Equatable, Sendable {
        public var kind: String
        public var text: String?
        public var number: Double?

        init?(_ c: FilterCondition) {
            switch c {
            case .none: return nil
            case .contains(let s): (kind, text) = ("contains", s)
            case .notContains(let s): (kind, text) = ("notContains", s)
            case .equals(let s): (kind, text) = ("equals", s)
            case .beginsWith(let s): (kind, text) = ("beginsWith", s)
            case .endsWith(let s): (kind, text) = ("endsWith", s)
            case .regex(let s): (kind, text) = ("regex", s)
            case .greater(let d): (kind, number) = ("greater", d)
            case .greaterOrEqual(let d): (kind, number) = ("greaterOrEqual", d)
            case .less(let d): (kind, number) = ("less", d)
            case .lessOrEqual(let d): (kind, number) = ("lessOrEqual", d)
            case .empty: kind = "empty"
            case .notEmpty: kind = "notEmpty"
            }
        }

        var filterCondition: FilterCondition {
            let t = text ?? "", n = number ?? 0
            switch kind {
            case "contains": return .contains(t)
            case "notContains": return .notContains(t)
            case "equals": return .equals(t)
            case "beginsWith": return .beginsWith(t)
            case "endsWith": return .endsWith(t)
            case "regex": return .regex(t)
            case "greater": return .greater(n)
            case "greaterOrEqual": return .greaterOrEqual(n)
            case "less": return .less(n)
            case "lessOrEqual": return .lessOrEqual(n)
            case "empty": return .empty
            case "notEmpty": return .notEmpty
            default: return .none
            }
        }
    }

    public struct Search: Codable, Equatable, Sendable {
        public var text: String
        public var regex: Bool
        public var caseSensitive: Bool
        /// nil = all columns
        public var columns: [String]?

        public init(text: String, regex: Bool = false, caseSensitive: Bool = false, columns: [String]? = nil) {
            self.text = text
            self.regex = regex
            self.caseSensitive = caseSensitive
            self.columns = columns
        }
    }

    public var filters: [Column]
    public var search: Search?
    public var expression: String?
    /// Columns the expression uses (`[Title]` is only a column reference if the title exists —
    /// otherwise it would silently become a list; recorded so a missing column is reported).
    public var expressionColumns: [String]?

    public init(filters: [Column] = [], search: Search? = nil, expression: String? = nil, expressionColumns: [String]? = nil) {
        self.filters = filters
        self.search = search
        self.expression = expression
        self.expressionColumns = expressionColumns
    }

    public var isEmpty: Bool { filters.isEmpty && search == nil && (expression ?? "").isEmpty }

    /// Columns the filter refers to (GREL expression: only `cells["…"]` references are known
    /// without parsing against the table).
    public var columns: [String] {
        filters.map(\.column) + (search?.columns ?? []) + (expressionColumns ?? [])
    }

    public var summary: String {
        var parts: [String] = []
        for f in filters {
            parts.append(String(localized: "“\(f.column)” is filtered"))
        }
        if let s = search { parts.append(String(localized: "contains “\(s.text)”")) }
        if let e = expression, !e.isEmpty { parts.append(e.count > 50 ? String(e.prefix(50)) + "…" : e) }
        return parts.isEmpty ? String(localized: "all rows") : parts.joined(separator: String(localized: " and "))
    }
}

extension RowFilterSpec {
    /// The current view filters of a model (nil = no filter, i.e. all rows). Returns nil as well if
    /// a filter can't be expressed (a row subset from profile/compare): `repeatable` is false then.
    public static func current(of model: TableModel) -> (spec: RowFilterSpec?, repeatable: Bool) {
        if model.rowSubset != nil || model.wdFacets.contains(where: { $0.value.isActive }) { return (nil, false) }
        var spec = RowFilterSpec()
        for c in model.columnOrder {
            guard let f = model.filters[c], f.isActive, model.columns.contains(c) else { continue }
            spec.filters.append(Column(column: model.title(forSource: c), filter: f))
        }
        if let s = model.search, !s.text.isEmpty {
            spec.search = Search(text: s.text, regex: s.regex, caseSensitive: s.caseSensitive,
                                 columns: s.columns.map { cols in model.columnOrder.filter(cols.contains).map(model.title(forSource:)) })
        }
        spec.expression = model.rowExpression?.source
        if let refs = model.rowExpression?.program.referencedColumns, !refs.isEmpty { spec.expressionColumns = refs }
        return (spec.isEmpty ? nil : spec, true)
    }
}
