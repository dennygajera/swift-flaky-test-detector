import Foundation
import XCTest
@testable import FlakyTestDetector

final class ResultLoaderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func input(_ text: String) throws -> URL {
        let url = directory.appendingPathComponent("results.json")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testRejectsInvalidJSONEmptyFileAndEmptyHistory() throws {
        for contents in ["{invalid", "", "[]"] {
            let url = try input(contents)
            XCTAssertThrowsError(try ResultLoader().load(from: url), "Unexpectedly accepted \(contents)")
        }
    }

    func testRejectsUnsupportedStatusAndMissingOrBlankIdentifier() throws {
        for contents in [
            #"[{"testID":"test","status":"unknown"}]"#,
            #"[{"status":"passed"}]"#,
            #"[{"testID":"  ","status":"passed"}]"#
        ] {
            let url = try input(contents)
            XCTAssertThrowsError(try ResultLoader().load(from: url))
        }
    }

    func testDecodesLegacyAndMetadataJSON() throws {
        let url = try input("""
        [
          {"testID":"legacy","status":"passed"},
          {"testID":"new","status":"failed","duration":0.56,"timestamp":"2025-06-01T12:00:00.125Z",
           "environment":{"deviceName":"iPhone 15","osVersion":"18.0","commitSHA":"abc","configuration":"Debug"}}
        ]
        """)
        let results = try ResultLoader().load(from: url)
        XCTAssertNil(results[0].environment)
        XCTAssertNil(results[0].duration)
        XCTAssertNil(results[0].timestamp)
        XCTAssertEqual(results[1].environment?.deviceName, "iPhone 15")
        XCTAssertEqual(results[1].environment?.osVersion, "18.0")
        XCTAssertEqual(results[1].environment?.commitSHA, "abc")
        XCTAssertEqual(results[1].environment?.configuration, "Debug")
        XCTAssertEqual(results[1].duration, 0.56)
        XCTAssertEqual(try XCTUnwrap(results[1].timestamp).timeIntervalSince1970, 1_748_779_200.125, accuracy: 0.001)
    }

    func testRejectsInvalidTimestampAndNegativeDuration() throws {
        for contents in [
            #"[{"testID":"test","status":"passed","timestamp":"yesterday"}]"#,
            #"[{"testID":"test","status":"passed","duration":-1}]"#
        ] {
            let url = try input(contents)
            XCTAssertThrowsError(try ResultLoader().load(from: url))
        }
    }

