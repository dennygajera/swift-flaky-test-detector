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
      Each file should contain results from the same code and test environment.

    Options:
      --min-runs <n>     Minimum completed attempts per test (default: 2).
      --format <format>  text, json or html (default: text).
      --html-stylesheet <file>
                         Write external CSS next to the HTML report (for CI).
      --fail-on-flaky    Exit with status 1 when flaky tests are found.
      -h, --help         Show help.
      --                 Treat remaining arguments as input paths.

    Exit codes: 0 success, 1 flaky tests found (with --fail-on-flaky),
                2 invalid arguments or unreadable results.
    """

    var minimumRuns = 2
    var format = ReportFormat.text
    var htmlStylesheet: String?
    var failOnFlaky = false
    var paths: [String] = []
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
            case "--fail-on-flaky":
                failOnFlaky = true
            case "--":
                while let path = arguments.next() { paths.append(path) }
            default:
                guard !argument.hasPrefix("-") else {
                    throw CLIError("Unknown option: \(argument)")
                }
                paths.append(argument)
            }
        }
        guard !paths.isEmpty else {
            throw CLIError("Provide at least one test results file. Run with --help for usage.")
        }
        guard htmlStylesheet == nil || format == .html else {
            throw CLIError("--html-stylesheet requires --format html.")
        }
    }
}

private func percentage(_ value: Double?) -> String {
    guard let value else { return "n/a" }
    return String(format: "%.1f%%", value)
}

private func printTextReport(_ report: AnalysisReport) {
    let outcomes = report.outcomes
    print("Swift Flaky Test Detector")
    print("Tests: \(report.tests.count) | Attempts: \(outcomes.total) | Minimum runs: \(report.minimumRuns)")
    print("Passed: \(outcomes.passed) | Failed: \(outcomes.failed) | Skipped: \(outcomes.skipped) | Expected failures: \(outcomes.expectedFailure)")
    print("Pass rate: \(percentage(outcomes.passRate)) | Failure rate: \(percentage(outcomes.failureRate))")

    for classification in Classification.allCases {
        let tests = report.tests.filter { $0.classification == classification }
        print("\n\(classification.label) (\(tests.count))")
        for test in tests {
            let counts = test.outcomes
            print("  \(test.testID)")
            print("    \(counts.passed) passed, \(counts.failed) failed, \(counts.skipped) skipped, \(counts.expectedFailure) expected failures | failure rate \(percentage(counts.failureRate))")
        }
    }
}

private func run() throws -> Int32 {
    let options = try Options(arguments: Array(CommandLine.arguments.dropFirst()))
    if options.showHelp {
        print(Options.help)
        return 0
    }

    let loader = ResultLoader()
    let analyzer = FlakinessAnalyzer(minimumRuns: options.minimumRuns)
    var results: [TestResult] = []
    var inputs: [HTMLReportInput] = []
    var loadedPaths: Set<URL> = []
    for path in options.paths {
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard loadedPaths.insert(url).inserted else {
            throw CLIError("The same input file was provided more than once: \(path)")
        }
        let attempts = try loader.load(from: url)
        results.append(contentsOf: attempts)
        if options.format == .html {
            inputs.append(HTMLReportInput(name: url.lastPathComponent, report: analyzer.analyze(attempts)))
        }
    }
    let report = analyzer.analyze(results)

    switch options.format {
    case .text:
        printTextReport(report)
    case .json:
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(report)
        print(String(decoding: data, as: UTF8.self))
    case .html:
        var stylesheetName: String?
        if let path = options.htmlStylesheet {
            let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            guard !loadedPaths.contains(url) else {
                throw CLIError("The stylesheet cannot overwrite an input file.")
            }
            try HTMLReport.stylesheet.write(to: url, atomically: true, encoding: .utf8)
            stylesheetName = url.lastPathComponent
        }
        print(HTMLReport.render(report, inputs: inputs, stylesheetName: stylesheetName))
    }

    return options.failOnFlaky && report.flakyCount > 0 ? 1 : 0
}

do {
    exit(try run())
} catch {
    FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
    exit(2)
}
