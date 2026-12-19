import Foundation
import XCTest
@testable import FlakyTestDetector

final class FlakyTestDetectorTests: XCTestCase {
    func testClassifiesRepeatedOutcomesAndCalculatesRates() {
        let results = [
            TestResult(testID: "flaky", status: .passed),
            TestResult(testID: "flaky", status: .failed),
            TestResult(testID: "passing", status: .passed),
            TestResult(testID: "passing", status: .passed),
            TestResult(testID: "failing", status: .failed),
            TestResult(testID: "failing", status: .failed),
            TestResult(testID: "new", status: .passed),
            TestResult(testID: "new", status: .skipped),
            TestResult(testID: "new", status: .expectedFailure)
        ]

        let report = FlakinessAnalyzer().analyze(results)

        XCTAssertEqual(report.tests.map(\.testID), ["flaky", "failing", "passing", "new"])
        XCTAssertEqual(report.tests.map(\.classification), [
            .flaky, .consistentlyFailing, .consistentlyPassing, .insufficientData
        ])
        XCTAssertEqual(report.flakyCount, 1)
        XCTAssertEqual(report.outcomes.total, 9)
        XCTAssertEqual(report.outcomes.completed, 7)
        XCTAssertEqual(report.outcomes.passed, 4)
        XCTAssertEqual(report.outcomes.failed, 3)
        XCTAssertEqual(try XCTUnwrap(report.outcomes.passRate), 400.0 / 7, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(report.outcomes.failureRate), 300.0 / 7, accuracy: 0.001)
    }

    func testMinimumRunsAppliesToCompletedAttempts() {
        let results = [
            TestResult(testID: "test", status: .passed),
            TestResult(testID: "test", status: .failed),
            TestResult(testID: "test", status: .skipped)
        ]
        let report = FlakinessAnalyzer(minimumRuns: 3).analyze(results)
        XCTAssertEqual(report.tests.first?.classification, .insufficientData)
        XCTAssertEqual(report.flakyCount, 0)
    }

    func testRatesAreUnavailableWhenOnlyIgnoredOutcomesExist() {
        let report = FlakinessAnalyzer().analyze([
            TestResult(testID: "test", status: .skipped),
            TestResult(testID: "test", status: .expectedFailure)
        ])
        XCTAssertNil(report.outcomes.passRate)
        XCTAssertNil(report.outcomes.failureRate)
        XCTAssertEqual(report.tests.first?.classification, .insufficientData)
    }

    func testDecodesCodableHistory() throws {
        let data = Data(#"[{"testID":"Suite/test","status":"passed"}]"#.utf8)
        let results = try JSONDecoder().decode([TestResult].self, from: data)
        XCTAssertEqual(results.first?.testID, "Suite/test")
        XCTAssertEqual(results.first?.status, .passed)
        XCTAssertThrowsError(try JSONDecoder().decode(
            [TestResult].self, from: Data(#"[{"testID":"Suite/test","status":"typo"}]"#.utf8)
        ))
    }

    func testXcodeRepetitionsDoNotDoubleCountAggregateOrDiagnosticNodes() throws {
        let data = Data("""
        {
          "testNodes": [
            {
              "name": "AppTests", "nodeType": "Unit test bundle",
              "children": [
                {
                  "name": "LoginTests", "nodeType": "Test Suite",
                  "children": [
                    {
                      "name": "testLogin()", "nodeIdentifier": "LoginTests/testLogin()",
                      "nodeType": "Test Case", "result": "Failed",
                      "children": [
                        {
                          "name": "Repetition 1", "nodeType": "Repetition", "result": "Failed",
                          "children": [
                            {"name": "Run", "nodeType": "Test Case Run", "result": "Failed",
                             "children": [{"name": "Assertion", "nodeType": "Failure Message"}]}
                          ]
                        },
                        {"name": "Repetition 2", "nodeType": "Repetition", "result": "Passed"}
                      ]
                    }
                  ]
                }
              ]
            }
          ]
        }
        """.utf8)

        let results = try ResultLoader().decodeXcodeResults(data)
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(report.tests.first?.testID, "AppTests/LoginTests/testLogin()")
        XCTAssertEqual(report.tests.first?.classification, .flaky)
    }

    func testXcodeTablesKeepParameterizedCasesSeparate() throws {
        let data = Data("""
        {"testNodes":[
          {"name":"AppTests","nodeType":"Unit test bundle","children":[
            {"name":"testValue","nodeIdentifier":"Suite/testValue","nodeType":"Test Case","children":[
              {"name":"value: 1","nodeType":"Arguments","result":"Passed"},
              {"name":"value: 2","nodeType":"Arguments","result":"Failed"}
            ]}
          ]}
        ]}
        """.utf8)

        let results = try ResultLoader().decodeXcodeResults(data)
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(report.tests.count, 2)
        XCTAssertEqual(report.flakyCount, 0)
    }
}
