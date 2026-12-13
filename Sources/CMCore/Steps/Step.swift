import Foundation

/// One repeatable data change, serializable as JSON (recipes, batch processing). Columns are
/// referenced by **title**, rows by a filter (`RowFilterSpec`) — never by index, so a step can be
/// applied to the next delivery of a file.
///
/// JSON form: `{"op": "transform", "columns": ["Name"], "expression": "value.trim()"}`. New fields
/// must be optional (old recipes stay readable); a new `op` needs a new case and a test.
public enum Step: Equatable, Sendable {
    case transform(Transform)
    case addColumn(AddColumn)
    case split(Split)
    case merge(Merge)
    case rename(Rename)
    case removeColumns(RemoveColumns)
    case reorderColumns(ReorderColumns)
    case sort(Sort)
    case removeRows(RemoveRows)
    case removeDuplicates(RemoveDuplicates)
    case replace(Replace)

    /// GREL expression over the cells of columns (optionally only rows matching a filter, or into a
    /// new column right of the single column).
    public struct Transform: Codable, Equatable, Sendable {
        public enum OnError: String, Codable, Sendable { case keep, blank, message }
        /// Empty = all columns of the table (repairs like `fixMojibake()` over everything).
        public var columns: [String]
        public var expression: String
        public var onError: OnError
        public var rows: RowFilterSpec?
        /// Title of a new column (only with one column); nil = replace the values.
        public var newColumn: String?
        /// Other columns the expression reads (see `RowFilterSpec.expressionColumns`).
        public var uses: [String]?

        public init(columns: [String], expression: String, onError: OnError = .keep, rows: RowFilterSpec? = nil,
                    newColumn: String? = nil, uses: [String]? = nil) {
            self.columns = columns
            self.expression = expression
            self.onError = onError
            self.rows = rows
            self.newColumn = newColumn
            self.uses = uses.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// New column right of `after` (nil = first column), empty or computed by a GREL expression
    /// (`value` = value of `after`).
    public struct AddColumn: Codable, Equatable, Sendable {
        public var title: String
        public var after: String?
        public var expression: String?

        public init(title: String, after: String?, expression: String? = nil) {
            self.title = title
            self.after = after
            self.expression = expression
        }
    }

    public struct Split: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable { case text, regex, whitespace }
        public var column: String
        public var mode: Mode
        public var separator: String
        public var maxParts: Int?
        public var trim: Bool
        /// New columns are titled “prefix 1”, “prefix 2” …; nil = the column title.
        public var prefix: String?
        public var removeOriginal: Bool

        public init(column: String, mode: Mode, separator: String, maxParts: Int? = nil, trim: Bool = true,
                    prefix: String? = nil, removeOriginal: Bool = false) {
            self.column = column
            self.mode = mode
            self.separator = separator
            self.maxParts = maxParts
            self.trim = trim
            self.prefix = prefix
            self.removeOriginal = removeOriginal
        }

        public var splitSeparator: SplitSeparator {
            switch mode {
            case .text: .text(separator)
            case .regex: .regex(separator)
            case .whitespace: .whitespace
            }
        }

        /// At most this many new columns (also the limit in the dialog).
        public static let maxColumns = 50
    }

    /// Joins columns into a new one right of the last of them.
    public struct Merge: Codable, Equatable, Sendable {
        public var columns: [String]
        public var separator: String
        public var skipEmpty: Bool
        public var title: String
        public var removeOriginals: Bool

        public init(columns: [String], separator: String, skipEmpty: Bool = true, title: String, removeOriginals: Bool = false) {
            self.columns = columns
            self.separator = separator
            self.skipEmpty = skipEmpty
            self.title = title
            self.removeOriginals = removeOriginals
        }
    }

    public struct Rename: Codable, Equatable, Sendable {
        public var column: String
        public var to: String
        public init(column: String, to: String) {
            self.column = column
            self.to = to
        }
    }

    public struct RemoveColumns: Codable, Equatable, Sendable {
        public var columns: [String]
        public init(columns: [String]) { self.columns = columns }
    }

    /// The listed columns in this order first; columns not listed follow in their current order.
    public struct ReorderColumns: Codable, Equatable, Sendable {
        public var columns: [String]
        public init(columns: [String]) { self.columns = columns }
    }

    public struct Sort: Codable, Equatable, Sendable {
        public struct Key: Codable, Equatable, Sendable {
            public var column: String
            public var ascending: Bool
            public init(column: String, ascending: Bool) {
                self.column = column
                self.ascending = ascending
            }
        }
        /// Empty = back to the original order.
        public var keys: [Key]
        public init(keys: [Key]) { self.keys = keys }
    }

    /// Deletes the rows matching the filter — or, with `keepMatching`, all others.
    public struct RemoveRows: Codable, Equatable, Sendable {
        public var filter: RowFilterSpec
        public var keepMatching: Bool
        public init(filter: RowFilterSpec, keepMatching: Bool = false) {
            self.filter = filter
            self.keepMatching = keepMatching
        }
    }

