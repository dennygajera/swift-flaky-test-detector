import Foundation
import FlakyTestDetector

struct HTMLReportInput {
    let name: String
    let outcomesByTest: [TestGroupKey: OutcomeCounts]

    init(name: String, report: AnalysisReport) {
        self.name = name
        outcomesByTest = Dictionary(uniqueKeysWithValues: report.tests.map { ($0.key, $0.outcomes) })
    }
}

enum HTMLReport {
    static func render(_ report: AnalysisReport, inputs: [HTMLReportInput], stylesheetName: String?) -> String {
        let outcomes = report.outcomes
        let style = styleTag(stylesheetName: stylesheetName, stylesheet: stylesheet)
        let flakyTests = report.flakyCount
        let consistentlyPassing = report.count(.consistentlyPassing)
        let notice: String
        let noticeClass: String
        if flakyTests > 0 {
            notice = "\(flakyTests) \(flakyTests == 1 ? "test group has" : "test groups have") both passing and failing outcomes."
            noticeClass = "warning"
        } else if report.count(.consistentlyFailing) > 0 {
            let failing = report.count(.consistentlyFailing)
            notice = "\(failing) consistently failing \(failing == 1 ? "test group was" : "test groups were") detected."
            noticeClass = "warning"
        } else if report.count(.insufficientData) == report.tests.count {
            notice = "More completed attempts are needed to classify test stability."
            noticeClass = "neutral"
        } else {
            notice = "No flaky tests have been detected in the available history."
            noticeClass = "healthy"
        }

        return """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Test stability report · Swift Flaky Test Detector</title>
          \(style)
        </head>
        <body>
          <header class="topbar">
            <div class="shell brand"><span class="brand-mark" aria-hidden="true">F</span> Swift Flaky Test Detector</div>
          </header>
          <main class="shell">
            <div class="page-heading">
              <div>
                <h1>Test stability report</h1>
                <p>\(inputs.count) result \(inputs.count == 1 ? "file" : "files") · Minimum \(report.minimumRuns) completed attempts per group · Grouped by environment\(report.groupByCommit ? " and commit" : "")</p>
              </div>
              <a class="jump-link" href="#test-details">View tests &#8595;</a>
            </div>
            <div class="notice \(noticeClass)"><span class="notice-dot"></span><span>\(notice)</span></div>
            <section class="metrics" aria-label="Key metrics">
              \(metric("Total tests", "\(report.uniqueTestCount)", "\(report.tests.count) groups · \(outcomes.total) attempts"))
              \(metric("Flaky groups", "\(flakyTests)", "Mixed pass and fail outcomes", tone: flakyTests > 0 ? "amber" : "green"))
              \(metric("Stable passing groups", "\(consistentlyPassing)", "Every completed attempt passed", tone: "green"))
              \(metric("Pass rate", rate(outcomes.passRate), "\(outcomes.passed) passed · \(outcomes.failed) failed"))
            </section>
            <div class="overview">
              <section class="panel">
                <h2>Test classifications</h2>
                <p class="panel-subtitle">Distribution of \(report.tests.count) test groups</p>
                <div class="distribution">
                  \(classificationRows(report))
                </div>
              </section>
              <section class="panel">
                <h2>Execution outcomes</h2>
                <p class="panel-subtitle">Across all supplied results</p>
                <div class="outcome-rate"><strong>\(rate(outcomes.failureRate))</strong><span>Failure rate</span></div>
                \(rateBar(outcomes.failureRate, kind: "failure", label: "Overall failure rate"))
                <div class="outcome-grid">
                  \(outcomeTile("Passed", outcomes.passed, tone: "green"))
                  \(outcomeTile("Failed", outcomes.failed, tone: "red"))
                  \(outcomeTile("Skipped", outcomes.skipped, tone: "muted"))
                  \(outcomeTile("Expected failures", outcomes.expectedFailure, tone: "muted"))
                </div>
              </section>
            </div>
            \(inputs.count > 1 ? inputHistory(report, inputs: inputs) : "")
            <section class="panel detail-panel" id="test-details">
              <div class="section-heading">
                <div><h2>Test details</h2><p class="panel-subtitle">Each row represents a test in one recorded execution environment.</p></div>
                <span class="total-label">\(report.tests.count) groups</span>
              </div>
              <div class="table-scroll">
                <table>
                  <thead><tr><th scope="col">Test</th><th scope="col">Classification</th><th scope="col">Passed</th><th scope="col">Failed</th><th scope="col">Skipped</th><th scope="col">Expected failures</th><th scope="col">Failure rate</th></tr></thead>
                  <tbody>\(report.tests.map(testRow).joined(separator: "\n"))</tbody>
                </table>
              </div>
            </section>
            <footer>Rates use completed pass and fail attempts. Skipped and expected-failure outcomes are excluded. Compare repeated runs of the same code and environment.</footer>
          </main>
        </body>
        </html>
        """
    }

