import Foundation

public enum TestTrend: String, Codable, CaseIterable {
    case newlyFailing
    case deteriorating
    case recovered
    case improving
    case newTest
    case missingTest
    case unchanged
    case insufficientData

    public var label: String {
        switch self {
        case .newlyFailing: return "Newly failing"
        case .deteriorating: return "Deteriorating"
        case .recovered: return "Potentially recovered"
        case .improving: return "Improving"
        case .newTest: return "New test"
        case .missingTest: return "Missing test"
        case .unchanged: return "Stable trend"
        case .insufficientData: return "Insufficient data"
        }
    }
}

struct TrendAnalyzer {
    let minimumRuns: Int
    let failureRateThreshold: Double

    func classify(previous: OutcomeCounts?, current: OutcomeCounts?) -> TestTrend {
        guard let previous else { return .newTest }
        guard let current else { return .missingTest }
        guard previous.completed >= minimumRuns, current.completed >= minimumRuns,
              let previousRate = previous.failureRate, let currentRate = current.failureRate else {
            return .insufficientData
        }

        if previous.failed == 0 && current.failed > 0 { return .newlyFailing }
        if previous.failed > 0 && current.failed == 0 { return .recovered }
        let change = currentRate - previousRate
        if change > 0 && meetsThreshold(change, threshold: failureRateThreshold) { return .deteriorating }
        if change < 0 && meetsThreshold(change, threshold: failureRateThreshold) { return .improving }
        return .unchanged
    }
}

// Allow for rounding when a calculated change is exactly at the threshold.
func meetsThreshold(_ change: Double, threshold: Double) -> Bool {
    change != 0 && abs(change) + max(1, threshold) * 1e-12 >= threshold
}