    /// Deletes repeated rows (the first occurrence in table order stays).
    public struct RemoveDuplicates: Codable, Equatable, Sendable {
        public var columns: [String]
        public var match: String
        public var ignoreCase: Bool
        public var trim: Bool
        public var skipEmpty: Bool
        /// Only among these rows (nil = all).
        public var rows: RowFilterSpec?

        public init(columns: [String], options: DuplicateOptions, rows: RowFilterSpec? = nil) {
            self.columns = columns
            self.rows = rows
            match = options.match.rawValue
            ignoreCase = options.ignoreCase
            trim = options.trim
            skipEmpty = options.skipEmpty
        }

        public var options: DuplicateOptions {
            DuplicateOptions(match: DuplicateMatch(rawValue: match) ?? .exact, ignoreCase: ignoreCase, trim: trim, skipEmpty: skipEmpty)
        }
    }

    /// Find & replace in cells.
    public struct Replace: Codable, Equatable, Sendable {
        public var find: String
        public var replacement: String
        public var regex: Bool
        public var caseSensitive: Bool
        /// nil = all columns
        public var columns: [String]?
        public var rows: RowFilterSpec?

        public init(find: String, replacement: String, regex: Bool = false, caseSensitive: Bool = false,
                    columns: [String]? = nil, rows: RowFilterSpec? = nil) {
            self.find = find
            self.replacement = replacement
            self.regex = regex
            self.caseSensitive = caseSensitive
            self.columns = columns
            self.rows = rows
        }
    }
}

// MARK: - JSON

extension Step: Codable {
    private enum Op: String, Codable {
        case transform, addColumn, split, merge, rename, removeColumns, reorderColumns, sort, removeRows,
             removeDuplicates, replace
    }

    private enum Key: String, CodingKey { case op }

