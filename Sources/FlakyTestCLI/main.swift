import Foundation
import FlakyTestDetector

private enum ReportFormat: String {
    case text
    case json
    case html
}

private struct CLIError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

private struct Options {
    static let help = """
    Swift Flaky Test Detector

    Usage: flaky-test-detector [options] <file> [<file> ...]

    Inputs:
      JSON test history, Xcode test-results JSON, or a .xcresult bundle.
      Results are grouped by recorded device, OS, test plan and configuration.

    Options:
      --min-runs <n>     Minimum completed attempts per test (default: 2).
      --format <format>  text, json or html (default: text).
      --output <file>    Write the report to a file (default: standard output).
      --html-stylesheet <file>
                         Write external CSS for HTML. Use --output when the
                         report and stylesheet are in different directories.
      --group-by-commit  Include commit SHA in the environment grouping.
      --commit-sha <sha> <file>
                         Assign a commit SHA to the specified input.
      --fail-on-flaky    Exit with status 1 when flaky tests are found.
      -h, --help         Show help.
      --                 Treat remaining arguments as input paths.

    Exit codes: 0 success, 1 flaky tests found (with --fail-on-flaky),
                2 invalid arguments or unreadable results.
    """

    var minimumRuns = 2
    var format = ReportFormat.text
    var output: String?
    var htmlStylesheet: String?
    var groupByCommit = false
    var failOnFlaky = false
    var inputs: [InputFile] = []
    var showHelp = false

    init(arguments: [String]) throws {
        var arguments = arguments.makeIterator()
        while let argument = arguments.next() {
            switch argument {
            case "-h", "--help":
                showHelp = true
                return
            case "--min-runs":
                guard let value = arguments.next(), let count = Int(value), count >= 2 else {
                    throw CLIError("--min-runs must be an integer of at least 2.")
                }
                minimumRuns = count
            case "--format":
                guard let value = arguments.next(), let format = ReportFormat(rawValue: value) else {
                    throw CLIError("--format must be text, json or html.")
                }
                self.format = format
            case "--html-stylesheet":
                guard let path = arguments.next(), !path.isEmpty else {
                    throw CLIError("--html-stylesheet requires a file path.")
                }
                htmlStylesheet = path
            case "--output":
                guard let path = arguments.next(), !path.isEmpty else {
                    throw CLIError("--output requires a file path.")
                }
                output = path
            case "--group-by-commit":
                groupByCommit = true
            case "--commit-sha":
                guard let sha = arguments.next(), !sha.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !sha.hasPrefix("-"), let path = arguments.next(), !path.hasPrefix("-"), !path.isEmpty else {
                    throw CLIError("--commit-sha requires a commit SHA followed by its input file.")
                }
                inputs.append(InputFile(path: path, commitSHA: sha))
            case "--fail-on-flaky":
                failOnFlaky = true
            case "--":
                while let path = arguments.next() { inputs.append(InputFile(path: path)) }
            default:
                guard !argument.hasPrefix("-") else {
                    throw CLIError("Unknown option: \(argument)")
                }
                inputs.append(InputFile(path: argument))
            }
        }
        guard !inputs.isEmpty else {
            throw CLIError("Provide at least one test results file. Run with --help for usage.")
        }
        guard htmlStylesheet == nil || format == .html else {
            throw CLIError("--html-stylesheet requires --format html.")
        }
    }
}

private struct InputFile {
    let path: String
    var commitSHA: String? = nil
}

private func percentage(_ value: Double?) -> String {
    guard let value else { return "n/a" }
    return String(format: "%.1f%%", value)
}

