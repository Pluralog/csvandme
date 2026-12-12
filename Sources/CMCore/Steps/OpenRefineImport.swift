import Foundation

/// Maps an OpenRefine operation history (“Undo/Redo → Extract…”, a JSON array) to steps — the
/// subset with a counterpart: text transforms, add column from expression, rename, remove, reorder
/// and split columns. Operations limited by facets are skipped (OpenRefine facets have no
/// equivalent), as are non-GREL expressions.
public enum OpenRefineImport {
    public static func steps(_ ops: [[String: Any]]) -> (steps: [Step], skipped: [String]) {
        var steps: [Step] = []
        var skipped: [String] = []
        for op in ops {
            let name = op["op"] as? String ?? "?"
            let label = (op["description"] as? String).map { "\(name) (\($0))" } ?? name
            if hasFacets(op) {
                skipped.append(label)
                continue
            }
            if let s = step(name, op) { steps.append(s) } else { skipped.append(label) }
        }
        return (steps, skipped)
    }

    private static func hasFacets(_ op: [String: Any]) -> Bool {
        guard let ec = op["engineConfig"] as? [String: Any], let f = ec["facets"] as? [Any] else { return false }
        return !f.isEmpty
    }

    /// “grel:value.trim()” → “value.trim()”; other languages → nil.
    private static func grel(_ e: Any?) -> String? {
        guard let e = e as? String else { return nil }
        if e.hasPrefix("grel:") { return String(e.dropFirst(5)) }
        return e.contains(":") && !e.hasPrefix("value") ? nil : e
    }

    private static func onError(_ v: Any?) -> Step.Transform.OnError {
        switch v as? String {
        case "set-to-blank": .blank
        case "store-error": .message
        default: .keep
        }
    }

    private static func step(_ name: String, _ op: [String: Any]) -> Step? {
        switch name {
        case "core/text-transform":
            guard let col = op["columnName"] as? String, let e = grel(op["expression"]) else { return nil }
            if op["repeat"] as? Bool == true { return nil }
            return .transform(.init(columns: [col], expression: e, onError: onError(op["onError"])))
        case "core/column-addition":
            guard let base = op["baseColumnName"] as? String, let title = op["newColumnName"] as? String,
                  let e = grel(op["expression"]) else { return nil }
            return .transform(.init(columns: [base], expression: e, onError: onError(op["onError"]), newColumn: title))
        case "core/column-rename":
            guard let a = op["oldColumnName"] as? String, let b = op["newColumnName"] as? String else { return nil }
            return .rename(.init(column: a, to: b))
        case "core/column-removal":
            guard let c = op["columnName"] as? String else { return nil }
            return .removeColumns(.init(columns: [c]))
        case "core/column-reorder":
            guard let cols = op["columnNames"] as? [String] else { return nil }
            return .reorderColumns(.init(columns: cols))
        case "core/column-split":
            guard let c = op["columnName"] as? String, (op["mode"] as? String ?? "separator") == "separator",
                  let sep = op["separator"] as? String else { return nil }
            let max = op["maxColumns"] as? Int ?? 0
            return .split(.init(column: c, mode: op["regex"] as? Bool == true ? .regex : .text, separator: sep,
                                maxParts: max > 0 ? max : nil, trim: false,
                                removeOriginal: op["removeOriginalColumn"] as? Bool ?? true))
        default:
            return nil
        }
    }
}
