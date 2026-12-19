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
      --baseline <file>  Compare historical input with current input (repeatable).
      --baseline-commit-sha <sha> <file>
                         Assign a commit SHA to a baseline input.
      --failure-rate-threshold <pp>
                         Trend threshold in percentage points (default: 5).
      --performance-threshold <percent>
                         Median and P95 duration change threshold (default: 20).
      --fail-on-flaky    Exit with status 1 when flaky tests are found.
      --fail-on-regression
                         Exit with status 1 for a potential functional regression.
      --fail-on-deterioration
                         Exit with status 1 for worsening reliability or new failures.
      --fail-on-performance-regression
                         Exit with status 1 for a median or P95 duration regression.
      -h, --help         Show help.
      --                 Treat remaining arguments as input paths.

    Exit codes: 0 success, 1 an enabled CI failure condition was detected,
                2 invalid arguments or unreadable results.
    """

    var minimumRuns = 2
    var format = ReportFormat.text
    var output: String?
    var htmlStylesheet: String?
    var groupByCommit = false
    var failOnFlaky = false
    var failOnRegression = false
    var failOnDeterioration = false
    var failOnPerformanceRegression = false
    var failureRateThreshold: Double?
    var performanceThreshold: Double?
    var baselineInputs: [InputFile] = []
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
            case "--commit-sha", "--baseline-commit-sha":
                guard let sha = arguments.next(), !sha.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !sha.hasPrefix("-"), let path = arguments.next(), !path.hasPrefix("-"), !path.isEmpty else {
                    throw CLIError("\(argument) requires a commit SHA followed by its input file.")
                }
                let input = InputFile(path: path, commitSHA: sha)
                if argument == "--baseline-commit-sha" {
                    baselineInputs.append(input)
                } else {
                    inputs.append(input)
                }
            case "--baseline":
                guard let path = arguments.next(), !path.isEmpty, !path.hasPrefix("-") else {
                    throw CLIError("--baseline requires a baseline results file.")
                }
                baselineInputs.append(InputFile(path: path))
            case "--failure-rate-threshold":
                guard let value = arguments.next(), let threshold = Double(value),
                      threshold.isFinite, (0...100).contains(threshold) else {
                    throw CLIError("--failure-rate-threshold must be between 0 and 100 percentage points.")
                }
                failureRateThreshold = threshold
            case "--performance-threshold":
                guard let value = arguments.next(), let threshold = Double(value),
                      threshold.isFinite, threshold >= 0 else {
                    throw CLIError("--performance-threshold must be a nonnegative percentage.")
                }
                performanceThreshold = threshold
            case "--fail-on-flaky":
                failOnFlaky = true
            case "--fail-on-regression":
                failOnRegression = true
            case "--fail-on-deterioration":
                failOnDeterioration = true
            case "--fail-on-performance-regression":
                failOnPerformanceRegression = true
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
        let hasComparisonOptions = failOnRegression || failOnDeterioration || failOnPerformanceRegression
            || failureRateThreshold != nil || performanceThreshold != nil
        guard !hasComparisonOptions || !baselineInputs.isEmpty else {
            throw CLIError("Comparison thresholds and regression/deterioration gates require --baseline.")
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

private func comparisonTextReport(_ report: ComparisonReport) -> String {
    var lines = [
        "Swift Flaky Test Detector — Historical comparison",
        "Baseline: \(report.baseline.outcomes.total) attempts | Current: \(report.current.outcomes.total) attempts",
        "Groups: \(report.tests.count) | Potential regressions: \(report.regressionCount) | Deteriorating: \(report.deteriorationCount) | Recovered: \(report.count(.recovered)) | Performance regressions: \(report.performanceRegressionCount)",
        "Thresholds: \(report.failureRateThreshold) pp failure rate, \(report.performanceThreshold)% median/P95 duration"
    ]
    for test in report.tests {
        let label = test.regression != nil ? "Potential regression" : test.trend.label
        lines.append("\n\(test.testID) — \(label)")
        if let environment = test.environment { lines.append("  \(environment.label)") }
        if !test.previousCommits.isEmpty {
            lines.append("  Baseline commits: \(test.previousCommits.joined(separator: ", "))")
        }
        if !test.currentCommits.isEmpty {
            lines.append("  Current commits: \(test.currentCommits.joined(separator: ", "))")
        }
        lines.append("  Previous failure rate: \(percentage(test.previous?.failureRate)) (\(test.previous?.total ?? 0) attempts)")
        lines.append("  Current failure rate: \(percentage(test.current?.failureRate)) (\(test.current?.total ?? 0) attempts)")
        if let change = test.failureRateChange {
            lines.append("  Change: \(String(format: "%+.1f", change)) pp")
        }
        if let regression = test.regression {
            lines.append("  First observed failing commit: \(regression.firstObservedFailingCommit ?? "unavailable")")
            if let date = regression.firstObservedFailureAt {
                lines.append("  First observed failure: \(date.ISO8601Format())")
            }
        }
        let performance = test.performance
        if performance.previous.sampleCount > 0 || performance.current.sampleCount > 0 {
            let oldMedian = performance.previous.median.map { String(format: "%.3g s", $0) } ?? "n/a"
            let newMedian = performance.current.median.map { String(format: "%.3g s", $0) } ?? "n/a"
            let oldP95 = performance.previous.p95.map { String(format: "%.3g s", $0) } ?? "n/a"
            let newP95 = performance.current.p95.map { String(format: "%.3g s", $0) } ?? "n/a"
            let medianChange = performance.medianChangePercent.map { String(format: "%+.1f%%", $0) } ?? "n/a"
            let p95Change = performance.p95ChangePercent.map { String(format: "%+.1f%%", $0) } ?? "n/a"
            lines.append("  Performance: \(performance.trend.label) | median \(oldMedian) → \(newMedian) (\(medianChange)) | P95 \(oldP95) → \(newP95) (\(p95Change)) | samples \(performance.previous.sampleCount) → \(performance.current.sampleCount)")
        }
    }
    return lines.joined(separator: "\n")
}

private func loadInputs(
    _ files: [InputFile], analyzer: FlakinessAnalyzer, includeHistory: Bool, loadedPaths: inout Set<URL>
) throws -> (results: [TestResult], history: [HTMLReportInput]) {
    let loader = ResultLoader()
    var results: [TestResult] = []
    var history: [HTMLReportInput] = []
    for input in files {
        let url = URL(fileURLWithPath: input.path).standardizedFileURL.resolvingSymlinksInPath()
        guard loadedPaths.insert(url).inserted else {
            throw CLIError("The same input file was provided more than once: \(input.path)")
        }
        let attempts = try loader.load(from: url, commitSHA: input.commitSHA)
        results.append(contentsOf: attempts)
        if includeHistory {
            history.append(HTMLReportInput(name: url.lastPathComponent, report: analyzer.analyze(attempts)))
        }
    }
    return (results, history)
}

private func run() throws -> Int32 {
    let options = try Options(arguments: Array(CommandLine.arguments.dropFirst()))
    if options.showHelp {
        print(Options.help)
        return 0
    }

    let analyzer = FlakinessAnalyzer(minimumRuns: options.minimumRuns, groupByCommit: options.groupByCommit)
    var loadedPaths: Set<URL> = []
    let input = try loadInputs(
        options.inputs, analyzer: analyzer,
        includeHistory: options.format == .html && options.baselineInputs.isEmpty,
        loadedPaths: &loadedPaths
    )
    let comparison: ComparisonReport?
    if options.baselineInputs.isEmpty {
        comparison = nil
    } else {
        let baseline = try loadInputs(options.baselineInputs, analyzer: analyzer, includeHistory: false, loadedPaths: &loadedPaths)
        comparison = ComparisonAnalyzer(
            minimumRuns: options.minimumRuns,
            failureRateThreshold: options.failureRateThreshold ?? ComparisonAnalyzer.defaultFailureRateThreshold,
            performanceThreshold: options.performanceThreshold ?? ComparisonAnalyzer.defaultPerformanceThreshold,
            groupByCommit: options.groupByCommit
        ).compare(baseline: baseline.results, current: input.results)
    }
    let report = comparison?.current ?? analyzer.analyze(input.results)
    let outputURL = options.output.map { URL(fileURLWithPath: $0).standardizedFileURL }
    if let outputURL, loadedPaths.contains(outputURL.resolvingSymlinksInPath()) {
        throw CLIError("The report cannot overwrite an input file.")
    }

    let rendered: String
    switch options.format {
    case .text:
        rendered = comparison.map(comparisonTextReport) ?? textReport(report)
    case .json:
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try comparison.map { try encoder.encode($0) } ?? encoder.encode(report)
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
            let stylesheet = comparison == nil ? HTMLReport.stylesheet : ComparisonHTMLReport.stylesheet
            try stylesheet.write(to: url, atomically: true, encoding: .utf8)
            stylesheetName = outputURL.map { relativePath(to: url, from: $0.deletingLastPathComponent()) }
                ?? url.lastPathComponent
        }
        if let comparison {
            rendered = ComparisonHTMLReport.render(comparison, stylesheetName: stylesheetName)
        } else {
            rendered = HTMLReport.render(report, inputs: input.history, stylesheetName: stylesheetName)
        }
    }
    if let outputURL {
        try (rendered + "\n").write(to: outputURL, atomically: true, encoding: .utf8)
    } else {
        print(rendered)
    }

    let regression = options.failOnRegression && (comparison?.regressionCount ?? 0) > 0
    let deterioration = options.failOnDeterioration && (comparison?.deteriorationCount ?? 0) > 0
    let performanceRegression = options.failOnPerformanceRegression && (comparison?.performanceRegressionCount ?? 0) > 0
    return regression || deterioration || performanceRegression || (options.failOnFlaky && report.flakyCount > 0) ? 1 : 0
}

do {
    exit(try run())
} catch {
    FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
    exit(2)
}
