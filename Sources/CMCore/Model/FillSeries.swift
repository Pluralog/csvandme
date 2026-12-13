import Foundation

/// Continuing a series of cells (Edit → Fill Series): numbers by their step, dates by days or
/// months, text with a trailing number (“Item 7”) by that number; anything else repeats.
public enum FillSeries {
    /// The `count` values that follow `seed` (seed values are not repeated in the result).
    public static func continued(_ seed: [String], count: Int, numbers: NumberParser) -> [String] {
        guard count > 0 else { return [] }
        let seed = seed.filter { !$0.isEmpty }
        guard !seed.isEmpty else { return Array(repeating: "", count: count) }
        if let s = numberSeries(seed, count: count, numbers: numbers) { return s }
        if let s = dateSeries(seed, count: count) { return s }
        if let s = suffixSeries(seed, count: count) { return s }
        return (0..<count).map { seed[$0 % seed.count] }
    }

    /// Running numbers: `start`, `start + step` … with `decimals` decimal places (locale separator)
    /// and zero padding to `width` digits (0 = none).
    public static func numbering(start: Double, step: Double, count: Int, decimals: Int = 0, width: Int = 0,
                                 numbers: NumberParser) -> [String] {
        (0..<max(0, count)).map { i in
            format(start + Double(i) * step, decimals: decimals, width: width, numbers: numbers)
        }
    }

    // MARK: Numbers

    static func numberSeries(_ seed: [String], count: Int, numbers: NumberParser) -> [String]? {
        var values: [Double] = []
        for s in seed {
            guard let v = numbers.parse(s.trimmingCharacters(in: .whitespaces)), plainNumber(s) else { return nil }
            values.append(v)
        }
        let step = values.count > 1 ? (values.last! - values.first!) / Double(values.count - 1) : 1
        let decimals = seed.map { decimalPlaces($0, numbers: numbers) }.max() ?? 0
        // “007” → keep the width; only for integers without sign
        let width = seed.allSatisfy { $0.hasPrefix("0") && $0.count > 1 && decimals == 0 } ? seed.map(\.count).max()! : 0
        let stepDecimals = step == step.rounded() ? 0 : min(6, decimalPlacesOf(step))
        return (1...count).map { i in
            format(values.last! + Double(i) * step, decimals: max(decimals, stepDecimals), width: width, numbers: numbers)
        }
    }

    /// Only digits, sign, decimal and grouping separators (no %, €, exponent — those stay text).
    private static func plainNumber(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+") }
    }

    /// Decimal places written in `s` (“1,50” → 2 in de).
    public static func decimalPlaces(_ s: String, numbers: NumberParser) -> Int {
        guard let i = s.lastIndex(of: numbers.decimalSeparator) else {
            // “0.5” in a German table counts as a decimal point (NumberParser is lenient)
            if numbers.decimalSeparator == ",", let j = s.lastIndex(of: "."), s.filter({ $0 == "." }).count == 1 {
                let after = s.distance(from: j, to: s.endIndex) - 1
                return after == 3 ? 0 : after
            }
            return 0
        }
        return s.distance(from: i, to: s.endIndex) - 1
    }

    private static func decimalPlacesOf(_ v: Double) -> Int {
        var s = String(format: "%.6f", abs(v))
        while s.hasSuffix("0") { s.removeLast() }
        guard let dot = s.firstIndex(of: ".") else { return 0 }
        return s.distance(from: dot, to: s.endIndex) - 1
    }

    static func format(_ v: Double, decimals: Int, width: Int, numbers: NumberParser) -> String {
        var s: String
        if decimals == 0 && abs(v) < 1e15 {
            s = String(Int64(v.rounded()))
        } else {
            s = String(format: "%.\(decimals)f", v)
            if numbers.decimalSeparator == "," { s = s.replacingOccurrences(of: ".", with: ",") }
        }
        if width > 0, !s.hasPrefix("-"), s.count < width {
            s = String(repeating: "0", count: width - s.count) + s
        }
        return s
    }

    // MARK: Dates

    private struct DateFormat {
        let pattern: String
        let regex: NSRegularExpression
    }

    private static let dateFormats: [DateFormat] = [
        ("yyyy-MM-dd", #"^\d{4}-\d{2}-\d{2}$"#),
        ("dd.MM.yyyy", #"^\d{2}\.\d{2}\.\d{4}$"#),
        ("d.M.yyyy", #"^\d{1,2}\.\d{1,2}\.\d{4}$"#),
        ("MM/dd/yyyy", #"^\d{2}/\d{2}/\d{4}$"#),
    ].map { DateFormat(pattern: $0.0, regex: try! NSRegularExpression(pattern: $0.1)) }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    static func dateSeries(_ seed: [String], count: Int) -> [String]? {
        guard let f = dateFormats.first(where: { f in
            seed.allSatisfy { f.regex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        }) else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        df.dateFormat = f.pattern
        df.isLenient = false
        var dates: [Date] = []
        for s in seed {
            guard let d = df.date(from: s) else { return nil }
            dates.append(d)
        }
        let cal = calendar
        let last = dates.last!
        // same day of the month, different months → step by months (monthly reports)
        if dates.count > 1 {
            let days = Set(dates.map { cal.component(.day, from: $0) })
            let first = dates.first!
            let months = cal.dateComponents([.month], from: first, to: last).month ?? 0
            if days.count == 1 && months != 0 && months % (dates.count - 1) == 0 {
                let step = months / (dates.count - 1)
                return (1...count).compactMap { i in cal.date(byAdding: .month, value: step * i, to: last).map(df.string) }
            }
        }
        let stepDays = dates.count > 1
            ? (cal.dateComponents([.day], from: dates.first!, to: last).day ?? 0) / (dates.count - 1)
            : 1
        let step = stepDays == 0 ? 1 : stepDays
        return (1...count).compactMap { i in cal.date(byAdding: .day, value: step * i, to: last).map(df.string) }
    }

    // MARK: Text with a number at the end

    static func suffixSeries(_ seed: [String], count: Int) -> [String]? {
        var parts: [(prefix: String, digits: String)] = []
        for s in seed {
            let digits = String(s.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
            guard !digits.isEmpty, digits.count < s.count, digits.count <= 15 else { return nil }
            parts.append((String(s.dropLast(digits.count)), digits))
        }
        guard Set(parts.map(\.prefix)).count == 1, let last = parts.last, let lastN = Int64(last.digits) else { return nil }
        let firstN = Int64(parts.first!.digits)!
        let step = parts.count > 1 ? (lastN - firstN) / Int64(parts.count - 1) : 1
        let width = last.digits.hasPrefix("0") ? last.digits.count : 0
        return (1...count).map { i in
            let n = lastN + step * Int64(i)
            var d = String(n)
            if width > 0, n >= 0, d.count < width { d = String(repeating: "0", count: width - d.count) + d }
            return last.prefix + d
        }
    }
}
