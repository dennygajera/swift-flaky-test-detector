import Foundation
import XCTest
@testable import FlakyTestDetector

final class ComparisonTests: XCTestCase {
    private func attempts(
        _ testID: String, passed: Int, failed: Int, environment: TestEnvironment? = nil,
        timestamp: Date? = nil, duration: Double? = nil
    ) -> [TestResult] {
        Array(repeating: TestResult(testID: testID, status: .passed, duration: duration,
                                    timestamp: timestamp, environment: environment), count: passed)
        + Array(repeating: TestResult(testID: testID, status: .failed, duration: duration,
                                      timestamp: timestamp, environment: environment), count: failed)
    }

    func testIllustrativeHistoricalTrendsAndPercentagePointChanges() throws {
        let baseline = attempts("Login", passed: 98, failed: 2)
            + attempts("Payment", passed: 60, failed: 40)
            + attempts("Profile", passed: 10, failed: 0)
            + attempts("Search", passed: 88, failed: 12)
            + attempts("Logout", passed: 75, failed: 25)
        let current = attempts("Login", passed: 65, failed: 35)
            + attempts("Payment", passed: 95, failed: 5)
            + attempts("Profile", passed: 0, failed: 10)
            + attempts("Search", passed: 87, failed: 13)
            + attempts("Logout", passed: 100, failed: 0)
        let report = ComparisonAnalyzer().compare(baseline: baseline, current: current)
        let tests = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.testID, $0) })
        XCTAssertEqual(tests["Login"]?.trend, .deteriorating)
        XCTAssertEqual(try XCTUnwrap(tests["Login"]?.failureRateChange), 33, accuracy: 0.0001)
        XCTAssertEqual(tests["Payment"]?.trend, .improving)
        XCTAssertEqual(try XCTUnwrap(tests["Payment"]?.failureRateChange), -35, accuracy: 0.0001)
        XCTAssertEqual(tests["Profile"]?.trend, .newlyFailing)
        XCTAssertNotNil(tests["Profile"]?.regression)
        XCTAssertEqual(tests["Search"]?.trend, .unchanged)
        XCTAssertEqual(try XCTUnwrap(tests["Search"]?.failureRateChange), 1, accuracy: 0.0001)
        XCTAssertEqual(tests["Logout"]?.trend, .recovered)
        XCTAssertEqual(report.regressionCount, 1)
        XCTAssertEqual(report.deteriorationCount, 2)
    }

    func testThresholdBoundaryAndNewFailuresRemainVisible() {
        let baseline = attempts("boundary", passed: 80, failed: 20)
            + attempts("newFailure", passed: 100, failed: 0)
        let current = attempts("boundary", passed: 75, failed: 25)
            + attempts("newFailure", passed: 99, failed: 1)
        let defaultReport = ComparisonAnalyzer().compare(baseline: baseline, current: current)
        XCTAssertEqual(defaultReport.count(.deteriorating), 1)
        XCTAssertEqual(defaultReport.count(.newlyFailing), 1)
        let strict = ComparisonAnalyzer(failureRateThreshold: 10).compare(baseline: baseline, current: current)
        XCTAssertEqual(strict.count(.unchanged), 1)
        XCTAssertEqual(strict.count(.newlyFailing), 1)
        XCTAssertEqual(strict.regressionCount, 0)
    }

    func testNewMissingAndInsufficientGroupsExcludeSkippedAttempts() throws {
        let baseline = attempts("missing", passed: 2, failed: 0)
            + attempts("insufficient", passed: 1, failed: 0)
            + [TestResult(testID: "insufficient", status: .skipped),
               TestResult(testID: "insufficient", status: .expectedFailure)]
        let current = attempts("new", passed: 2, failed: 0)
            + attempts("insufficient", passed: 0, failed: 2)
        let report = ComparisonAnalyzer().compare(baseline: baseline, current: current)
        let tests = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.testID, $0) })
        XCTAssertEqual(tests["missing"]?.trend, .missingTest)
        XCTAssertNil(tests["missing"]?.current)
        XCTAssertEqual(tests["new"]?.trend, .newTest)
        XCTAssertNil(tests["new"]?.previous)
        let insufficient = try XCTUnwrap(tests["insufficient"])
        XCTAssertEqual(insufficient.trend, .insufficientData)
        XCTAssertEqual(insufficient.previous?.total, 3)
        XCTAssertEqual(insufficient.previous?.completed, 1)
        XCTAssertEqual(report.regressionCount, 0)
    }

    func testComparisonMatchesAcrossCommitsButNeverAcrossDifferentEnvironments() throws {
        let old = TestEnvironment(deviceName: "iPhone 15", osVersion: "18", commitSHA: "old")
        let new = TestEnvironment(deviceName: "iPhone 15", osVersion: "18", commitSHA: "new")
        let different = TestEnvironment(deviceName: "iPhone 16", osVersion: "18", commitSHA: "new")
        let baseline = attempts("matched", passed: 2, failed: 0, environment: old)
            + attempts("different", passed: 2, failed: 0, environment: old)
        let current = attempts("matched", passed: 0, failed: 2, environment: new)
            + attempts("different", passed: 0, failed: 2, environment: different)
        let report = ComparisonAnalyzer(groupByCommit: true).compare(baseline: baseline, current: current)
        let matched = try XCTUnwrap(report.tests.first { $0.testID == "matched" })
        XCTAssertNotNil(matched.regression)
        XCTAssertNil(matched.environment?.commitSHA)
        XCTAssertEqual(matched.previousCommits, ["old"])
        XCTAssertEqual(matched.currentCommits, ["new"])
        XCTAssertEqual(report.count(.newTest), 1)
        XCTAssertEqual(report.count(.missingTest), 1)
        XCTAssertEqual(report.current.tests.first?.environment?.commitSHA, "new")
    }

    func testRegressionIdentifiesFirstObservedFailingCommitFromDates() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let baseline = attempts("test", passed: 10, failed: 0, environment: TestEnvironment(commitSHA: "abc123"), timestamp: start)
            + attempts("test", passed: 10, failed: 0, environment: TestEnvironment(commitSHA: "def456"), timestamp: start.addingTimeInterval(60))
        // Input order is deliberately reversed so only recorded dates determine attribution.
        let current = attempts("test", passed: 0, failed: 10, environment: TestEnvironment(commitSHA: "jkl012"), timestamp: start.addingTimeInterval(180))
            + attempts("test", passed: 0, failed: 10, environment: TestEnvironment(commitSHA: "ghi789"), timestamp: start.addingTimeInterval(120))
        let test = try XCTUnwrap(ComparisonAnalyzer().compare(baseline: baseline, current: current).tests.first)
        let finding = try XCTUnwrap(test.regression)
        XCTAssertEqual(finding.firstObservedFailingCommit, "ghi789")
        XCTAssertEqual(finding.firstObservedFailureAt, start.addingTimeInterval(120))
        XCTAssertEqual(test.previous?.failureRate, 0)
        XCTAssertEqual(test.current?.failureRate, 100)
    }

    func testRegressionAttributionRequiresCompleteStrictlyOrderedTimestamps() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let baseline = attempts("test", passed: 2, failed: 0, timestamp: start)
        let current = attempts("test", passed: 0, failed: 2, environment: TestEnvironment(commitSHA: "new"))
        let missing = try XCTUnwrap(ComparisonAnalyzer().compare(baseline: baseline, current: current).tests.first?.regression)
        XCTAssertNil(missing.firstObservedFailingCommit)
        XCTAssertNil(missing.firstObservedFailureAt)

        let earlier = attempts("test", passed: 0, failed: 2, environment: TestEnvironment(commitSHA: "new"), timestamp: start)
        let tied = try XCTUnwrap(ComparisonAnalyzer().compare(baseline: baseline, current: earlier).tests.first?.regression)
        XCTAssertNil(tied.firstObservedFailingCommit)
        XCTAssertNil(tied.firstObservedFailureAt)
    }

    func testEarliestFailureWithConflictingCommitsHasNoCommitAttribution() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let failure = start.addingTimeInterval(60)
        let baseline = attempts("test", passed: 2, failed: 0, timestamp: start)
        let current = attempts("test", passed: 0, failed: 1, environment: TestEnvironment(commitSHA: "abc"), timestamp: failure)
            + attempts("test", passed: 0, failed: 1, environment: TestEnvironment(commitSHA: "def"), timestamp: failure)
        let finding = try XCTUnwrap(ComparisonAnalyzer().compare(baseline: baseline, current: current).tests.first?.regression)
        XCTAssertEqual(finding.firstObservedFailureAt, failure)
        XCTAssertNil(finding.firstObservedFailingCommit)
    }

    func testPerformanceMedianAndP95AndPercentageChanges() throws {
        let baseline = [1.0, 2, 3, 4].map { TestResult(testID: "test", status: .passed, duration: $0) }
            + [TestResult(testID: "test", status: .skipped, duration: 100)]
        let current = [3.0, 4, 5, 6].map { TestResult(testID: "test", status: .passed, duration: $0) }
        let performance = try XCTUnwrap(ComparisonAnalyzer().compare(baseline: baseline, current: current).tests.first?.performance)
        XCTAssertEqual(performance.previous.sampleCount, 4)
        XCTAssertEqual(performance.previous.median, 2.5)
        XCTAssertEqual(performance.previous.p95, 4)
        XCTAssertEqual(performance.current.median, 4.5)
        XCTAssertEqual(performance.current.p95, 6)
        XCTAssertEqual(try XCTUnwrap(performance.medianChangePercent), 80, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(performance.p95ChangePercent), 50, accuracy: 0.0001)
        XCTAssertEqual(performance.trend, .deteriorating)
    }

    func testTailLatencyRegressionAndConfigurableThreshold() throws {
        let baseline = [1.0, 1, 1, 1, 1].map { TestResult(testID: "test", status: .passed, duration: $0) }
        let current = [1.0, 1, 1, 1, 2].map { TestResult(testID: "test", status: .passed, duration: $0) }
        let report = ComparisonAnalyzer().compare(baseline: baseline, current: current)
        let performance = try XCTUnwrap(report.tests.first?.performance)
        XCTAssertEqual(performance.medianChangePercent, 0)
        XCTAssertEqual(performance.p95ChangePercent, 100)
        XCTAssertEqual(report.performanceRegressionCount, 1)
        let loose = ComparisonAnalyzer(performanceThreshold: 110).compare(baseline: baseline, current: current)
        XCTAssertEqual(loose.performanceRegressionCount, 0)
    }

    func testPerformanceImprovementThresholdAndUnavailableDuration() throws {
        let baseline = attempts("fast", passed: 2, failed: 0, duration: 4)
            + attempts("boundary", passed: 2, failed: 0, duration: 1)
            + attempts("noDuration", passed: 2, failed: 0)
            + attempts("zero", passed: 2, failed: 0, duration: 0)
        let current = attempts("fast", passed: 2, failed: 0, duration: 2)
            + attempts("boundary", passed: 2, failed: 0, duration: 1.2)
            + attempts("noDuration", passed: 2, failed: 0, duration: 1)
            + attempts("zero", passed: 2, failed: 0, duration: 1)
        let report = ComparisonAnalyzer().compare(baseline: baseline, current: current)
        let tests = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.testID, $0.performance) })
        XCTAssertEqual(tests["fast"]?.trend, .improving)
        XCTAssertEqual(tests["fast"]?.medianChangePercent, -50)
        XCTAssertEqual(tests["boundary"]?.trend, .deteriorating)
        XCTAssertEqual(tests["noDuration"]?.trend, .insufficientData)
        XCTAssertEqual(tests["zero"]?.trend, .insufficientData)
        XCTAssertNil(tests["zero"]?.medianChangePercent)
    }
}
