import Foundation
import FlakyTestDetector

enum ComparisonHTMLReport {
    static func render(_ report: ComparisonReport, stylesheetName: String?) -> String {
        let style = HTMLReport.styleTag(stylesheetName: stylesheetName, stylesheet: stylesheet)
        let notice: String
        let noticeClass: String
        if report.regressionCount > 0 {
            notice = "\(report.regressionCount) potential \(report.regressionCount == 1 ? "regression" : "regressions") detected."
            noticeClass = "warning"
        } else if report.deteriorationCount > 0 || report.performanceRegressionCount > 0 {
            notice = "Deteriorating reliability or performance detected."
            noticeClass = "warning"
        } else if report.tests.allSatisfy({ [.newTest, .missingTest, .insufficientData].contains($0.trend) }) {
            notice = "More matched observations are needed to assess reliability trends."
            noticeClass = "neutral"
        } else {
            notice = "No reliability or performance deterioration detected at the configured thresholds."
            noticeClass = "healthy"
        }

        let performanceRows = report.tests.filter {
            $0.performance.previous.sampleCount > 0 || $0.performance.current.sampleCount > 0
        }
        return """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Historical comparison · Swift Flaky Test Detector</title>
          \(style)
        </head>
        <body>
          <header class="topbar">
            <div class="shell brand"><span class="brand-mark" aria-hidden="true">F</span> Swift Flaky Test Detector</div>
          </header>
          <main class="shell">
            <div class="page-heading">
              <div>
                <h1>Historical comparison</h1>
                <p>Matched by test and execution environment · Minimum \(report.minimumRuns) completed attempts per period</p>
              </div>
              <a class="jump-link" href="#performance">Performance &#8595;</a>
            </div>
            <div class="notice \(noticeClass)"><span class="notice-dot"></span><span>\(notice)</span></div>
            <section class="metrics" aria-label="Key metrics">
              \(HTMLReport.metric("Potential regressions", "\(report.regressionCount)", "Passing baseline, consistently failing current", tone: report.regressionCount > 0 ? "red" : "green"))
              \(HTMLReport.metric("Deteriorating groups", "\(report.deteriorationCount)", "Includes newly failing groups", tone: report.deteriorationCount > 0 ? "red" : "green"))
              \(HTMLReport.metric("Recovered groups", "\(report.count(.recovered))", "Current period has zero observed failures", tone: "green"))
              \(HTMLReport.metric("Performance regressions", "\(report.performanceRegressionCount)", "Median or P95 increased by at least \(number(report.performanceThreshold))%", tone: report.performanceRegressionCount > 0 ? "red" : "green"))
            </section>
            <div class="overview comparison-overview">
              \(periodPanel("Baseline", report.baseline))
              \(periodPanel("Current", report.current))
            </div>
            <section class="panel detail-panel">
              <div class="section-heading">
                <div><h2>Reliability trends</h2><p class="panel-subtitle">Failure-rate threshold \(number(report.failureRateThreshold)) percentage points · New and missing environments are shown separately.</p></div>
                <span class="total-label">\(report.tests.count) groups</span>
              </div>
              <div class="table-scroll">
                <table class="comparison-table">
                  <thead><tr><th scope="col">Test / environment</th><th scope="col">Previous failure rate</th><th scope="col">Current failure rate</th><th scope="col">Change</th><th scope="col">Classification</th></tr></thead>
                  <tbody>\(report.tests.map(reliabilityRow).joined(separator: "\n"))</tbody>
                </table>
              </div>
            </section>
            <section class="panel detail-panel" id="performance">
              <div class="section-heading">
                <div><h2>Execution performance</h2><p class="panel-subtitle">Median and P95 duration threshold \(number(report.performanceThreshold))% · P95 uses the nearest-rank percentile.</p></div>
                <span class="total-label">\(performanceRows.count) groups with durations</span>
              </div>
              \(performanceTable(performanceRows, threshold: report.performanceThreshold))
            </section>
            <footer>Failure rates use completed pass and fail attempts. Duration statistics use completed attempts with recorded durations. Commit attribution requires strictly ordered recorded timestamps and an unambiguous earliest failing commit.</footer>
          </main>
        </body>
        </html>
        """
    }

    private static func periodPanel(_ title: String, _ report: AnalysisReport) -> String {
        """
        <section class="panel period-panel">
          <h2>\(title)</h2>
          <p class="panel-subtitle">\(report.uniqueTestCount) unique tests · \(report.outcomes.total) observed attempts</p>
          <div class="outcome-rate"><strong>\(HTMLReport.rate(report.outcomes.failureRate))</strong><span>Overall failure rate</span></div>
          <p class="panel-subtitle">\(report.outcomes.passed) passed · \(report.outcomes.failed) failed · \(report.outcomes.skipped) skipped · \(report.outcomes.expectedFailure) expected failures</p>
        </section>
        """
    }

    private static func reliabilityRow(_ test: TestComparison) -> String {
        let trend = test.trend
        let classification = test.regression != nil ? "Potential regression" : trend.label
        let tone = test.regression != nil ? "regression" : trend.rawValue
        let deltaTone = trend == .newlyFailing || trend == .deteriorating ? "red"
            : trend == .recovered || trend == .improving ? "green" : "muted"
        return """
        <tr>
          <th scope="row">\(testLabel(test))</th>
          <td>\(outcomeCell(test.previous))</td>
          <td>\(outcomeCell(test.current))</td>
          <td class="delta \(deltaTone)">\(signed(test.failureRateChange, suffix: " pp"))</td>
          <td><span class="badge \(tone)">\(classification)</span>\(regressionEvidence(test.regression))</td>
        </tr>
        """
    }