    public enum DecodingProblem: Error, LocalizedError {
        case unknownOperation(String)
        public var errorDescription: String? {
            switch self {
            case .unknownOperation(let op): String(localized: "Unknown step “\(op)” — the recipe was made with a newer version.")
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let raw = try c.decode(String.self, forKey: .op)
        guard let op = Op(rawValue: raw) else { throw DecodingProblem.unknownOperation(raw) }
        switch op {
        case .transform: self = .transform(try Transform(from: decoder))
        case .addColumn: self = .addColumn(try AddColumn(from: decoder))
        case .split: self = .split(try Split(from: decoder))
        case .merge: self = .merge(try Merge(from: decoder))
        case .rename: self = .rename(try Rename(from: decoder))
        case .removeColumns: self = .removeColumns(try RemoveColumns(from: decoder))
        case .reorderColumns: self = .reorderColumns(try ReorderColumns(from: decoder))
        case .sort: self = .sort(try Sort(from: decoder))
        case .removeRows: self = .removeRows(try RemoveRows(from: decoder))
        case .removeDuplicates: self = .removeDuplicates(try RemoveDuplicates(from: decoder))
        case .replace: self = .replace(try Replace(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .transform(let p): try c.encode(Op.transform, forKey: .op); try p.encode(to: encoder)
        case .addColumn(let p): try c.encode(Op.addColumn, forKey: .op); try p.encode(to: encoder)
        case .split(let p): try c.encode(Op.split, forKey: .op); try p.encode(to: encoder)
        case .merge(let p): try c.encode(Op.merge, forKey: .op); try p.encode(to: encoder)
        case .rename(let p): try c.encode(Op.rename, forKey: .op); try p.encode(to: encoder)
        case .removeColumns(let p): try c.encode(Op.removeColumns, forKey: .op); try p.encode(to: encoder)
        case .reorderColumns(let p): try c.encode(Op.reorderColumns, forKey: .op); try p.encode(to: encoder)
        case .sort(let p): try c.encode(Op.sort, forKey: .op); try p.encode(to: encoder)
        case .removeRows(let p): try c.encode(Op.removeRows, forKey: .op); try p.encode(to: encoder)
        case .removeDuplicates(let p): try c.encode(Op.removeDuplicates, forKey: .op); try p.encode(to: encoder)
        case .replace(let p): try c.encode(Op.replace, forKey: .op); try p.encode(to: encoder)
        }
    }
}

// MARK: - Description

extension Step {
    private static func list(_ titles: [String]) -> String {
        titles.map { "“\($0)”" }.formatted(.list(type: .and))
    }

    private static func short(_ s: String) -> String { s.count > 50 ? String(s.prefix(50)) + "…" : s }

    /// One line for history and recipe preview.
    public var summary: String {
        switch self {
        case .transform(let t):
            if let n = t.newColumn {
                return String(localized: "New column “\(n)” from \(Self.list(t.columns)): \(Self.short(t.expression))")
            }
            if t.columns.isEmpty { return String(localized: "Transform all columns: \(Self.short(t.expression))") }
            return String(localized: "Transform \(Self.list(t.columns)): \(Self.short(t.expression))")
        case .addColumn(let a):
            if let e = a.expression { return String(localized: "Add column “\(a.title)”: \(Self.short(e))") }
            return String(localized: "Insert column “\(a.title)”")
        case .split(let s):
            return String(localized: "Split column “\(s.column)”")
        case .merge(let m):
            return String(localized: "Merge \(Self.list(m.columns)) into “\(m.title)”")
        case .rename(let r):
            return String(localized: "Rename column “\(r.column)” to “\(r.to)”")
        case .removeColumns(let r):
            return String(localized: "Delete column \(Self.list(r.columns))")
        case .reorderColumns:
            return String(localized: "Reorder columns")
        case .sort(let s):
            if s.keys.isEmpty { return String(localized: "Clear sort") }
            return String(localized: "Sort by \(Self.list(s.keys.map(\.column)))")
        case .removeRows(let r):
            return r.keepMatching ? String(localized: "Keep only rows where \(r.filter.summary)")
                : String(localized: "Delete rows where \(r.filter.summary)")
        case .removeDuplicates(let d):
            return String(localized: "Delete duplicates by \(Self.list(d.columns))")
        case .replace(let r):
            return String(localized: "Replace “\(Self.short(r.find))” with “\(Self.short(r.replacement))”")
        }
    }

    /// Columns the step needs (to check a recipe against a table).
    public var requiredColumns: [String] {
        switch self {
        case .transform(let t): return t.columns + (t.uses ?? []) + (t.rows?.columns ?? [])
        case .addColumn(let a): return a.after.map { [$0] } ?? []
        case .split(let s): return [s.column]
        case .merge(let m): return m.columns
        case .rename(let r): return [r.column]
        case .removeColumns(let r): return r.columns
        case .reorderColumns: return []
        case .sort(let s): return s.keys.map(\.column)
        case .removeRows(let r): return r.filter.columns
        case .removeDuplicates(let d): return d.columns + (d.rows?.columns ?? [])
        case .replace(let r): return (r.columns ?? []) + (r.rows?.columns ?? [])
        }
    }

    /// Titles after the step, as far as they can be known without data (a split adds “prefix n”
    /// for an unknown n — `prefixes` collects those).
    func titles(after titles: [String], prefixes: inout [String]) -> [String] {
        var t = titles
        switch self {
        case .transform(let x):
            if let n = x.newColumn { t.append(n) }
        case .addColumn(let a): t.append(a.title)
        case .split(let s):
            prefixes.append(s.prefix ?? s.column)
            if s.removeOriginal { t.removeAll { $0 == s.column } }
        case .merge(let m):
            t.append(m.title)
            if m.removeOriginals { t.removeAll { m.columns.contains($0) } }
        case .rename(let r):
            if let i = t.firstIndex(of: r.column) { t[i] = r.to }
        case .removeColumns(let r): t.removeAll { r.columns.contains($0) }
        default: break
        }
        return t
    }
}

// MARK: - Recipe

/// A list of steps, saved as `.cmrecipe` (JSON).
public struct Recipe: Codable, Equatable, Sendable {
    public static let fileExtension = "cmrecipe"
    public static let formatName = "csvandme-recipe"
    public static let currentVersion = 1

    public var format = Recipe.formatName
    public var version = Recipe.currentVersion
    public var steps: [Step]

    public init(steps: [Step]) { self.steps = steps }

    public enum LoadError: Error, LocalizedError {
        case notARecipe
        case newerVersion(Int)
        case noSteps
        public var errorDescription: String? {
            switch self {
            case .notARecipe: String(localized: "The file is neither a csv|and|me recipe nor an OpenRefine operation history.")
            case .newerVersion(let v): String(localized: "The recipe needs a newer version of the app (recipe format \(v)).")
            case .noSteps: String(localized: "The file contains no steps that can be applied.")
            }
        }
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    /// A csv|and|me recipe or an OpenRefine operation history (`skipped` lists OpenRefine
    /// operations that have no counterpart).
    public static func load(_ data: Data) throws -> (recipe: Recipe, skipped: [String]) {
        let json = try? JSONSerialization.jsonObject(with: data)
        if let obj = json as? [String: Any], obj["format"] as? String == formatName {
            if let v = obj["version"] as? Int, v > currentVersion { throw LoadError.newerVersion(v) }
            let r = try JSONDecoder().decode(Recipe.self, from: data)
            if r.steps.isEmpty { throw LoadError.noSteps }
            return (r, [])
        }
        if let ops = json as? [[String: Any]] {
            let (steps, skipped) = OpenRefineImport.steps(ops)
            if steps.isEmpty { throw LoadError.noSteps }
            return (Recipe(steps: steps), skipped)
        }
        throw LoadError.notARecipe
    }

    /// Problems before applying to a table with these titles: per step the missing columns
    /// (steps are simulated in order, so a rename makes the new title available).
    public func missingColumns(in titles: [String]) -> [[String]] {
        var t = titles
        var prefixes: [String] = []
        return steps.map { s in
            let missing = Array(Set(s.requiredColumns)).sorted().filter { c in
                !t.contains(c) && !prefixes.contains { c.hasPrefix($0 + " ") }
            }
            t = s.titles(after: t, prefixes: &prefixes)
            return missing
        }
    }
}