private func textReport(_ report: AnalysisReport) -> String {
    let outcomes = report.outcomes
    var lines = [
        "Swift Flaky Test Detector",
        "Tests: \(report.uniqueTestCount) | Groups: \(report.tests.count) | Attempts: \(outcomes.total) | Minimum runs: \(report.minimumRuns)",
        "Grouping: execution environment\(report.groupByCommit ? " and commit" : "")",
        "Passed: \(outcomes.passed) | Failed: \(outcomes.failed) | Skipped: \(outcomes.skipped) | Expected failures: \(outcomes.expectedFailure)",
        "Pass rate: \(percentage(outcomes.passRate)) | Failure rate: \(percentage(outcomes.failureRate))"
    ]

    for classification in Classification.allCases {
        let tests = report.tests.filter { $0.classification == classification }
        lines.append("\n\(classification.label) (\(tests.count))")
        for test in tests {
            let counts = test.outcomes
            lines.append("  \(test.testID)")
            if let environment = test.environment {
                lines.append("    \(environment.label)")
            }
            if !report.groupByCommit && !test.observedCommits.isEmpty {
                lines.append("    Observed commits: \(test.observedCommits.joined(separator: ", "))")
            }
            lines.append("    \(counts.passed) passed, \(counts.failed) failed, \(counts.skipped) skipped, \(counts.expectedFailure) expected failures | failure rate \(percentage(counts.failureRate))")
        }
    }
    return lines.joined(separator: "\n")
}

private func relativePath(to file: URL, from directory: URL) -> String {
    let destination = file.pathComponents
    let base = directory.pathComponents
    let common = zip(base, destination).prefix { $0.0 == $0.1 }.count
    return (Array(repeating: "..", count: base.count - common) + destination.dropFirst(common)).joined(separator: "/")
}

private func run() throws -> Int32 {
    let options = try Options(arguments: Array(CommandLine.arguments.dropFirst()))
    if options.showHelp {
        print(Options.help)
        return 0
    }

    let loader = ResultLoader()
    let analyzer = FlakinessAnalyzer(minimumRuns: options.minimumRuns, groupByCommit: options.groupByCommit)
    var results: [TestResult] = []
    var inputs: [HTMLReportInput] = []
    var loadedPaths: Set<URL> = []
    for input in options.inputs {
        let url = URL(fileURLWithPath: input.path).standardizedFileURL.resolvingSymlinksInPath()
        guard loadedPaths.insert(url).inserted else {
            throw CLIError("The same input file was provided more than once: \(input.path)")
        }
        let attempts = try loader.load(from: url, commitSHA: input.commitSHA)
        results.append(contentsOf: attempts)
        if options.format == .html {
            inputs.append(HTMLReportInput(name: url.lastPathComponent, report: analyzer.analyze(attempts)))
        }
    }
    let report = analyzer.analyze(results)
    let outputURL = options.output.map { URL(fileURLWithPath: $0).standardizedFileURL }
    if let outputURL, loadedPaths.contains(outputURL.resolvingSymlinksInPath()) {
        throw CLIError("The report cannot overwrite an input file.")
    }

    let rendered: String
    switch options.format {
    case .text:
        rendered = textReport(report)
    case .json:
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(report)
        rendered = String(decoding: data, as: UTF8.self)
    case .html:
        var stylesheetName: String?
        if let path = options.htmlStylesheet {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let resolved = url.resolvingSymlinksInPath()
            guard !loadedPaths.contains(resolved) else {
                throw CLIError("The stylesheet cannot overwrite an input file.")
            }
            guard resolved != outputURL?.resolvingSymlinksInPath() else {
                throw CLIError("The report and stylesheet must use different files.")
            }
            try HTMLReport.stylesheet.write(to: url, atomically: true, encoding: .utf8)
            stylesheetName = outputURL.map { relativePath(to: url, from: $0.deletingLastPathComponent()) }
                ?? url.lastPathComponent
        }
        rendered = HTMLReport.render(report, inputs: inputs, stylesheetName: stylesheetName)
    }
    if let outputURL {
        try (rendered + "\n").write(to: outputURL, atomically: true, encoding: .utf8)
    } else {
        print(rendered)
    }

    return options.failOnFlaky && report.flakyCount > 0 ? 1 : 0
}

do {
    exit(try run())
} catch {
    FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
    exit(2)
}