    static func styleTag(stylesheetName: String?, stylesheet: String) -> String {
        let linkCharacters = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?%"))
        return stylesheetName.map {
            "<link rel=\"stylesheet\" href=\"\(escape($0.addingPercentEncoding(withAllowedCharacters: linkCharacters) ?? $0))\">"
        } ?? "<style>\(stylesheet)</style>"
    }

    static func metric(_ label: String, _ value: String, _ caption: String, tone: String = "") -> String {
        """
        <article class="metric">
          <span class="metric-label">\(label)</span>
          <strong class="metric-value \(tone)">\(value)</strong>
          <span class="metric-caption">\(caption)</span>
        </article>
        """
    }

    private static func outcomeTile(_ label: String, _ count: Int, tone: String) -> String {
        "<div class=\"outcome-tile\"><span class=\"legend-dot \(tone)\"></span><span>\(label)</span><strong>\(count)</strong></div>"
    }

    private static func classificationRows(_ report: AnalysisReport) -> String {
        Classification.allCases.map { classification in
            let count = report.count(classification)
            let maximum = max(report.tests.count, 1)
            return """
            <div class="distribution-row">
              <div><span class="legend-dot \(classification.rawValue)"></span><span>\(classification.label)</span><strong>\(count)</strong></div>
              <progress class="bar \(classification.rawValue)" value="\(count)" max="\(maximum)" aria-label="\(classification.label): \(count) of \(report.tests.count) groups"></progress>
            </div>
            """
        }.joined(separator: "\n")
    }

    private static func testRow(_ test: TestSummary) -> String {
        let outcomes = test.outcomes
        return """
        <tr>
          <th scope="row">\(testLabel(test))</th>
          <td><span class="badge \(test.classification.rawValue)">\(test.classification.label)</span></td>
          <td class="count passed">\(outcomes.passed)</td>
          <td class="count \(outcomes.failed > 0 ? "failed" : "")">\(outcomes.failed)</td>
          <td class="count">\(outcomes.skipped)</td>
          <td class="count">\(outcomes.expectedFailure)</td>
          <td class="failure-cell"><span>\(rate(outcomes.failureRate))</span>\(rateBar(outcomes.failureRate, kind: "failure", label: "Failure rate"))</td>
        </tr>
        """
    }

    private static func testLabel(_ test: TestSummary) -> String {
        let label = testLabel(test.testID, environment: test.environment)
        let commits = test.environment?.commitSHA == nil && !test.observedCommits.isEmpty
            ? "<span class=\"suite-name\">Observed commits: \(escape(test.observedCommits.joined(separator: ", ")))</span>" : ""
        return label + commits
    }

    static func testLabel(_ identifier: String, environment: TestEnvironment?) -> String {
        let label: String
        if let separator = identifier.lastIndex(of: "/") {
            let name = String(identifier[identifier.index(after: separator)...])
            let suite = String(identifier[..<separator])
            label = "<span class=\"test-name\">\(escape(name))</span><span class=\"suite-name\">\(escape(suite))</span>"
        } else {
            label = "<span class=\"test-name\">\(escape(identifier))</span>"
        }
        let environmentName = environment.map { escape($0.label) } ?? "Environment not recorded"
        return label + "<span class=\"environment-name\">\(environmentName)</span>"
    }

    private static func inputHistory(_ report: AnalysisReport, inputs: [HTMLReportInput]) -> String {
        let headers = inputs.enumerated().map { index, input in
            let name = escape(input.name)
            return "<th scope=\"col\"><span>Run \(index + 1)</span><span class=\"input-name\">\(name)</span></th>"
        }.joined()
        let rows = report.tests.map { test in
            let cells = inputs.map { input in
                historyCell(input.outcomesByTest[test.key])
            }.joined()
            return "<tr><th scope=\"row\">\(testLabel(test))</th>\(cells)</tr>"
        }.joined()
        return """
        <section class="panel detail-panel">
          <h2>Run history</h2>
          <p class="panel-subtitle">One column per input file, in the supplied order. Repeated outcomes are shown as P (passed), F (failed), S (skipped) and E (expected failure).</p>
          <div class="table-scroll">
            <table class="history-table"><thead><tr><th scope="col">Test</th>\(headers)</tr></thead><tbody>\(rows)</tbody></table>
          </div>
        </section>
        """
    }

