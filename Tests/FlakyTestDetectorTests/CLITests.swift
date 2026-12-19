import Foundation
import XCTest

final class CLITests: XCTestCase {
    private var directory: URL!
    private var executable: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var location = Bundle(for: CLITests.self).bundleURL
        for _ in 0..<6 {
            let candidate = location.appendingPathComponent("flaky-test-detector")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                executable = candidate
                return
            }
            location.deleteLastPathComponent()
        }
        throw NSError(domain: "CLITests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not locate the built flaky-test-detector executable."
        ])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func input(_ name: String, _ contents: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func execute(_ arguments: [String]) throws -> (status: Int32, output: String, error: String) {
        let process = Process()
        let output = Pipe()
        let error = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = output
        process.standardError = error
        try process.run()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = error.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: outputData, as: UTF8.self), String(decoding: errorData, as: UTF8.self))
    }

    func testExitCodesForSuccessfulFlakyAndInvalidAnalysis() throws {
        let flaky = try input("flaky.json", #"[{"testID":"test","status":"passed"},{"testID":"test","status":"failed"}]"#)
        XCTAssertEqual(try execute([flaky.path]).status, 0)
        XCTAssertEqual(try execute(["--fail-on-flaky", flaky.path]).status, 1)
        XCTAssertEqual(try execute(["--format", "html", "--fail-on-flaky", flaky.path]).status, 1)
        let stable = try input("stable.json", #"[{"testID":"test","status":"passed"},{"testID":"test","status":"passed"}]"#)
        XCTAssertEqual(try execute(["--fail-on-flaky", stable.path]).status, 0)
        let invalid = try input("invalid.json", "not-json")
        XCTAssertEqual(try execute([invalid.path]).status, 2)
        XCTAssertEqual(try execute([]).status, 2)
        XCTAssertEqual(try execute(["--min-runs", "1", stable.path]).status, 2)
        XCTAssertEqual(try execute(["--help"]).status, 0)
    }

    func testDuplicateInputPathsAndSymlinksAreRejected() throws {
        let file = try input("results.json", #"[{"testID":"test","status":"passed"}]"#)
        let duplicate = try execute([file.path, "results.json"])
        XCTAssertEqual(duplicate.status, 2)
        XCTAssertTrue(duplicate.error.contains("same input file"))
        let alias = directory.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertEqual(try execute([file.path, alias.path]).status, 2)
    }

    func testCommitFlagGroupsFilesAndPreservesMetadata() throws {
        let first = try input("first.json", #"[{"testID":"test","status":"passed"},{"testID":"test","status":"passed"}]"#)
        let second = try input("second.json", #"[{"testID":"test","status":"failed"},{"testID":"test","status":"failed"}]"#)
        let run = try execute([
            "--format", "json", "--group-by-commit", "--fail-on-flaky",
            "--commit-sha", "abc", first.path, "--commit-sha", "def", second.path
        ])
        XCTAssertEqual(run.status, 0, run.error)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(run.output.utf8)) as? [String: Any])
        XCTAssertEqual(report["groupByCommit"] as? Bool, true)
        let tests = try XCTUnwrap(report["tests"] as? [[String: Any]])
        XCTAssertEqual(tests.count, 2)
        XCTAssertEqual(Set(tests.compactMap { ($0["environment"] as? [String: Any])?["commitSHA"] as? String }), ["abc", "def"])
        XCTAssertEqual(try execute(["--commit-sha", "abc"]).status, 2)
    }

    func testHTMLUsesEnvironmentGroupKeysAndEscapesAllUserText() throws {
        let first = try input("first<&.json", """
        [{"testID":"Suite/<script>alert(1)","status":"passed","environment":{"deviceName":"<img src=x>"}}]
        """)
        let second = try input("second.json", """
        [{"testID":"Suite/<script>alert(1)","status":"failed","environment":{"deviceName":"Other & Device"}}]
        """)
        let run = try execute(["--format", "html", first.path, second.path])
        XCTAssertEqual(run.status, 0, run.error)
        XCTAssertFalse(run.output.contains("<script>"))
        XCTAssertFalse(run.output.contains("<img src=x>"))
        XCTAssertTrue(run.output.contains("&lt;script&gt;"))
        XCTAssertTrue(run.output.contains("&lt;img src=x&gt;"))
        XCTAssertTrue(run.output.contains("Other &amp; Device"))
        XCTAssertTrue(run.output.contains("first&lt;&amp;.json"))
        XCTAssertTrue(run.output.contains("Not run"))
        XCTAssertTrue(run.output.contains("2 groups"))
    }

    func testHTMLStylesheetLinksToDifferentDirectory() throws {
        let file = try input("results.json", #"[{"testID":"test","status":"passed"}]"#)
        let reports = directory.appendingPathComponent("reports")
        let assets = directory.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let html = reports.appendingPathComponent("report.html")
        let css = assets.appendingPathComponent("report #.css")
        let run = try execute([
            "--format", "html", "--output", html.path, "--html-stylesheet", css.path, file.path
        ])
        XCTAssertEqual(run.status, 0, run.error)
        XCTAssertTrue(run.output.isEmpty)
        let content = try String(contentsOf: html, encoding: .utf8)
        XCTAssertTrue(content.contains("href=\"../assets/report%20%23.css\""))
        XCTAssertFalse(content.contains("<style>"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: css.path))
    }

    func testReportAndStylesheetCannotOverwriteInputOrEachOther() throws {
        let file = try input("results.json", #"[{"testID":"test","status":"passed"}]"#)
        let other = directory.appendingPathComponent("report.html")
        XCTAssertEqual(try execute(["--output", file.path, file.path]).status, 2)
        XCTAssertEqual(try execute(["--format", "html", "--html-stylesheet", file.path, file.path]).status, 2)
        XCTAssertEqual(try execute(["--format", "html", "--output", other.path, "--html-stylesheet", other.path, file.path]).status, 2)
    }

    func testComparisonBaselineRepeatedAndCommitAttribution() throws {
        let old1 = try input("old1.json", #"[{"testID":"test","status":"passed","timestamp":"2026-01-01T10:00:00Z"}]"#)
        let old2 = try input("old2.json", #"[{"testID":"test","status":"passed","timestamp":"2026-01-02T10:00:00Z"}]"#)
        let new1 = try input("new1.json", #"[{"testID":"test","status":"failed","timestamp":"2026-01-03T10:00:00Z"}]"#)
        let new2 = try input("new2.json", #"[{"testID":"test","status":"failed","timestamp":"2026-01-04T10:00:00Z"}]"#)
        let run = try execute([
            "--format", "json", "--baseline-commit-sha", "abc123", old1.path,
            "--baseline-commit-sha", "def456", old2.path,
            "--commit-sha", "jkl012", new2.path, "--commit-sha", "ghi789", new1.path
        ])
        XCTAssertEqual(run.status, 0, run.error)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(run.output.utf8)) as? [String: Any])
        XCTAssertEqual(report["regressionCount"] as? Int, 1)
        let tests = try XCTUnwrap(report["tests"] as? [[String: Any]])
        let finding = try XCTUnwrap(tests.first?["regression"] as? [String: Any])
        XCTAssertEqual(finding["firstObservedFailingCommit"] as? String, "ghi789")
        XCTAssertEqual(finding["firstObservedFailureAt"] as? String, "2026-01-03T10:00:00Z")
    }

    func testComparisonCIGatesAndReportStillWrittenOnFailure() throws {
        let baseline = try input("baseline.json", #"[{"testID":"test","status":"passed","duration":1},{"testID":"test","status":"passed","duration":1}]"#)
        let current = try input("current.json", #"[{"testID":"test","status":"failed","duration":3},{"testID":"test","status":"failed","duration":3}]"#)
        let report = directory.appendingPathComponent("comparison.json")
        XCTAssertEqual(try execute(["--baseline", baseline.path, current.path]).status, 0)
        for gate in ["--fail-on-regression", "--fail-on-deterioration", "--fail-on-performance-regression"] {
            let run = try execute(["--baseline", baseline.path, current.path, gate, "--format", "json", "--output", report.path])
            XCTAssertEqual(run.status, 1, run.error)
            XCTAssertTrue(FileManager.default.fileExists(atPath: report.path))
        }
        let mixed = try input("mixed.json", #"[{"testID":"test","status":"passed","duration":1},{"testID":"test","status":"failed","duration":1}]"#)
        XCTAssertEqual(try execute(["--baseline", baseline.path, mixed.path, "--fail-on-regression"]).status, 0)
        XCTAssertEqual(try execute(["--baseline", baseline.path, mixed.path, "--fail-on-deterioration"]).status, 1)
        XCTAssertEqual(try execute(["--baseline", mixed.path, baseline.path, "--fail-on-flaky"]).status, 0)
        XCTAssertEqual(try execute(["--baseline", baseline.path, current.path, "--fail-on-performance-regression", "--performance-threshold", "300"]).status, 0)
    }

    func testComparisonRejectsInvalidOptionsAndDuplicateInputs() throws {
        let baseline = try input("baseline.json", #"[{"testID":"test","status":"passed"}]"#)
        let current = try input("current.json", #"[{"testID":"test","status":"failed"}]"#)
        for arguments in [
            ["--baseline", baseline.path, baseline.path],
            ["--baseline", baseline.path, current.path, "--failure-rate-threshold", "101"],
            ["--baseline", baseline.path, current.path, "--performance-threshold", "nan"],
            ["--baseline", baseline.path, current.path, "--performance-threshold", "-1"],
            ["--fail-on-regression", current.path],
            ["--failure-rate-threshold", "5", current.path],
            ["--baseline", baseline.path],
            ["--baseline", "--format", "json", current.path]
        ] {
            XCTAssertEqual(try execute(arguments).status, 2, arguments.joined(separator: " "))
        }
    }

    func testComparisonHTMLIsEscapedAndExternalStylesheetWorks() throws {
        let previous = try input("previous.json", """
        [{"testID":"Suite/<script>","status":"passed","duration":1,"environment":{"deviceName":"<img src=x>"}},
         {"testID":"Suite/<script>","status":"passed","duration":1,"environment":{"deviceName":"<img src=x>"}}]
        """)
        let current = try input("current.json", """
        [{"testID":"Suite/<script>","status":"failed","duration":3,"environment":{"deviceName":"<img src=x>"}},
         {"testID":"Suite/<script>","status":"failed","duration":3,"environment":{"deviceName":"<img src=x>"}}]
        """)
        let reports = directory.appendingPathComponent("reports")
        let assets = directory.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let html = reports.appendingPathComponent("comparison.html")
        let css = assets.appendingPathComponent("comparison #.css")
        let run = try execute(["--baseline", previous.path, current.path, "--format", "html",
                               "--output", html.path, "--html-stylesheet", css.path])
        XCTAssertEqual(run.status, 0, run.error)
        let content = try String(contentsOf: html, encoding: .utf8)
        XCTAssertTrue(content.contains("Historical comparison"))
        XCTAssertTrue(content.contains("Potential regression"))
        XCTAssertTrue(content.contains("Execution performance"))
        XCTAssertTrue(content.contains("&lt;script&gt;"))
        XCTAssertTrue(content.contains("&lt;img src=x&gt;"))
        XCTAssertFalse(content.contains("<script>"))
        XCTAssertTrue(content.contains("href=\"../assets/comparison%20%23.css\""))
        XCTAssertTrue(try String(contentsOf: css, encoding: .utf8).contains(".comparison-table"))
    }
}
