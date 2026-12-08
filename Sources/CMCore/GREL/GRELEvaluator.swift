import Foundation

/// Umgebung einer Zelle: aktueller Wert und Zugriff auf andere Spalten.
public struct GRELContext {
    public var value: String
    public var columnName: String
    public var rowIndex: Int
    /// Spaltentitel → Zellwert (nil = Spalte gibt es nicht).
    public var lookup: (String) -> String?

    public init(value: String, columnName: String = "", rowIndex: Int = 0, lookup: @escaping (String) -> String? = { _ in nil }) {
        self.value = value
        self.columnName = columnName
        self.rowIndex = rowIndex
        self.lookup = lookup
    }
}

/// Wertet GREL-Programme aus. Nicht threadsicher (Caches) — je Thread eine
/// Instanz anlegen; das Programm selbst ist teilbar.
public final class GRELEvaluator {
    /// Zahlformat der Datei: `toNumber()` liest es, Ausgaben schreiben es.
    public let numbers: NumberParser
    let plainNumbers = NumberParser(localeIdentifier: "en_US")
    let dates: DateParser
    public let locale: Locale
    var vars: [String: GValue] = [:]
    var ctx = GRELContext(value: "")
    private var formatters: [String: DateFormatter] = [:]
    private var numberFormatters: [Int: NumberFormatter] = [:]
    let calendar: Calendar

    public init(dialect: Dialect = Dialect()) {
        numbers = NumberParser(dialect: dialect)
        dates = DateParser(localeIdentifier: dialect.localeIdentifier)
        locale = Locale(identifier: dialect.localeIdentifier)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.locale = locale
        calendar = cal
    }

    public init(localeIdentifier: String) {
        numbers = NumberParser(localeIdentifier: localeIdentifier)
        dates = DateParser(localeIdentifier: localeIdentifier)
        locale = Locale(identifier: localeIdentifier)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.locale = locale
        calendar = cal
    }

    /// Ergebnis für eine Zelle.
    public func evaluate(_ p: GRELProgram, _ context: GRELContext) -> GValue {
        ctx = context
        vars = [:]
        return eval(p.root)
    }

    /// Ergebnis als Zelltext; nil bei Fehler (`message` erklärt ihn).
    public func output(_ v: GValue) -> (text: String?, message: String?) {
        if case .error(let m) = v { return (nil, m) }
        return (text(v), nil)
    }

    /// Text eines Werts für Zelle und Verkettung: Zahlen im Zahlformat der Datei.
    public func text(_ v: GValue) -> String {
        switch v {
        case .null: ""
        case .string(let s): s
        case .number(let d): numbers.format(d)
        case .bool(let b): b ? "true" : "false"
        case .date(let t): dateText(t)
        case .array(let a): a.map(text).joined(separator: ", ")
        case .regex(let r): "/\(r.pattern)/"
        case .error(let m): m
        case .cell(let c): text(c)
        case .cells, .row: "[object]"
        }
    }

