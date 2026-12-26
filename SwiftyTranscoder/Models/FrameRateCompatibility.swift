import Foundation

enum FrameRateCompatibility {
    // Container time bases round timestamps differently. Permit only 0.01%
    // variation in the measured average, not a change to a nearby frame rate.
    static func matches(source: String?, output: String?, hdrCopyDuration: Double? = nil) -> Bool {
        guard let sourceRate = rate(source), let outputRate = rate(output) else { return false }
        let relativeDifference = abs(sourceRate - outputRate) / sourceRate
        if relativeDifference <= 0.0001 { return true }
        // A short Matroska stream copy can round its endpoints by a millisecond each.
        // Keep the cap below the difference between 24 and 23.976 fps.
        guard let duration = hdrCopyDuration, duration.isFinite, duration > 0 else { return false }
        return relativeDifference < 0.00075 && relativeDifference * duration <= 0.002
    }

    private static func rate(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let numerator = Double(parts[0]), let denominator = Double(parts[1]),
              numerator.isFinite, denominator.isFinite,
              numerator > 0, denominator > 0 else { return nil }
        let value = numerator / denominator
        return value.isFinite && value > 0 ? value : nil
    }
}
