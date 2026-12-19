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
}