    func dateText(_ t: Double) -> String {
        let f = formatter(t.truncatingRemainder(dividingBy: 86400) == 0 ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss", posix: true)
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    func formatter(_ pattern: String, posix: Bool = false) -> DateFormatter {
        let key = (posix ? "p|" : "l|") + pattern
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.locale = posix ? Locale(identifier: "en_US_POSIX") : locale
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = pattern
        f.isLenient = false
        formatters[key] = f
        return f
    }

    /// Für `formatNumber` — einen NumberFormatter je Zelle anzulegen kostet
    /// über Millionen Zeilen Sekunden.
    func numberFormatter(digits: Int, english: Bool) -> NumberFormatter {
        let key = digits * 2 + (english ? 1 : 0)
        if let f = numberFormatters[key] { return f }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.locale = Locale(identifier: english ? "en_US" : "de_DE")
        numberFormatters[key] = f
        return f
    }

    // MARK: Auswertung

    func eval(_ n: GNode) -> GValue {
        switch n {
        case .literal(let v):
            return v
        case .variable(let name):
            if let v = vars[name] { return v }
            switch name {
            case "value": return .string(ctx.value)
            case "cells": return .cells
            case "cell": return .cell(.string(ctx.value))
            case "row": return .row
            case "rowIndex": return .number(Double(ctx.rowIndex))
            case "columnName": return .string(ctx.columnName)
            default: return .error("Unbekannte Variable „\(name)“")
            }
        case .column(let c):
            return ctx.lookup(c).map { .string($0) } ?? .error("Spalte „\(c)“ gibt es nicht")
        case .array(let items):
            var out: [GValue] = []
            for it in items {
                let v = eval(it)
                if v.isError { return v }
                out.append(v)
            }
            return .array(out)
        case .unary(let op, let x):
            let v = eval(x)
            if v.isError { return v }
            if op == "!" { return .bool(!truthy(v)) }
            guard let d = number(v) else { return .error("„-“ braucht eine Zahl") }
            return .number(-d)
        case .binary(let op, let a, let b):
            return binary(op, a, b)
        case .member(let base, let name):
            return member(eval(base), name)
        case .index(let base, let a, let b, let isSlice):
            let v = eval(base)
            if v.isError { return v }
            let from = eval(a)
            if from.isError { return from }
            if case .cells = v {
                guard case .string(let col) = from else { return .error("cells[…] braucht einen Spaltentitel") }
                return cellObject(col)
            }
            if !isSlice { return GRELLibrary.get(self, v, from, nil) }
            let to = b.map(eval) ?? .null
            if to.isError { return to }
            return GRELLibrary.get(self, v, from, to)
        case .call(let name, let args):
            return call(name, args)
        }
    }

    func cellObject(_ col: String) -> GValue {
        ctx.lookup(col).map { .cell(.string($0)) } ?? .error("Spalte „\(col)“ gibt es nicht")
    }

    func member(_ v: GValue, _ name: String) -> GValue {
        if v.isError { return v }
        switch (v, name) {
        case (.cell(let x), "value"): return x
        case (.cells, _): return cellObject(name)
        case (.row, "index"): return .number(Double(ctx.rowIndex))
        case (.row, "cells"): return .cells
        default: return .error("„\(v.typeName)“ hat kein Feld „\(name)“")
        }
    }

    func truthy(_ v: GValue) -> Bool {
        switch v {
        case .bool(let b): b
        case .null, .error: false
        case .number(let d): d != 0
        case .string(let s): !s.isEmpty
        default: true
        }
    }

    /// Zahl aus Zahl oder Text (Zahlformat der Datei, „.“ als Dezimalpunkt geht auch).
    func number(_ v: GValue) -> Double? {
        switch v {
        case .number(let d): return d
        case .bool(let b): return b ? 1 : 0
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespaces)
            return numbers.parse(t) ?? plainNumbers.parse(t)
        case .cell(let c): return number(c)
        default: return nil
        }
    }

    func binary(_ op: String, _ a: GNode, _ b: GNode) -> GValue {
        // && und || werten den rechten Teil nur bei Bedarf aus
        if op == "&&" {
            let l = eval(a)
            if l.isError { return l }
            if !truthy(l) { return .bool(false) }
            let r = eval(b)
            return r.isError ? r : .bool(truthy(r))
        }
        if op == "||" {
            let l = eval(a)
            if l.isError { return l }
            if truthy(l) { return .bool(true) }
            let r = eval(b)
            return r.isError ? r : .bool(truthy(r))
        }
        let l = eval(a)
        if l.isError { return l }
        let r = eval(b)
        if r.isError { return r }
        switch op {
        case "+":
            if case .number(let x) = l, case .number(let y) = r { return .number(x + y) }
            if case .date(let t) = l, case .number(let y) = r { return .date(t + y * 86400) }
            if case .array(let x) = l, case .array(let y) = r { return .array(x + y) }
            return .string(text(l) + text(r))
        case "-", "*", "/", "%":
            if op == "-", case .date(let x) = l, case .date(let y) = r { return .number((x - y) / 86400) }
            guard let x = number(l), let y = number(r) else {
                return .error("„\(op)“ braucht Zahlen (\(l.typeName) \(op) \(r.typeName))")
            }
            switch op {
            case "-": return .number(x - y)
            case "*": return .number(x * y)
            case "/": return y == 0 ? .error("Division durch 0") : .number(x / y)
            default: return y == 0 ? .error("Division durch 0") : .number(x.truncatingRemainder(dividingBy: y))
            }
        default:
            let c = compare(l, r)
            switch op {
            case "==": return .bool(c == 0)
            case "!=": return .bool(c != 0)
            case "<": return .bool(c.map { $0 < 0 } ?? false)
            case "<=": return .bool(c.map { $0 <= 0 } ?? false)
            case ">": return .bool(c.map { $0 > 0 } ?? false)
            default: return .bool(c.map { $0 >= 0 } ?? false)
            }
        }
    }

    /// -1/0/1; nil = nicht vergleichbar (gilt als ungleich).
    func compare(_ l: GValue, _ r: GValue) -> Int? {
        func cmp<T: Comparable>(_ a: T, _ b: T) -> Int { a < b ? -1 : (a > b ? 1 : 0) }
        switch (l, r) {
        case (.null, .null): return 0
        case (.null, .string(let s)), (.string(let s), .null): return s.isEmpty ? 0 : nil
        case (.null, _), (_, .null): return nil
        case (.number(let a), .number(let b)): return cmp(a, b)
        case (.date(let a), .date(let b)): return cmp(a, b)
        case (.bool(let a), .bool(let b)): return a == b ? 0 : nil
        case (.string(let a), .string(let b)): return cmp(a, b)
        case (.number(let a), .string), (.string, .number(let a)):
            // „5“ == 5
            let other = number(l.isNumber ? r : l)
            guard let o = other else { return nil }
            return l.isNumber ? cmp(a, o) : cmp(o, a)
        case (.array(let a), .array(let b)):
            guard a.count == b.count else { return nil }
            for (x, y) in zip(a, b) where compare(x, y) != 0 { return nil }
            return 0
        case (.cell(let a), _): return compare(a, r)
        case (_, .cell(let b)): return compare(l, b)
        default: return nil
        }
    }

    // MARK: Funktionen

    /// Steuerfunktionen bekommen unausgewertete Argumente (Variablennamen, faule Auswertung).
    func call(_ name: String, _ args: [GNode]) -> GValue {
        switch name {
        case "if":
            guard args.count == 3 else { return arity(name, "3") }
            let c = eval(args[0])
            if c.isError { return c }
            return eval(truthy(c) ? args[1] : args[2])
        case "with":
            guard args.count == 3, case .variable(let v) = args[1] else { return .error("with(Ausdruck, Variable, Ausdruck)") }
            let x = eval(args[0])
            if x.isError { return x }
            return scoped([v: x]) { eval(args[2]) }
        case "forEach", "filter":
            guard args.count == 3, case .variable(let v) = args[1] else { return .error("\(name)(Liste, Variable, Ausdruck)") }
            guard case .array(let items) = eval(args[0]) else { return .error("\(name) braucht eine Liste") }
            var out: [GValue] = []
            for it in items {
                let r = scoped([v: it]) { eval(args[2]) }
                if r.isError { return r }
                if name == "forEach" { out.append(r) } else if truthy(r) { out.append(it) }
            }
            return .array(out)
        case "forEachIndex":
            guard args.count == 4, case .variable(let iv) = args[1], case .variable(let v) = args[2] else {
                return .error("forEachIndex(Liste, Index, Variable, Ausdruck)")
            }
            guard case .array(let items) = eval(args[0]) else { return .error("forEachIndex braucht eine Liste") }
            var out: [GValue] = []
            for (k, it) in items.enumerated() {
                let r = scoped([iv: .number(Double(k)), v: it]) { eval(args[3]) }
                if r.isError { return r }
                out.append(r)
            }
            return .array(out)
        case "forRange":
            guard args.count == 5, case .variable(let v) = args[3] else { return .error("forRange(von, bis, Schritt, Variable, Ausdruck)") }
            guard let from = number(eval(args[0])), let to = number(eval(args[1])), let step = number(eval(args[2])), step != 0 else {
                return .error("forRange braucht Zahlen und einen Schritt ≠ 0")
            }
            var out: [GValue] = []
            var x = from
            while step > 0 ? x < to : x > to {
                let r = scoped([v: .number(x)]) { eval(args[4]) }
                if r.isError { return r }
                out.append(r)
                x += step
                if out.count > 100_000 { return .error("forRange: zu viele Schritte") }
            }
            return .array(out)
        case "isError":
            guard args.count == 1 else { return arity(name, "1") }
            return .bool(eval(args[0]).isError)
        case "coalesce":
            for a in args {
                let v = eval(a)
                if case .null = v { continue }
                if case .string(let s) = v, s.isEmpty { continue }
                if v.isError { continue }
                return v
            }
            return .null
        default:
            break
        }
        guard let f = GRELLibrary.functions[name] else { return .error("Unbekannte Funktion „\(name)“") }
        var values: [GValue] = []
        values.reserveCapacity(args.count)
        for a in args {
            let v = eval(a)
            if v.isError { return v }
            values.append(v)
        }
        if values.count < f.minArgs || values.count > f.maxArgs {
            return arity(name, f.minArgs == f.maxArgs ? "\(f.minArgs)" : "\(f.minArgs)–\(f.maxArgs == .max ? "…" : String(f.maxArgs))")
        }
        return f.body(self, values)
    }

    func arity(_ name: String, _ n: String) -> GValue { .error("\(name) erwartet \(n) Argumente") }

    func scoped(_ bindings: [String: GValue], _ body: () -> GValue) -> GValue {
        let saved = vars
        vars.merge(bindings) { _, new in new }
        defer { vars = saved }
        return body()
    }
}

extension GValue {
    var isNumber: Bool { if case .number = self { true } else { false } }
}
