import Foundation

public enum PerformanceTrend: String, Codable {
    case improving
    case deteriorating
    case unchanged
    case insufficientData

    public var label: String {
        switch self {
        case .improving: return "Faster"
        case .deteriorating: return "Performance regression"
        case .unchanged: return "Stable performance"
        case .insufficientData: return "Insufficient data"
        }
    }
}

public struct DurationStatistics: Encodable {
    public let sampleCount: Int
    public let median: Double?
    public let p95: Double?

    init(attempts: [TestResult], minimumRuns: Int) {
        let durations = attempts.compactMap { attempt -> Double? in
            guard attempt.status == .passed || attempt.status == .failed,
                  let duration = attempt.duration, duration.isFinite, duration >= 0 else { return nil }
            return duration
        }.sorted()
        sampleCount = durations.count
        guard durations.count >= minimumRuns else {
            median = nil
            p95 = nil
            return
        }
        let middle = durations.count / 2
        median = durations.count.isMultiple(of: 2)
            ? durations[middle - 1] / 2 + durations[middle] / 2
            : durations[middle]
        // Nearest-rank empirical 95th percentile.
        p95 = durations[Int(ceil(0.95 * Double(durations.count))) - 1]
    }
}

public struct PerformanceComparison: Encodable {
    public let previous: DurationStatistics
    public let current: DurationStatistics
    public let medianChangePercent: Double?
    public let p95ChangePercent: Double?
    public let trend: PerformanceTrend
}

struct PerformanceAnalyzer {
    let minimumRuns: Int
    let performanceThreshold: Double

    func compare(previous: [TestResult], current: [TestResult]) -> PerformanceComparison {
        let baseline = DurationStatistics(attempts: previous, minimumRuns: minimumRuns)
        let recent = DurationStatistics(attempts: current, minimumRuns: minimumRuns)
        let medianChange = percentChange(from: baseline.median, to: recent.median)
        let p95Change = percentChange(from: baseline.p95, to: recent.p95)
        let changes = [medianChange, p95Change].compactMap { $0 }
        let trend: PerformanceTrend
        if changes.isEmpty {
            trend = .insufficientData
        } else if changes.contains(where: { $0 > 0 && meetsThreshold($0, threshold: performanceThreshold) }) {
            trend = .deteriorating
        } else if changes.contains(where: { $0 < 0 && meetsThreshold($0, threshold: performanceThreshold) }) {
            trend = .improving
        } else {
            trend = .unchanged
        }
        return PerformanceComparison(
            previous: baseline, current: recent, medianChangePercent: medianChange,
            p95ChangePercent: p95Change, trend: trend
        )
    }

    private func percentChange(from previous: Double?, to current: Double?) -> Double? {
        guard let previous, let current else { return nil }
        if previous == 0 { return current == 0 ? 0 : nil }
        let change = (current - previous) / previous * 100
        return change.isFinite ? change : nil
    }
}
