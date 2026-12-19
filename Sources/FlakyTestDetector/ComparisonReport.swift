import Foundation

public struct TestComparison: Encodable {
    public let testID: String
    public let environment: TestEnvironment?
    public let previous: OutcomeCounts?
    public let current: OutcomeCounts?
    public let failureRateChange: Double?
    public let trend: TestTrend
    public let regression: RegressionFinding?
    public let performance: PerformanceComparison
    public let previousCommits: [String]
    public let currentCommits: [String]

    public var key: TestGroupKey {
        TestGroupKey(testID: testID, environment: environment)
    }
}

public struct ComparisonReport: Encodable {
    public let minimumRuns: Int
    public let failureRateThreshold: Double
    public let performanceThreshold: Double
    public let baseline: AnalysisReport
    public let current: AnalysisReport
    public let tests: [TestComparison]
    public let trendCounts: [String: Int]
    public let regressionCount: Int
    public let performanceRegressionCount: Int
    public let deteriorationCount: Int

    init(minimumRuns: Int, failureRateThreshold: Double, performanceThreshold: Double,
         baseline: AnalysisReport, current: AnalysisReport, tests: [TestComparison]) {
        self.minimumRuns = minimumRuns
        self.failureRateThreshold = failureRateThreshold
        self.performanceThreshold = performanceThreshold
        self.baseline = baseline
        self.current = current
        self.tests = tests
        let distribution = Dictionary(grouping: tests, by: \.trend).mapValues(\.count)
        trendCounts = Dictionary(uniqueKeysWithValues: TestTrend.allCases.map {
            ($0.rawValue, distribution[$0, default: 0])
        })
        regressionCount = tests.filter { $0.regression != nil }.count
        performanceRegressionCount = tests.filter { $0.performance.trend == .deteriorating }.count
        deteriorationCount = distribution[.deteriorating, default: 0] + distribution[.newlyFailing, default: 0]
    }

    public func count(_ trend: TestTrend) -> Int {
        trendCounts[trend.rawValue, default: 0]
    }
}

public struct ComparisonAnalyzer {
    public static let defaultFailureRateThreshold = 5.0
    public static let defaultPerformanceThreshold = 20.0

    public let minimumRuns: Int
    public let failureRateThreshold: Double
    public let performanceThreshold: Double
    public let groupByCommit: Bool

    public init(
        minimumRuns: Int = 2,
        failureRateThreshold: Double = defaultFailureRateThreshold,
        performanceThreshold: Double = defaultPerformanceThreshold,
        groupByCommit: Bool = false
    ) {
        precondition(minimumRuns >= 2)
        precondition(failureRateThreshold.isFinite && (0...100).contains(failureRateThreshold))
        precondition(performanceThreshold.isFinite && performanceThreshold >= 0)
        self.minimumRuns = minimumRuns
        self.failureRateThreshold = failureRateThreshold
        self.performanceThreshold = performanceThreshold
        self.groupByCommit = groupByCommit
    }

    public func compare(baseline: [TestResult], current: [TestResult]) -> ComparisonReport {
        // Match environments across revisions. Commit grouping still applies to
        // the baseline/current stability reports, including the CI flaky gate.
        let previousGroups = Dictionary(grouping: baseline) { TestGroupKey(result: $0, includeCommit: false) }
        let currentGroups = Dictionary(grouping: current) { TestGroupKey(result: $0, includeCommit: false) }
        let keys = Set(previousGroups.keys).union(currentGroups.keys)
        let trendAnalyzer = TrendAnalyzer(minimumRuns: minimumRuns, failureRateThreshold: failureRateThreshold)
        let performanceAnalyzer = PerformanceAnalyzer(minimumRuns: minimumRuns, performanceThreshold: performanceThreshold)
        let regressionDetector = RegressionDetector()
        let stabilityAnalyzer = FlakinessAnalyzer(minimumRuns: minimumRuns, groupByCommit: groupByCommit)

        let comparisons = keys.map { key in
            let previousAttempts = previousGroups[key]
            let currentAttempts = currentGroups[key]
            let previous = previousAttempts.map(OutcomeCounts.init(results:))
            let recent = currentAttempts.map(OutcomeCounts.init(results:))
            let trend = trendAnalyzer.classify(previous: previous, current: recent)
            let difference: Double?
            if let oldRate = previous?.failureRate, let newRate = recent?.failureRate {
                difference = newRate - oldRate
            } else {
                difference = nil
            }
            // Regression requires a previously passing group and a consistently
            // failing current group, with the minimum completed sample in each.
            let regression = trend == .newlyFailing && recent?.passed == 0
                ? regressionDetector.detect(previous: previousAttempts ?? [], current: currentAttempts ?? [])
                : nil
            return TestComparison(
                testID: key.testID, environment: key.environment,
                previous: previous, current: recent, failureRateChange: difference,
                trend: trend, regression: regression,
                performance: performanceAnalyzer.compare(previous: previousAttempts ?? [], current: currentAttempts ?? []),
                previousCommits: commits(in: previousAttempts ?? []), currentCommits: commits(in: currentAttempts ?? [])
            )
        }.sorted { first, second in
            if (first.regression != nil) != (second.regression != nil) { return first.regression != nil }
            let firstRank = TestTrend.allCases.firstIndex(of: first.trend) ?? 0
            let secondRank = TestTrend.allCases.firstIndex(of: second.trend) ?? 0
            return firstRank == secondRank ? first.key.precedes(second.key) : firstRank < secondRank
        }

        return ComparisonReport(
            minimumRuns: minimumRuns, failureRateThreshold: failureRateThreshold,
            performanceThreshold: performanceThreshold, baseline: stabilityAnalyzer.analyze(baseline),
            current: stabilityAnalyzer.analyze(current), tests: comparisons
        )
    }

    private func commits(in results: [TestResult]) -> [String] {
        Set(results.compactMap { normalized($0.environment?.commitSHA) }).sorted()
    }
}
