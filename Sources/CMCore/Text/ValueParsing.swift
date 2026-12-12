import Foundation

/// Fast, locale-aware number detection (“1.234,56” in de, “1,234.56” in en). Lenient: a single dot
/// with ≠ 3 decimal places also counts as decimal point in de (“0.5” from web analytics exports).
/// Percent/currency signs at the edges are ignored (45 % → 45).
public struct NumberParser: Sendable {
    public let decimal: UInt8
    public let grouping: UInt8
    public let allowExponent: Bool

    public init(localeIdentifier: String, scientific: Bool = true) {
        let l = Locale(identifier: localeIdentifier)
        let d = l.decimalSeparator ?? "."
        decimal = d == "," ? 0x2C : 0x2E
        grouping = decimal == 0x2C ? 0x2E : 0x2C
        allowExponent = scientific
    }

    public init(dialect: Dialect) {
        self.init(localeIdentifier: dialect.localeIdentifier, scientific: dialect.detectScientific)
    }

    public var decimalSeparator: Character { decimal == 0x2C ? "," : "." }

    public func parse(_ s: String) -> Double? {
        var s = s
        return s.withUTF8 { parse(bytes: $0) }
    }

    public func parse(bytes u: UnsafeBufferPointer<UInt8>) -> Double? {
        var a = 0
        var b = u.count
        // edges: spaces (also NBSP), %, €, $
        while a < b {
            let c = u[a]
            if c == 0x20 || c == 0x09 || c == 0x24 { a += 1; continue }
            if c == 0xC2 && a + 1 < b && u[a + 1] == 0xA0 { a += 2; continue }
            if c == 0xE2 && a + 2 < b && u[a + 1] == 0x82 && u[a + 2] == 0xAC { a += 3; continue }
            break
        }
        while b > a {
            let c = u[b - 1]
            if c == 0x20 || c == 0x09 || c == 0x25 || c == 0x24 { b -= 1; continue }
            if b - 2 >= a && u[b - 2] == 0xC2 && c == 0xA0 { b -= 2; continue }
            if b - 3 >= a && u[b - 3] == 0xE2 && u[b - 2] == 0x82 && c == 0xAC { b -= 3; continue }
            break
        }
        if a >= b || b - a > 60 { return nil }

        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: 64) { out -> Double? in
            var n = 0
            var i = a
            if u[i] == 0x2D || u[i] == 0x2B {
                out[n] = CChar(bitPattern: u[i]); n += 1; i += 1
            }
            var digits = 0
            var sawDecimal = false
            var groupRun = -1 // digits since the last group separator
            var groupings = 0
            var sawExp = false
            while i < b {
                let c = u[i]
                if c >= 0x30 && c <= 0x39 {
                    out[n] = CChar(bitPattern: c); n += 1
                    digits += 1
                    if groupRun >= 0 { groupRun += 1 }
                    i += 1
                } else if c == decimal && !sawDecimal {
                    if groupRun >= 0 && groupRun != 3 { return nil }
                    if digits == 0 && i + 1 < b && !(u[i + 1] >= 0x30 && u[i + 1] <= 0x39) { return nil }
                    out[n] = 0x2E; n += 1
                    sawDecimal = true
                    groupRun = -1
                    i += 1
                } else if c == grouping && !sawDecimal && digits > 0 {
                    if groupRun >= 0 && groupRun != 3 { return nil }
                    groupings += 1
                    groupRun = 0
                    i += 1
                } else if (c == 0x65 || c == 0x45) && allowExponent && digits > 0 {
                    if groupRun >= 0 && groupRun != 3 { return nil }
                    sawExp = true
                    groupRun = -1
                    out[n] = 0x65; n += 1
                    i += 1
                    if i < b && (u[i] == 0x2D || u[i] == 0x2B) { out[n] = CChar(bitPattern: u[i]); n += 1; i += 1 }
                    var expDigits = 0
                    while i < b && u[i] >= 0x30 && u[i] <= 0x39 && n < 62 {
                        out[n] = CChar(bitPattern: u[i]); n += 1; i += 1; expDigits += 1
                    }
                    if expDigits == 0 || i != b { return nil }
                    break
                } else {
                    return nil
                }
                if n >= 62 { return nil }
            }
            if digits == 0 { return nil }
            if groupRun >= 0 && groupRun != 3 {
                // “1.5” / “12.75” in de: a single dot is the decimal point after all
                guard grouping == 0x2E && groupings == 1 && !sawDecimal && !sawExp else { return nil }
                let pos = n - groupRun
                var k = n
                while k > pos { out[k] = out[k - 1]; k -= 1 }
                out[pos] = 0x2E
                n += 1
            }
            out[n] = 0
            return strtod(out.baseAddress!, nil)
        }
    }

    /// Canonical representation with 15 significant digits (as spreadsheets display them), decimal
    /// separator according to the locale.
    public func format(_ v: Double) -> String {
        if v.isNaN { return "" }
        if v == v.rounded() && abs(v) < 1e15 {
            return String(Int64(v))
        }
        var s = String(format: "%.15g", v)
        if s.contains("e") {
            if decimal == 0x2C { s = s.replacingOccurrences(of: ".", with: ",") }
            return s
        }
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if decimal == 0x2C { s = s.replacingOccurrences(of: ".", with: ",") }
        return s
    }
}

