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

    public init() {}

    public var mean: Double? { numbers > 0 ? sum / Double(numbers) : nil }

    /// `values` delivers (text, numeric value) per cell.
    public static func compute<S: Sequence>(_ values: S, cancel: CancelToken? = nil) -> SelectionStats?
    where S.Element == (String, Double?) {
        var s = SelectionStats()
        var nums: [Double] = []
        for (text, num) in values {
            s.cells += 1
            if s.cells & 0xFFFF == 0, cancel?.isCancelled == true { return nil }
            if text.isEmpty { continue }
            s.filled += 1
            s.characters += text.count
            s.words += wordCount(text)
            if let num {
                nums.append(num)
                s.sum += num
            }
        }
        s.numbers = nums.count
        s.median = median(&nums)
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

    static func median(_ xs: inout [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        xs.sort()
        let m = xs.count / 2
        return xs.count % 2 == 1 ? xs[m] : (xs[m - 1] + xs[m]) / 2
    }
}
