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
        var counts: [TestStatus: Int] = [:]
        for result in results {
            counts[result.status, default: 0] += 1
        }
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

public struct TestGroupKey: Hashable {
    public let testID: String
    public let environment: TestEnvironment?

    init(testID: String, environment: TestEnvironment?) {
        self.testID = testID
        self.environment = environment
    }

    init(result: TestResult, includeCommit: Bool) {
        self.init(
            testID: result.testID,
            environment: result.environment?.groupingEnvironment(includeCommit: includeCommit)
        )
    }

    func precedes(_ other: TestGroupKey) -> Bool {
        if testID != other.testID { return testID < other.testID }
        return (environment?.sortValues ?? []).lexicographicallyPrecedes(other.environment?.sortValues ?? [])
    }
}

public struct TestSummary: Encodable {
    public let testID: String
    public let environment: TestEnvironment?
    public let classification: Classification
    public let outcomes: OutcomeCounts
    public let observedCommits: [String]
    public let firstExecution: Date?
    public let lastExecution: Date?
    public let averageDuration: Double?

    public var key: TestGroupKey {
        TestGroupKey(testID: testID, environment: environment)
    }

    init(key: TestGroupKey, classification: Classification, outcomes: OutcomeCounts, attempts: [TestResult]) {
        testID = key.testID
        environment = key.environment
        self.classification = classification
        self.outcomes = outcomes
        observedCommits = Set(attempts.compactMap { normalized($0.environment?.commitSHA) }).sorted()
        let timestamps = attempts.compactMap(\.timestamp)
        firstExecution = timestamps.min()
        lastExecution = timestamps.max()
        let durations = attempts.compactMap(\.duration)
        averageDuration = durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count)
    }
}

public struct AnalysisReport: Encodable {
    public let minimumRuns: Int
    public let groupByCommit: Bool
    public let uniqueTestCount: Int
    public let outcomes: OutcomeCounts
    public let tests: [TestSummary]
    public let classificationCounts: [String: Int]

    init(minimumRuns: Int, groupByCommit: Bool, outcomes: OutcomeCounts, tests: [TestSummary]) {
        self.minimumRuns = minimumRuns
        self.groupByCommit = groupByCommit
        uniqueTestCount = Set(tests.map(\.testID)).count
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
    public let groupByCommit: Bool

    public init(minimumRuns: Int = 2, groupByCommit: Bool = false) {
        precondition(minimumRuns >= 2, "At least two completed runs are required.")
        self.minimumRuns = minimumRuns
        self.groupByCommit = groupByCommit
    }

    public func analyze(_ results: [TestResult]) -> AnalysisReport {
        let groups = Dictionary(grouping: results) { result in
            TestGroupKey(result: result, includeCommit: groupByCommit)
        }
        let summaries = groups.map { key, attempts in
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
            return TestSummary(key: key, classification: classification, outcomes: outcomes, attempts: attempts)
        }

        let ordered = Classification.allCases.flatMap { classification in
            summaries.filter { $0.classification == classification }.sorted { $0.key.precedes($1.key) }
        }
        return AnalysisReport(
            minimumRuns: minimumRuns,
            groupByCommit: groupByCommit,
            outcomes: OutcomeCounts(results: results),
            tests: ordered
        )
    }
}
