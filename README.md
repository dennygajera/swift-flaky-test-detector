# Swift Flaky Test Detector

![CI](https://github.com/dennygajera/swift-flaky-test-detector/actions/workflows/ci.yml/badge.svg)
![Swift](https://img.shields.io/badge/Swift-5.9+-orange)
![License](https://img.shields.io/badge/License-MIT-green)
![Platform](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux-blue)

A Swift command-line tool for investigating test stability across repeated test executions. It aggregates results from JSON histories and Xcode test result bundles, identifies intermittent failures, and produces reports you can use locally or in CI.

## Dashboard Preview

Visualise test stability, failure rates and execution
history across multiple test runs.

![Dashboard](docs/images/dashboard.png)

### Flaky Test Detection

![Flaky Tests](docs/images/flaky-tests.png)

### Execution History

![Execution History](docs/images/execution-history.png)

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

### Execution environment and commit metadata

Every result can optionally include execution metadata. Existing JSON containing only `testID` and `status` is still supported.

```json
[
  {
    "testID": "LoginTests/testSignIn",
    "status": "passed",
    "duration": 0.42,
    "timestamp": "2026-06-01T09:30:00.000Z",
    "environment": {
      "deviceName": "iPhone 15",
      "osVersion": "18.0",
      "configuration": "Debug",
      "commitSHA": "abc123"
    }
  }
]
```

Duration is measured in seconds. Timestamps use ISO 8601. When provided, optional `deviceID`, `deviceModel`, `platform`, `architecture`, `testPlan`, `configurationID` and `osBuildNumber` are also retained.

Xcode imports automatically extract available device, OS, architecture, test plan and configuration metadata. Native result bundles also supply the test-run start timestamp, when available, and individual attempt durations. Exported test-results JSON supplies durations and destination metadata but may omit timestamps. Ambiguous aggregate results or indistinguishable destinations are rejected. Collect a separate result bundle for each destination in this case.

Supply commit metadata in JSON or attach the historical commit SHA to each input from CI. Xcode's test-results export supplies environment metadata independently of source revision information.

```sh
swift run flaky-test-detector --group-by-commit --commit-sha abc123 run-1.xcresult --commit-sha abc123 run-2.xcresult --commit-sha def456 run-3.xcresult
```

### Environment-aware analysis

By default, each test is analyzed independently for every combination of recorded device identity, OS version, configuration and other execution environment fields. This prevents consistent failures on a particular destination from being combined with passing attempts on another destination.

| Test | Device | Passing attempts | Failing attempts | Classification |
| --- | --- | ---: | ---: | --- |
| testSignIn | iPhone 15 | 100 | 0 | Consistently passing |
| testSignIn | iPhone 16 | 0 | 100 | Consistently failing |

The overall failure rate in this example is 50%, with zero flaky groups. Missing metadata forms its own group. Available device IDs are used to avoid merging distinct physical or simulator instances. If simulator identifiers change between runs, provide stable environment identifiers in JSON when deliberately comparing equivalent destinations.

Enable `--group-by-commit` to add the commit SHA to each group and avoid combining a regression on a new revision with earlier successful runs. Unknown commits remain in a separate group. Supply the actual commit SHA for each historical input to benefit from this option.

## How it detects flakiness

Classifications apply to a test within a single recorded environment, optionally within a single commit.

| Classification | Criteria |
| --- | --- |
| Flaky | Both a pass and a failure are observed, with enough completed attempts. |
| Consistently failing | Every completed attempt failed, with enough completed attempts. |
| Consistently passing | Every completed attempt passed, with enough completed attempts. |
| Insufficient data | Fewer completed attempts than the configured minimum. |

The default minimum is two completed attempts per group. Skips and expected failures appear in the report but are excluded from the rate denominator and completed attempt count.

- Pass rate = passes / (passes + failures) × 100
- Failure rate = failures / (passes + failures) × 100

An observed mixed outcome is a candidate for investigation. Compare runs of the same commit, test plan and environment to distinguish intermittent failures from code or configuration changes. More repetitions increase the amount of evidence.

## Historical comparison

Compare a baseline dataset with a current dataset using test identifiers and their recorded execution environments. This reveals changes in reliability and performance across revisions.

```sh
swift run flaky-test-detector --baseline Examples/Comparison/baseline.json Examples/Comparison/current.json --format html --output comparison.html
```

The included example reproduces these trends:

| Test | Previous failure rate | Current failure rate | Change | Classification |
| --- | ---: | ---: | ---: | --- |
| Login | 2% | 35% | +33 pp | Deteriorating |
| Payment | 40% | 5% | −35 pp | Improving |
| Profile | 0% | 100% | +100 pp | Potential regression |
| Search | 12% | 13% | +1 pp | Stable trend |
| Logout | 25% | 0% | −25 pp | Potentially recovered |

Repeat `--baseline <file>` to combine multiple historical inputs. Positional input files form the current dataset. Comparison groups match on test identity, device, OS, configuration and other recorded environment fields across commits. A test appearing only in a changed environment is reported as a new or missing group. If `--group-by-commit` is enabled, the baseline and current stability summaries still separate revisions, while trend comparisons match across revisions.

### Trend classification

Failure-rate change is measured in percentage points (current rate minus previous rate). The default threshold is 5 pp, configurable with `--failure-rate-threshold`. Both periods must have at least `--min-runs` completed attempts for a reliability trend.

| Trend | Criteria |
| --- | --- |
| Newly failing | Previously zero failures, now at least one failure |
| Deteriorating | Failure rate increases by at least the threshold |
| Potentially recovered | Previously at least one failure, now zero failures |
| Improving | Failure rate decreases by at least the threshold |
| Stable trend | Failure-rate change is below the threshold |
| New test / missing test | The matching test/environment group is absent from one period |
| Insufficient data | Too few completed attempts in either period |

New failures and recoveries take precedence over the percentage-point threshold.

### Potential regressions

A previously consistently passing group that becomes consistently failing in the current period is flagged as a potential regression. The report provides the first observed failure timestamp when all passing baseline and failing current attempts have timestamps and the baseline strictly precedes the current failures. When the earliest failure identifies one unambiguous commit SHA, the report includes that SHA. The failing revision is an observation for investigation.

For native Xcode bundles, attach the known revision of each input:

```sh
swift run flaky-test-detector --baseline-commit-sha abc123 previous.xcresult --baseline-commit-sha def456 previous-2.xcresult --commit-sha ghi789 current.xcresult --commit-sha jkl012 current-2.xcresult --format json
```

The comparison JSON includes the baseline and current stability summaries, per-group previous and current outcome counts and failure rates, `failureRateChange` in percentage points, `trend`, optional `regression` evidence, observed commit lists, and performance statistics.

### Performance comparison

The detector calculates median and empirical nearest-rank P95 durations from completed attempts with recorded nonnegative durations. Each period needs at least `--min-runs` duration samples. The report includes sample counts, both duration statistics and their percentage changes.

The default performance threshold is 20%, configurable with `--performance-threshold`. An increase in either median or P95 meeting the threshold flags a performance regression. A decrease meeting the threshold indicates improving performance when neither metric deteriorates. Relative changes from a zero-duration baseline are unavailable unless both values are zero.

### Comparison gates in CI

```sh
swift run flaky-test-detector --baseline previous.json current.json --failure-rate-threshold 10 --performance-threshold 25 --fail-on-regression --fail-on-deterioration --fail-on-performance-regression --format json --output comparison.json
```

| Flag | Failure condition |
| --- | --- |
| `--fail-on-regression` | A potential functional regression is detected |
| `--fail-on-deterioration` | A newly failing or deteriorating test group is detected |
| `--fail-on-performance-regression` | Median or P95 duration increases at or above the configured threshold |
| `--fail-on-flaky` | Flakiness is detected in the current dataset's stability report |

The report is written before an enabled CI gate returns exit code 1. Ordinary analysis without a baseline retains its existing behavior.

## CI usage

To generate a machine-readable report and flag any observed flaky tests:

```sh
swift run flaky-test-detector --min-runs 3 --format json --fail-on-flaky run-1.json run-2.json run-3.json > report.json
```

| Exit code | Meaning |
| --- | --- |
| 0 | Analysis succeeded. |
| 1 | An enabled CI failure condition was detected. |
| 2 | Invalid input or error reading results. |

JSON output includes aggregate and per-group outcome counts, unique test count, environment metadata, observed commits, first and last recorded execution timestamps, average duration in seconds, classifications and the configured minimum. Rates are omitted when no pass or failure is present. Classification counts represent test groups.

For a visual report that can be opened in a browser, use HTML output:

```sh
swift run flaky-test-detector --format html run-1.xcresult run-2.xcresult > flaky-report.html
```

The HTML report includes a summary dashboard, test classifications, failure-rate bars and a run-by-run outcome table. It is self-contained and requires no JavaScript or external services. For CI servers that restrict inline styles, use an external stylesheet. The `--output` option computes its link relative to the report, even when the files are stored in different directories:

```sh
mkdir -p reports assets
swift run flaky-test-detector --format html --output reports/flaky-report.html --html-stylesheet assets/flaky-report.css run-1.xcresult run-2.xcresult
```

Retain both files with their relative directory structure so the browser can load the stylesheet. When redirecting HTML from standard output, the detector assumes an external stylesheet is beside the HTML file.

Use `swift run flaky-test-detector --help` for all options.

## Jenkins demo

Try the [five-test Jenkins demo](Examples/JenkinsDemo/README.md) to see a real build-and-test pipeline, archived Xcode result bundles, Jenkins test trends, and historical flaky test detection using three controllable test runs.

## Development

```sh
swift test
```

The package separates result import, environment-aware flakiness analysis, trend classification, regression detection, performance analysis, report generation and the CLI. GitHub Actions builds and tests the package on macOS. Tests cover invalid inputs, different environments and commits, duplicate paths, exit codes, HTML escaping, stylesheet paths, a 100,000-attempt dataset, real Xcode exports, comparison thresholds, missing tests, performance percentiles and regression timestamp ordering.
