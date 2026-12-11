import Foundation

enum ConstantFrameTiming {
    static func verify(_ text: String, frameRate: String?) -> Bool {
        guard let frameRate else { return false }
        let parts = frameRate.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let n = Double(parts[0]), let d = Double(parts[1]),
              n.isFinite, d.isFinite, n > 0, d > 0 else { return false }
        let interval = d / n
        guard interval.isFinite, interval > 0 else { return false }
        var first: Double?
        var previous: Double?
        var count = 0
        for line in text.split(separator: "\n") where line.hasPrefix("best_effort_timestamp_time=") {
            guard let timestamp = Double(line.dropFirst("best_effort_timestamp_time=".count)),
                  timestamp.isFinite else { return false }
            if first == nil { first = timestamp }
            // Matroska commonly rounds timestamps to milliseconds. Check against
            // the whole timeline so small per-frame deviations cannot accumulate.
            guard abs(timestamp - (first! + Double(count) * interval)) <= 0.0011,
                  previous.map({ timestamp > $0 }) ?? true else { return false }
            previous = timestamp
            count += 1
        }
        return count >= 2
    }
}
