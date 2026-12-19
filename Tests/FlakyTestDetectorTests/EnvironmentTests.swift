import Foundation
import XCTest
@testable import FlakyTestDetector

final class EnvironmentTests: XCTestCase {
    func testDifferentDevicesDoNotCreateFlakiness() {
        let first = TestEnvironment(deviceName: "iPhone 15", osVersion: "18.0", configuration: "Debug")
        let second = TestEnvironment(deviceName: "iPhone 16", osVersion: "18.0", configuration: "Debug")
        let passing = Array(repeating: TestResult(testID: "testLogin", status: .passed, environment: first), count: 100)
        let failing = Array(repeating: TestResult(testID: "testLogin", status: .failed, environment: second), count: 100)

        let report = FlakinessAnalyzer().analyze(passing + failing)

        XCTAssertEqual(report.uniqueTestCount, 1)
        XCTAssertEqual(report.tests.count, 2)
        XCTAssertEqual(report.flakyCount, 0)
        XCTAssertEqual(report.outcomes.failureRate, 50)
        XCTAssertEqual(report.tests.map(\.classification), [.consistentlyFailing, .consistentlyPassing])
        XCTAssertEqual(report.tests.map { $0.environment?.deviceName }, ["iPhone 16", "iPhone 15"])
    }

    func testOSConfigurationAndUnknownEnvironmentRemainSeparate() {
        let environments = [
            TestEnvironment(deviceName: "iPhone 16", osVersion: "18.0", configuration: "Debug"),
            TestEnvironment(deviceName: "iPhone 16", osVersion: "19.0", configuration: "Debug"),
            TestEnvironment(deviceName: "iPhone 16", osVersion: "18.0", configuration: "Release"),
            TestEnvironment()
        ]
        let results = environments.enumerated().flatMap { index, environment in
            Array(repeating: TestResult(
                testID: "test", status: index == 0 ? .failed : .passed, environment: environment
            ), count: 2)
        }
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(report.tests.count, 4)
        XCTAssertEqual(report.flakyCount, 0)
        XCTAssertEqual(report.count(.consistentlyFailing), 1)
        XCTAssertEqual(report.count(.consistentlyPassing), 3)
        XCTAssertTrue(report.tests.contains { $0.environment == nil })
    }

    func testFlakinessWithinIdenticalEnvironmentAndCommit() {
        let environment = TestEnvironment(deviceName: "iPhone 16", osVersion: "18.0", commitSHA: "abc", configuration: "Debug")
        let report = FlakinessAnalyzer(groupByCommit: true).analyze([
            TestResult(testID: "test", status: .passed, environment: environment),
            TestResult(testID: "test", status: .failed, environment: environment)
        ])
        XCTAssertEqual(report.flakyCount, 1)
        XCTAssertEqual(report.tests.first?.environment, environment)
    }

    func testCommitGroupingIsOptionalAndUnknownCommitsAreSeparate() {
        let results = [
            TestResult(testID: "test", status: .passed, environment: TestEnvironment(commitSHA: "abc")),
            TestResult(testID: "test", status: .passed, environment: TestEnvironment(commitSHA: "abc")),
            TestResult(testID: "test", status: .failed, environment: TestEnvironment(commitSHA: "def")),
            TestResult(testID: "test", status: .failed, environment: TestEnvironment(commitSHA: "def")),
            TestResult(testID: "test", status: .passed)
        ]
        let combined = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(combined.flakyCount, 1)
        XCTAssertEqual(combined.tests.first?.observedCommits, ["abc", "def"])

        let grouped = FlakinessAnalyzer(groupByCommit: true).analyze(results)
        XCTAssertEqual(grouped.tests.count, 3)
        XCTAssertEqual(grouped.flakyCount, 0)
        XCTAssertEqual(grouped.count(.consistentlyFailing), 1)
        XCTAssertEqual(grouped.count(.consistentlyPassing), 1)
        XCTAssertEqual(grouped.count(.insufficientData), 1)
    }

    func testSummariesPreserveExecutionDateAndDuration() {
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let last = first.addingTimeInterval(60)
        let report = FlakinessAnalyzer().analyze([
            TestResult(testID: "test", status: .passed, duration: 1, timestamp: first),
            TestResult(testID: "test", status: .failed, duration: 3, timestamp: last),
            TestResult(testID: "test", status: .skipped)
        ])
        XCTAssertEqual(report.tests.first?.firstExecution, first)
        XCTAssertEqual(report.tests.first?.lastExecution, last)
        XCTAssertEqual(report.tests.first?.averageDuration, 2)
    }

    func testLargeDatasetMaintainsCorrectGroupCounts() {
        let first = TestEnvironment(deviceName: "iPhone 15")
        let second = TestEnvironment(deviceName: "iPhone 16")
        var results: [TestResult] = []
        results.reserveCapacity(100_000)
        for index in 0..<1_000 {
            for _ in 0..<50 {
                results.append(TestResult(testID: "test\(index)", status: .passed, environment: first))
                results.append(TestResult(testID: "test\(index)", status: .failed, environment: second))
            }
        }
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(report.outcomes.total, 100_000)
        XCTAssertEqual(report.uniqueTestCount, 1_000)
        XCTAssertEqual(report.tests.count, 2_000)
        XCTAssertEqual(report.count(.consistentlyPassing), 1_000)
        XCTAssertEqual(report.count(.consistentlyFailing), 1_000)
        XCTAssertEqual(report.flakyCount, 0)
    }
}
