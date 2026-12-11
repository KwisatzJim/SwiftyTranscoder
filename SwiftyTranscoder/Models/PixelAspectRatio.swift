import Foundation

/// Width/height of an individual pixel; absent or unspecified metadata means square.
struct PixelAspectRatio {
    let numerator: Int
    let denominator: Int

    init?(_ text: String?) {
        guard let text, text != "N/A", text != "0:1" else {
            numerator = 1; denominator = 1
            return
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let n = Int(parts[0]), let d = Int(parts[1]),
              n > 0, d > 0 else { return nil }
        numerator = n; denominator = d
    }

    func outputRatio(sourceWidth: Int, sourceHeight: Int, outputWidth: Int, outputHeight: Int) -> String {
        let n = numerator * sourceWidth * outputHeight
        let d = denominator * sourceHeight * outputWidth
        var a = n, b = d
        while b != 0 { (a, b) = (b, a % b) }
        return "\(n / a):\(d / a)"
    }

    static func matches(_ actual: String?, _ expected: String) -> Bool {
        guard let a = Self(actual), let e = Self(expected) else { return false }
        let av = Double(a.numerator) / Double(a.denominator)
        let ev = Double(e.numerator) / Double(e.denominator)
        return abs(av - ev) <= max(av, ev) * 0.00001
    }
}