    private static func testLabel(_ test: TestComparison) -> String {
        var label = HTMLReport.testLabel(test.testID, environment: test.environment)
        if !test.previousCommits.isEmpty {
            label += "<span class=\"suite-name\">Baseline commits: \(HTMLReport.escape(test.previousCommits.joined(separator: ", ")))</span>"
        }
        if !test.currentCommits.isEmpty {
            label += "<span class=\"suite-name\">Current commits: \(HTMLReport.escape(test.currentCommits.joined(separator: ", ")))</span>"
        }
        return label
    }

    private static func outcomeCell(_ outcome: OutcomeCounts?) -> String {
        guard let outcome else { return "<span class=\"muted\">—</span><span class=\"input-name\">Absent</span>" }
        return """
        <strong class="rate-value">\(HTMLReport.rate(outcome.failureRate))</strong>
        <span class="input-name">\(outcome.failed) failed / \(outcome.completed) completed</span>
        <span class="input-name">\(outcome.total) attempts</span>
        """
    }

    private static func regressionEvidence(_ finding: RegressionFinding?) -> String {
        guard let finding else { return "" }
        var evidence = ""
        if let commit = finding.firstObservedFailingCommit {
            evidence += "<span class=\"evidence\">First observed failing commit: <strong>\(HTMLReport.escape(commit))</strong></span>"
        } else {
            evidence += "<span class=\"evidence\">First failing commit unavailable</span>"
        }
        if let date = finding.firstObservedFailureAt {
            evidence += "<span class=\"evidence\">First observed failure: \(date.ISO8601Format())</span>"
        }
        return evidence
    }

    private static func performanceTable(_ tests: [TestComparison], threshold: Double) -> String {
        guard !tests.isEmpty else { return "<p class=\"panel-subtitle empty-performance\">No execution durations were recorded.</p>" }
        let rows = tests.map { test in
            let performance = test.performance
            return """
            <tr>
              <th scope="row">\(HTMLReport.testLabel(test.testID, environment: test.environment))</th>
              <td>\(durationCell(performance.previous))</td>
              <td>\(durationCell(performance.current))</td>
              <td class="delta \(performanceTone(performance.medianChangePercent, threshold: threshold))">\(signed(performance.medianChangePercent, suffix: "%"))</td>
              <td class="delta \(performanceTone(performance.p95ChangePercent, threshold: threshold))">\(signed(performance.p95ChangePercent, suffix: "%"))</td>
              <td><span class="badge performance-\(performance.trend.rawValue)">\(performance.trend.label)</span></td>
            </tr>
            """
        }.joined(separator: "\n")
        return """
        <div class="table-scroll"><table class="comparison-table">
          <thead><tr><th scope="col">Test / environment</th><th scope="col">Previous median / P95</th><th scope="col">Current median / P95</th><th scope="col">Median change</th><th scope="col">P95 change</th><th scope="col">Classification</th></tr></thead>
          <tbody>\(rows)</tbody>
        </table></div>
        """
    }

    private static func durationCell(_ statistics: DurationStatistics) -> String {
        """
        <strong class="rate-value">\(duration(statistics.median))</strong>
        <span class="input-name">P95 \(duration(statistics.p95))</span>
        <span class="input-name">\(statistics.sampleCount) samples</span>
        """
    }

    private static func duration(_ value: Double?) -> String {
        value.map { String(format: "%.3g s", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "—"
    }

    private static func performanceTone(_ change: Double?, threshold: Double) -> String {
        guard let change, abs(change) + max(1, threshold) * 1e-12 >= threshold else { return "muted" }
        return change > 0 ? "red" : change < 0 ? "green" : "muted"
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func signed(_ value: Double?, suffix: String) -> String {
        guard let value else { return "—" }
        return (value > 0 ? "+" : value < 0 ? "−" : "") + number(abs(value)) + suffix
    }

    static let stylesheet = HTMLReport.stylesheet + """

    .comparison-overview { grid-template-columns: 1fr 1fr; }
    .period-panel .outcome-rate { margin-top: 8px; }
    .comparison-table th:first-child { width: 32%; min-width: 220px; }
    .comparison-table td { font-variant-numeric: tabular-nums; }
    .rate-value { display: block; font-size: 15px; font-weight: 700; }
    .delta { font-weight: 700; white-space: nowrap; }
    .evidence { display: block; max-width: 240px; margin-top: 5px; color: var(--muted); font-size: 11px; overflow-wrap: anywhere; }
    .badge.regression, .badge.newlyFailing, .badge.deteriorating, .badge.performance-deteriorating { background: #fce7e9; color: #a62c3b; }
    .badge.recovered, .badge.improving, .badge.performance-improving { background: #e2f4e9; color: #156341; }
    .badge.unchanged, .badge.performance-unchanged { background: #fff0d7; color: #8a5108; }
    .badge.newTest, .badge.missingTest, .badge.performance-insufficientData { background: #eaf0f6; color: #51647d; }
    .empty-performance { padding-top: 20px; }
    @media (max-width: 850px) { .comparison-overview { grid-template-columns: 1fr; } }
    """
}