    private static func historyCell(_ outcomes: OutcomeCounts?) -> String {
        guard let outcomes else { return "<td><span class=\"run-state missing\">Not run</span></td>" }
        let status: String
        let tone: String
        if outcomes.failed > 0 && outcomes.passed > 0 {
            status = "Mixed"
            tone = "mixed"
        } else if outcomes.failed > 0 {
            status = "Failed"
            tone = "failed"
        } else if outcomes.passed > 0 {
            status = "Passed"
            tone = "passed"
        } else {
            status = outcomes.expectedFailure > 0 && outcomes.skipped == 0 ? "Expected failure" : "Skipped"
            tone = "missing"
        }
        let counts = outcomes.total > 1
            ? "<span class=\"input-name\">\(outcomes.passed) P · \(outcomes.failed) F · \(outcomes.skipped) S · \(outcomes.expectedFailure) E</span>"
            : ""
        return "<td><span class=\"run-state \(tone)\">\(status)</span>\(counts)</td>"
    }

    private static func rateBar(_ value: Double?, kind: String, label: String) -> String {
        guard let value else { return "" }
        return "<progress class=\"bar \(kind)\" value=\"\(value)\" max=\"100\" aria-label=\"\(label): \(rate(value))\"></progress>"
    }

    static func rate(_ value: Double?) -> String {
        value.map { String(format: "%.1f%%", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "—"
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static let stylesheet = """
    :root { color-scheme: light; --ink: #17253a; --muted: #617086; --line: #e2e8f0; --bg: #f3f6fa; --white: #fff; --navy: #17263e; --green: #16835c; --red: #ca414b; --amber: #b66b16; --gray: #8795a8; }
    * { box-sizing: border-box; }
    html { scroll-behavior: smooth; }
    body { margin: 0; background: var(--bg); color: var(--ink); font: 14px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
    .shell { max-width: 1328px; width: calc(100% - 64px); margin: 0 auto; }
    .topbar { background: var(--navy); color: #f3f6fb; }
    .brand { min-height: 64px; display: flex; align-items: center; gap: 12px; font-weight: 650; letter-spacing: .01em; }
    .brand-mark { width: 31px; height: 31px; display: grid; place-items: center; background: #d8f4e8; color: #215c48; border-radius: 9px; font-weight: 800; font-size: 19px; }
    main { padding-top: 32px; padding-bottom: 24px; }
    .page-heading, .section-heading { display: flex; align-items: center; justify-content: space-between; gap: 16px; }
    h1, h2, p { margin: 0; }
    h1 { font-size: clamp(26px, 4vw, 36px); letter-spacing: -.035em; line-height: 1.2; }
    .page-heading p { margin-top: 7px; color: var(--muted); }
    .jump-link { color: #254a72; background: var(--white); border: 1px solid var(--line); border-radius: 8px; padding: 9px 14px; text-decoration: none; font-weight: 650; white-space: nowrap; }
    .jump-link:hover { background: #e9f0fa; }
    .notice { margin: 22px 0 18px; display: flex; gap: 10px; align-items: center; padding: 12px 16px; border: 1px solid; border-radius: 8px; font-weight: 600; }
    .notice.warning { background: #fff7e8; color: #88500c; border-color: #f1d9ae; }
    .notice.healthy { background: #e8f6ef; color: #146344; border-color: #bfdfcc; }
    .notice.neutral { background: #ecf2fa; color: #415a80; border-color: #d4e0ef; }
    .notice-dot, .legend-dot { display: inline-block; flex-shrink: 0; width: 9px; height: 9px; border-radius: 50%; background: currentColor; }
    .metrics { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 14px; margin-bottom: 18px; }
    .metric, .panel { background: var(--white); border: 1px solid var(--line); border-radius: 12px; box-shadow: 0 2px 6px rgba(23, 37, 58, .025); }
    .metric { min-height: 132px; padding: 18px 20px 16px; display: flex; flex-direction: column; }
    .metric-label { color: var(--muted); font-weight: 650; font-size: 13px; }
    .metric-value { font-size: clamp(26px, 3vw, 37px); line-height: 1.2; margin: 9px 0 5px; letter-spacing: -.03em; font-variant-numeric: tabular-nums; }
    .metric-caption, .panel-subtitle { color: var(--muted); font-size: 12px; }
    .amber, .legend-dot.flaky { color: var(--amber); }
    .green, .legend-dot.consistentlyPassing { color: var(--green); }
    .red, .legend-dot.consistentlyFailing { color: var(--red); }
    .muted, .legend-dot.insufficientData { color: var(--gray); }
    .overview { display: grid; grid-template-columns: 1.2fr 1fr; gap: 16px; margin-bottom: 18px; }
    .panel { padding: 21px 23px; }
    h2 { font-size: 17px; font-weight: 700; letter-spacing: -.02em; }
    .panel-subtitle { margin-top: 3px; }
    .distribution { display: grid; gap: 12px; margin-top: 19px; }
    .distribution-row > div { display: flex; gap: 9px; align-items: center; font-size: 13px; }
    .distribution-row strong { margin-left: auto; font-variant-numeric: tabular-nums; }
    .bar { display: block; width: 100%; height: 8px; margin-top: 6px; appearance: none; border: 0; border-radius: 5px; overflow: hidden; background: #e9edf3; --fill: var(--gray); accent-color: var(--fill); }
    .bar::-webkit-progress-bar { background: #e9edf3; border-radius: 5px; }
    .bar::-webkit-progress-value { background: var(--fill); border-radius: 5px; }
    .bar::-moz-progress-bar { background: var(--fill); border-radius: 5px; }
    .bar.flaky { --fill: #d79a30; }
    .bar.consistentlyPassing { --fill: #2e9b72; }
    .bar.consistentlyFailing, .bar.failure { --fill: #d85560; }
    .outcome-rate { display: flex; align-items: baseline; gap: 12px; margin-top: 15px; color: var(--muted); }
    .outcome-rate strong { color: var(--ink); font-size: 35px; letter-spacing: -.03em; font-variant-numeric: tabular-nums; }
    .outcome-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-top: 18px; }
    .outcome-tile { display: flex; align-items: center; gap: 8px; background: #f6f8fb; border-radius: 7px; padding: 10px; font-size: 12px; color: var(--muted); }
    .outcome-tile strong { color: var(--ink); margin-left: auto; font-size: 17px; font-variant-numeric: tabular-nums; }
    .detail-panel { margin-bottom: 18px; }
    .total-label { color: var(--muted); border: 1px solid var(--line); padding: 5px 10px; border-radius: 6px; font-size: 12px; white-space: nowrap; }
    .table-scroll { overflow-x: auto; margin-top: 18px; }
    table { width: 100%; border-collapse: collapse; text-align: left; min-width: 800px; }
    thead { background: #f2f5f9; color: #596a80; }
    th, td { padding: 12px 13px; border-bottom: 1px solid var(--line); vertical-align: middle; }
    thead th { font-size: 11px; font-weight: 700; white-space: nowrap; }
    tbody th { font-weight: 600; }
    tbody tr:nth-child(even) { background: #fafbfd; }
    tbody tr:last-child th, tbody tr:last-child td { border-bottom: 0; }
    .test-name { display: block; font-weight: 650; font-size: 13px; overflow-wrap: anywhere; }
    .suite-name, .input-name, .environment-name { display: block; font-size: 11px; font-weight: 400; color: var(--muted); overflow-wrap: anywhere; }
    .environment-name { max-width: 370px; margin-top: 4px; line-height: 1.4; }
    .badge, .run-state { display: inline-block; padding: 4px 8px; border-radius: 5px; white-space: nowrap; font-size: 11px; font-weight: 700; }
    .badge.flaky, .run-state.mixed { background: #fff0d7; color: #8a5108; }
    .badge.consistentlyPassing, .run-state.passed { background: #e2f4e9; color: #156341; }
    .badge.consistentlyFailing, .run-state.failed { background: #fce7e9; color: #a62c3b; }
    .badge.insufficientData, .run-state.missing { background: #eaf0f6; color: #51647d; }
    .count { font-variant-numeric: tabular-nums; color: var(--muted); }
    .count.passed { color: var(--green); }
    .count.failed { color: var(--red); font-weight: 700; }
    .failure-cell { min-width: 106px; font-variant-numeric: tabular-nums; }
    .failure-cell .bar { height: 5px; }
    .history-table { min-width: 500px; }
    .history-table td, .history-table th:not(:first-child) { text-align: center; min-width: 104px; }
    footer { color: var(--muted); font-size: 12px; margin: 18px 0 6px; }
    @media (max-width: 850px) { .shell { width: calc(100% - 32px); } .metrics { grid-template-columns: repeat(2, minmax(0, 1fr)); } .overview { grid-template-columns: 1fr; } }
    @media (max-width: 480px) { .shell { width: calc(100% - 24px); } main { padding-top: 23px; } .page-heading { align-items: flex-start; } .jump-link { display: none; } .metric { padding: 14px; min-height: 120px; } .panel { padding: 17px 14px; } .outcome-grid { grid-template-columns: 1fr; } }
    """
}