    func testSuppliedCommitFillsMissingMetadataAndRejectsConflicts() throws {
        let url = try input(#"[{"testID":"test","status":"passed","environment":{"deviceName":"iPhone 15"}}]"#)
        let result = try XCTUnwrap(ResultLoader().load(from: url, commitSHA: "abc").first)
        XCTAssertEqual(result.environment?.deviceName, "iPhone 15")
        XCTAssertEqual(result.environment?.commitSHA, "abc")
        let conflicting = try input(#"[{"testID":"test","status":"failed","environment":{"commitSHA":"def"}}]"#)
        XCTAssertThrowsError(try ResultLoader().load(from: conflicting, commitSHA: "abc"))
    }

    func testRealXcodeSingleRunFixturePreservesEnvironmentAndDuration() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "xcode-single-run", withExtension: "json", subdirectory: "Fixtures"))
        let results = try ResultLoader().load(from: url)
        XCTAssertEqual(results.count, 5)
        XCTAssertTrue(results.allSatisfy { $0.status == .passed && ($0.duration ?? 0) > 0 })
        XCTAssertTrue(results.allSatisfy { $0.environment?.deviceID == "example-mac-device" })
        XCTAssertEqual(results.first?.environment?.deviceName, "My Mac")
        XCTAssertEqual(results.first?.environment?.platform, "macOS")
        XCTAssertNotNil(results.first?.environment?.osVersion)
        XCTAssertEqual(results.first?.environment?.configuration, "Test Scheme Action")
        XCTAssertEqual(results.first?.environment?.testPlan, "FlakyTestDemo")
    }

    func testRealXcodeRepeatedRunFixtureCountsOnlyAttempts() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "xcode-repeated-run", withExtension: "json", subdirectory: "Fixtures"))
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let results = try ResultLoader().decodeXcodeResults(Data(contentsOf: url), timestamp: timestamp)
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(results.count, 12)
        XCTAssertEqual(report.uniqueTestCount, 6)
        XCTAssertEqual(report.count(.consistentlyPassing), 6)
        XCTAssertTrue(results.allSatisfy { $0.timestamp == timestamp && ($0.duration ?? 0) > 0 })
    }

    func testRealXcodeAmbiguousDestinationsAreRejected() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "xcode-ambiguous-destinations", withExtension: "json", subdirectory: "Fixtures"
        ))
        XCTAssertThrowsError(try ResultLoader().load(from: url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Ambiguous Xcode device"))
        }
    }

    func testXcodeDeviceAndConfigurationNodesPreserveDistinctIdentities() throws {
        let data = Data("""
        {
          "devices": [
            {"deviceId":"A", "deviceName":"iPhone 15", "modelName":"iPhone 15", "osVersion":"18.0", "platform":"iOS", "architecture":"arm64"},
            {"deviceId":"B", "deviceName":"iPhone 16", "modelName":"iPhone 16", "osVersion":"19.0", "platform":"iOS", "architecture":"arm64"}
          ],
          "testPlanConfigurations": [
            {"configurationId":"debug", "configurationName":"Debug"},
            {"configurationId":"release", "configurationName":"Release"}
          ],
          "testNodes": [
            {"nodeType":"Test Plan", "name":"AppPlan", "children":[
              {"nodeType":"Unit test bundle", "name":"AppTests", "children":[
                {"nodeType":"Test Case", "name":"testLogin()", "nodeIdentifier":"Suite/testLogin()", "result":"Failed", "children":[
                  {"nodeType":"Device", "name":"iPhone 15", "nodeIdentifier":"A", "children":[
                    {"nodeType":"Test Plan Configuration", "name":"Debug", "nodeIdentifier":"debug", "children":[
                      {"nodeType":"Repetition", "name":"1", "result":"Passed", "durationInSeconds":0.1},
                      {"nodeType":"Repetition", "name":"2", "result":"Passed", "durationInSeconds":0.2}
                    ]}
                  ]},
                  {"nodeType":"Device", "name":"iPhone 16", "nodeIdentifier":"B", "children":[
                    {"nodeType":"Test Plan Configuration", "name":"Debug", "nodeIdentifier":"debug", "children":[
                      {"nodeType":"Repetition", "name":"1", "result":"Failed"},
                      {"nodeType":"Repetition", "name":"2", "result":"Failed"}
                    ]},
                    {"nodeType":"Test Plan Configuration", "name":"Release", "nodeIdentifier":"release", "children":[
                      {"nodeType":"Repetition", "name":"1", "result":"Passed"},
                      {"nodeType":"Repetition", "name":"2", "result":"Passed"}
                    ]}
                  ]}
                ]}
              ]}
            ]}
          ]
        }
        """.utf8)
        let results = try ResultLoader().decodeXcodeResults(data)
        let report = FlakinessAnalyzer().analyze(results)
        XCTAssertEqual(results.count, 6)
        XCTAssertEqual(report.uniqueTestCount, 1)
        XCTAssertEqual(report.tests.count, 3)
        XCTAssertEqual(report.flakyCount, 0)
        let failed = try XCTUnwrap(report.tests.first { $0.classification == .consistentlyFailing })
        XCTAssertEqual(failed.environment?.deviceID, "B")
        XCTAssertEqual(failed.environment?.osVersion, "19.0")
        XCTAssertEqual(failed.environment?.configuration, "Debug")
        XCTAssertEqual(failed.environment?.testPlan, "AppPlan")
        XCTAssertEqual(failed.outcomes.failed, 2)
    }

    func testXcodeEnvironmentNodesCanAppearAboveTestCase() throws {
        let data = Data("""
        {"testNodes":[
          {"nodeType":"Device","name":"iPhone 15","nodeIdentifier":"A","children":[
            {"nodeType":"Test Plan Configuration","name":"Debug","nodeIdentifier":"debug","children":[
              {"nodeType":"Unit test bundle","name":"AppTests","children":[
                {"nodeType":"Test Case","name":"testLogin","result":"Passed"}
              ]}
            ]}
          ]}
        ]}
        """.utf8)
        let result = try XCTUnwrap(ResultLoader().decodeXcodeResults(data).first)
        XCTAssertEqual(result.environment?.deviceName, "iPhone 15")
        XCTAssertEqual(result.environment?.deviceID, "A")
        XCTAssertEqual(result.environment?.configuration, "Debug")
    }

    func testXcodeRejectsAmbiguousAggregateAcrossDevices() {
        let data = Data("""
        {"devices":[{"deviceId":"A","deviceName":"iPhone 15"},{"deviceId":"B","deviceName":"iPhone 16"}],
         "testNodes":[{"nodeType":"Test Case","name":"test","result":"Failed"}]}
        """.utf8)
        XCTAssertThrowsError(try ResultLoader().decodeXcodeResults(data))
    }

    func testXcodeRejectsUnsupportedResultStatus() {
        let data = Data(#"{"testNodes":[{"nodeType":"Test Case","name":"test","result":"unknown"}]}"#.utf8)
        XCTAssertThrowsError(try ResultLoader().decodeXcodeResults(data)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Unsupported Xcode result"))
        }
    }

    func testXcodeSharedDeviceIdentifierCanBeResolvedByExactOSDetails() throws {
        let data = Data("""
        {"devices":[
          {"deviceId":"A","deviceName":"iPhone 15","modelName":"iPhone 15","osVersion":"18.0"},
          {"deviceId":"A","deviceName":"iPhone 15","modelName":"iPhone 15","osVersion":"18.0.1"}
         ],
         "testNodes":[{"nodeType":"Test Case","name":"test","children":[
           {"nodeType":"Device","name":"iPhone 15","nodeIdentifier":"A","details":"iOS 18.0","result":"Passed"},
           {"nodeType":"Device","name":"iPhone 15","nodeIdentifier":"A","details":"iOS 18.0.1","result":"Failed"}
         ]}]
        }
        """.utf8)
        let results = try ResultLoader().decodeXcodeResults(data)
        XCTAssertEqual(results.map { $0.environment?.osVersion }, ["18.0", "18.0.1"])
        XCTAssertEqual(FlakinessAnalyzer().analyze(results).tests.count, 2)
    }
}
