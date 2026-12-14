import Foundation

/// Statistics over selected cells (status bar).
public struct SelectionStats: Equatable, Sendable {
    public var cells = 0
    public var filled = 0
    public var characters = 0
    public var words = 0
    public var numbers = 0
    public var sum = 0.0
    public var median: Double? = nil
    public var min: Double? = nil
    public var max: Double? = nil
    /// Lower and upper quartile (25 % / 75 %, linear interpolation like Excel's QUARTILE.INC).
    public var q1: Double? = nil
    public var q3: Double? = nil
    /// Number of different filled values (exact up to `distinctLimit`, then `distinctCapped`).
    public var distinct = 0
    public var distinctCapped = false

    public static let distinctLimit = 1_000_000

    public init() {}

    public var mean: Double? { numbers > 0 ? sum / Double(numbers) : nil }

    /// `values` delivers (text, numeric value) per cell.
    public static func compute<S: Sequence>(_ values: S, cancel: CancelToken? = nil) -> SelectionStats?
    where S.Element == (String, Double?) {
        var s = SelectionStats()
        var nums: [Double] = []
        var seen = Set<String>()
        // Neumaier summation: naive adding of millions of values with two decimals drifted by
        // cents (5M totals: Σ …480.0131 instead of …480.01).
        var compensation = 0.0
        for (text, num) in values {
            s.cells += 1
            if s.cells & 0xFFFF == 0, cancel?.isCancelled == true { return nil }
            if text.isEmpty { continue }
            s.filled += 1
            s.characters += text.count
            s.words += wordCount(text)
            if !s.distinctCapped {
                seen.insert(text)
                if seen.count >= distinctLimit { s.distinctCapped = true }
            }
            if let num {
                nums.append(num)
                let t = s.sum + num
                compensation += abs(s.sum) >= abs(num) ? (s.sum - t) + num : (num - t) + s.sum
                s.sum = t
            }
        }
        s.sum += compensation
        s.numbers = nums.count
        s.distinct = seen.count
        s.median = median(&nums)
        if !nums.isEmpty {
            s.min = nums.first
            s.max = nums.last
            s.q1 = quantile(nums, 0.25)
            s.q3 = quantile(nums, 0.75)
        }
        return s
    }

    static func wordCount(_ text: String) -> Int {
        var n = 0
        var inWord = false
        for u in text.unicodeScalars {
            let space = CharacterSet.whitespacesAndNewlines.contains(u)
            if !space && !inWord { n += 1 }
            inWord = !space
        }
        return n
    }

    /// Quantile of sorted values, linear interpolation between neighbours (R type 7, Excel
    /// QUARTILE.INC).
    public static func quantile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let h = Double(sorted.count - 1) * p
        let lo = Int(h.rounded(.down)), hi = Swift.min(lo + 1, sorted.count - 1)
        return sorted[lo] + (h - Double(lo)) * (sorted[hi] - sorted[lo])
    }

    static func median(_ xs: inout [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        xs.sort()
        let m = xs.count / 2
        return xs.count % 2 == 1 ? xs[m] : (xs[m - 1] + xs[m]) / 2
    }
}
