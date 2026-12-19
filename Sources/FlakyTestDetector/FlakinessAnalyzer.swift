import Foundation

public enum Classification: String, Codable, CaseIterable {
    case flaky
    case consistentlyFailing
    case consistentlyPassing
    case insufficientData

    public var label: String {
        switch self {
        case .flaky: return "Flaky"
        case .consistentlyFailing: return "Consistently failing"
        case .consistentlyPassing: return "Consistently passing"
        case .insufficientData: return "Insufficient data"
        }
    }
}

public struct OutcomeCounts: Encodable {
    public let passed: Int
    public let failed: Int
    public let skipped: Int
    public let expectedFailure: Int
    public let total: Int
    public let completed: Int
    public let passRate: Double?
    public let failureRate: Double?

    init(results: [TestResult]) {
        let counts = Dictionary(grouping: results, by: \.status).mapValues(\.count)
        passed = counts[.passed, default: 0]
        failed = counts[.failed, default: 0]
        skipped = counts[.skipped, default: 0]
        expectedFailure = counts[.expectedFailure, default: 0]
        total = results.count
        completed = passed + failed
        passRate = completed == 0 ? nil : 100 * Double(passed) / Double(completed)
        failureRate = completed == 0 ? nil : 100 * Double(failed) / Double(completed)
    }
}

public struct TestSummary: Encodable {
    public let testID: String
    public let classification: Classification
    public let outcomes: OutcomeCounts
}

public struct AnalysisReport: Encodable {
    public let minimumRuns: Int
    public let outcomes: OutcomeCounts
    public let tests: [TestSummary]
    public let classificationCounts: [String: Int]

    init(minimumRuns: Int, outcomes: OutcomeCounts, tests: [TestSummary]) {
        self.minimumRuns = minimumRuns
        self.outcomes = outcomes
        self.tests = tests
        let distribution = Dictionary(grouping: tests, by: \.classification).mapValues(\.count)
        classificationCounts = Dictionary(uniqueKeysWithValues: Classification.allCases.map {
            ($0.rawValue, distribution[$0, default: 0])
        })
    }

    public var flakyCount: Int {
        count(.flaky)
    }

    public func count(_ classification: Classification) -> Int {
        classificationCounts[classification.rawValue, default: 0]
    }
}

public struct FlakinessAnalyzer {
    public let minimumRuns: Int

    public init(minimumRuns: Int = 2) {
        precondition(minimumRuns >= 2, "At least two completed runs are required.")
        self.minimumRuns = minimumRuns
    }

    public func analyze(_ results: [TestResult]) -> AnalysisReport {
        let summaries = Dictionary(grouping: results, by: \.testID).map { testID, attempts in
            let outcomes = OutcomeCounts(results: attempts)
            let classification: Classification
            if outcomes.completed < minimumRuns {
                classification = .insufficientData
            } else if outcomes.passed > 0 && outcomes.failed > 0 {
                classification = .flaky
            } else if outcomes.failed > 0 {
                classification = .consistentlyFailing
            } else {
                classification = .consistentlyPassing
            }
            return TestSummary(testID: testID, classification: classification, outcomes: outcomes)
        }

        let ordered = Classification.allCases.flatMap { classification in
            summaries.filter { $0.classification == classification }.sorted { $0.testID < $1.testID }
        }
        return AnalysisReport(minimumRuns: minimumRuns, outcomes: OutcomeCounts(results: results), tests: ordered)
    }
}
