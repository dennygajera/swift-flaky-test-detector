# Swift Flaky Test Detector

A Swift command-line tool for investigating test stability across repeated test executions. It aggregates results from JSON histories and Xcode test result bundles, identifies intermittent failures, and produces reports you can use locally or in CI.

## Quick start

Requires Swift 5.9 or later (macOS 12 or later, or Linux). Importing native Xcode result bundles also requires Xcode 16 or later.

```sh
swift build
swift run flaky-test-detector Examples/test-results.json
```

The example contains four tests and twelve attempts. Its report includes one flaky test, one consistently failing test, one consistently passing test and one test with insufficient data. Overall, the pass rate is 60% and the failure rate is 40%, with one skipped attempt and one expected failure.

## Analyze your own tests

### Xcode

Run your Xcode scheme repeatedly without changing the code under test. Replace the placeholder scheme and destination with values from your project.

```sh
xcodebuild test -scheme MyApp \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -resultBundlePath run-1.xcresult

xcodebuild test -scheme MyApp \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -resultBundlePath run-2.xcresult

swift run flaky-test-detector run-1.xcresult run-2.xcresult
```

You can also use Xcode's test repetition options. The detector reads individual executions when the result bundle includes repetitions or test case runs.

For analysis on a machine without Xcode, export the structured test report first and pass the JSON file to the CLI.

```sh
xcrun xcresulttool get test-results tests --path run-1.xcresult > run-1.json
xcrun xcresulttool get test-results tests --path run-2.xcresult > run-2.json
swift run flaky-test-detector run-1.json run-2.json
```

### JSON test histories

One array element represents one attempt. Use a stable, unique test identifier across repeated executions.

```json
[
  { "testID": "LoginTests/testSignIn", "status": "passed" },
  { "testID": "LoginTests/testSignIn", "status": "failed" },
  { "testID": "LoginTests/testSignIn", "status": "passed" }
]
```

Supported statuses are `passed`, `failed`, `skipped` and `expectedFailure`. Multiple files are combined into one history, so each input should contain distinct attempts.

## How it detects flakiness

| Classification | Criteria |
| --- | --- |
| Flaky | Both a pass and a failure are observed, with enough completed attempts. |
| Consistently failing | Every completed attempt failed, with enough completed attempts. |
| Consistently passing | Every completed attempt passed, with enough completed attempts. |
| Insufficient data | Fewer completed attempts than the configured minimum. |

The default minimum is two completed attempts. Skips and expected failures appear in the report but are excluded from the rate denominator and completed attempt count.

- Pass rate = passes / (passes + failures) × 100
- Failure rate = failures / (passes + failures) × 100

An observed mixed outcome is a candidate for investigation. Compare runs of the same commit, test plan and environment to distinguish intermittent failures from code or configuration changes. More repetitions increase the amount of evidence.

## CI usage

To generate a machine-readable report and flag any observed flaky tests:

```sh
swift run flaky-test-detector --min-runs 3 --format json --fail-on-flaky run-1.json run-2.json run-3.json > report.json
```

| Exit code | Meaning |
| --- | --- |
| 0 | Analysis succeeded. |
| 1 | Flaky tests detected when `--fail-on-flaky` is enabled. |
| 2 | Invalid input or error reading results. |

JSON output includes aggregate and per-test outcome counts, percentage rates, classifications and the configured minimum. Rates are omitted when no pass or failure is present.

For a visual report that can be opened in a browser, use HTML output:

```sh
swift run flaky-test-detector --format html run-1.xcresult run-2.xcresult > flaky-report.html
```

The HTML report includes a summary dashboard, test classifications, failure-rate bars and a run-by-run outcome table. It is self-contained and requires no JavaScript or external services. For CI servers that restrict inline styles, generate the stylesheet alongside the report:

```sh
swift run flaky-test-detector --format html --html-stylesheet flaky-report.css run-1.xcresult run-2.xcresult > flaky-report.html
```

Archive both files in the same directory so the browser can load the stylesheet.

Use `swift run flaky-test-detector --help` for all options.

## Jenkins demo

Try the [five-test Jenkins demo](Examples/JenkinsDemo/README.md) to see a real build-and-test pipeline, archived Xcode result bundles, Jenkins test trends, and historical flaky test detection using three controllable test runs.

## Development

```sh
swift test
```

The package separates the Codable test result model, result import, flakiness analysis, and CLI. GitHub Actions builds and tests the package on macOS.