/// Recognizes common date/time formats (“special numbers”) and returns a sortable value (seconds
/// since 1970, UTC-naive).
public struct DateParser: Sendable {
    public let dayFirst: Bool

    public init(localeIdentifier: String) {
        // en_US writes MM/dd/yyyy, almost all others dd/MM/yyyy.
        dayFirst = !localeIdentifier.hasPrefix("en_US")
    }

    public init(dayFirst: Bool) {
        self.dayFirst = dayFirst
    }

    public func parse(_ s: String) -> Double? {
        var s = s
        return s.withUTF8 { parse(bytes: $0) }
    }

    public func parse(bytes u: UnsafeBufferPointer<UInt8>) -> Double? {
        var nums: [Int] = []
        var seps: [UInt8] = []
        var cur = -1
        var len = 0
        var lens: [Int] = []
        for c in u {
            if c >= 0x30 && c <= 0x39 {
                cur = (cur < 0 ? 0 : cur) * 10 + Int(c - 0x30)
                len += 1
                if len > 4 { return nil }
            } else if c == 0x2E || c == 0x2D || c == 0x2F || c == 0x3A || c == 0x20 || c == 0x54 {
                if cur < 0 { if c == 0x20 { continue } else { return nil } }
                nums.append(cur); lens.append(len); seps.append(c)
                cur = -1; len = 0
                if nums.count > 7 { return nil }
            } else {
                return nil
            }
        }
        if cur >= 0 { nums.append(cur); lens.append(len) }
        guard nums.count >= 3 else {
            // reine Uhrzeit hh:mm
            if nums.count == 2 && seps.first == 0x3A && nums[0] < 24 && nums[1] < 60 {
                return Double(nums[0] * 3600 + nums[1] * 60)
            }
            return nil
        }
        var y = 0, m = 0, d = 0
        let s0 = seps[0]
        if lens[0] == 4 && (s0 == 0x2D || s0 == 0x2F || s0 == 0x2E) {
            y = nums[0]; m = nums[1]; d = nums[2]
        } else if lens[2] == 4 || lens[2] == 2 {
            if s0 == 0x3A {
                // hh:mm:ss
                guard nums[0] < 24, nums[1] < 60, nums[2] < 60 else { return nil }
                return Double(nums[0] * 3600 + nums[1] * 60 + nums[2])
            }
            if s0 == 0x2F && !dayFirst {
                m = nums[0]; d = nums[1]
            } else {
                d = nums[0]; m = nums[1]
            }
            y = nums[2]
            if lens[2] == 2 { y += y < 50 ? 2000 : 1900 }
        } else {
            return nil
        }
        guard m >= 1 && m <= 12 && d >= 1 && d <= 31 && y >= 1 else { return nil }
        var t = Double(Self.daysFromCivil(y, m, d)) * 86400
        if nums.count >= 5 {
            let h = nums[3], mi = nums[4], se = nums.count >= 6 ? nums[5] : 0
            guard h < 24 && mi < 60 && se < 61 else { return nil }
            t += Double(h * 3600 + mi * 60 + se)
        }
        return t
    }

    /// Howard Hinnants Algorithmus — Tage seit 1970-01-01.
    static func daysFromCivil(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y - 1 : y
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
}
