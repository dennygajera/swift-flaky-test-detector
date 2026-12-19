# Jenkins demo

This demo uses five deliberately controllable XCTest cases. Each Jenkins run builds the tiny Swift package, runs the tests on the Mac using Xcode, and analyzes the resulting native `.xcresult` bundles for the current and nine prior builds.

## 1. Prepare Jenkins

Use a macOS Jenkins agent with Xcode 16 or later, Swift, Python 3 and a usable Xcode test environment.

For a local recording, install and launch Jenkins on the same Mac as Xcode:

```sh
brew install jenkins-lts
JENKINS_HOME="$PWD/.jenkins-demo" jenkins-lts --httpListenAddress=127.0.0.1 --httpPort=8080
```

Run the launch command from the detector's repository root. Open [Jenkins](http://localhost:8080), complete the setup wizard and install the **Pipeline**, **JUnit**, **Copy Artifact** and **Pipeline: Stage View** plugins. Install the **Git** plugin too if using a repository on GitHub. The built-in agent is sufficient for a local demo.

## 2. Create a pipeline

1. In Jenkins, choose **New Item**, name it `flaky-test-demo` and select **Pipeline**.
2. Under **Pipeline**, choose **Pipeline script**.
3. Paste the contents of [Jenkinsfile](Jenkinsfile). In the pasted script, set the default value of `LOCAL_SOURCE_PATH` to the absolute path of the detector repository on the Mac, then save.
4. Start the first build. Jenkins registers the five Boolean parameters, which are available through **Build with Parameters** for subsequent builds.

When the repository is on GitHub, the alternative is to use **Pipeline script from SCM**, configure the Git repository and set the script path to `Examples/JenkinsDemo/Jenkinsfile`. Leave `LOCAL_SOURCE_PATH` empty.

The five checkboxes specify whether each actual XCTest assertion should pass. Jenkins generates the demo Boolean values in its own workspace before the build.

## 3. Record three builds

Use this sequence for a short demonstration:

| Parameter | Build 1 | Build 2 | Build 3 |
| --- | --- | --- | --- |
| LOGIN | true | false | true |
| PAYMENT | true | true | true |
| SEARCH | true | true | true |
| PROFILE | true | true | true |
| SETTINGS | true | true | true |

1. Show the five tests in [DemoAppTests.swift](Tests/DemoAppTests/DemoAppTests.swift).
2. Run Build 1 with all five checkboxes selected. Show the green pipeline and the five passing tests.
3. Run Build 2 with LOGIN unchecked. The test stage becomes unstable, and the analysis continues.
4. Run Build 3 with LOGIN selected again. Open `flaky-report.html` in the build's **Artifacts** section to show the visual dashboard and run history.

The final report shows 15 attempts across five tests, one flaky test (`testLogin()`) at 33.3% failure rate, and four consistently passing tests.

The test outcomes are intentionally changed for the demonstration. In a real pipeline, compare repeated executions of the same code and environment.

## 4. Find the reports in Jenkins

Open a completed build and view **Test Result** for the individual XCTest outcomes and the **Artifacts** section for the files:

| Artifact | Contents |
| --- | --- |
| `run.xcresult.zip` | Native Xcode result bundle. Extract to open in Xcode. |
| `current-run.json` | Detector's structured report for the current build. |
| `junit.xml` | Test report used by the Jenkins Test Result page. |
| `flaky-report.txt` | Human-readable historical flakiness report. |
| `flaky-report.json` | Machine-readable historical report. |
| `flaky-report.html` | Visual dashboard with classifications, rates, detailed tests and run history. |
| `flaky-report.css` | Stylesheet for viewing the HTML report from Jenkins. |
| `comparison-report.html` | Historical comparison dashboard with reliability trends, potential regressions, and execution performance. |
| `comparison-report.json` | Machine-readable comparison report. |
| `comparison-report.css` | Stylesheet for the historical comparison dashboard. |
| `commit-sha.txt` | Checked-out revision for builds using SCM. |

The **Analyze Flakiness** stage restores the archived Xcode bundles from the previous nine builds, including unstable builds, then passes the current and restored bundles to the Swift CLI. No Jenkins API calls are made by the detector.

The report groups test attempts by their recorded execution environment. Use the same Mac and Xcode test configuration throughout the recording so that the deliberately changed Login outcomes belong to the same group.

From the second completed build onward, Jenkins also compares the older half of the available result bundles with the newer half. At least four comparable builds are needed for two attempts in each period with the demo's single execution per test. For builds checked out from SCM the pipeline archives the commit SHA and supplies it to the comparison analyzer. Local demo checkbox changes are deliberately simulated outside the repository history.

The comparison report uses the default reliability and performance thresholds. CI jobs can add `--fail-on-regression`, `--fail-on-deterioration` or `--fail-on-performance-regression` when they want those observations to fail a build. See the [comparison documentation](../../README.md#historical-comparison).

## Run the demo project locally

Open this directory as a Swift package in Xcode, or edit the five Boolean constants in [DemoOutcomes.swift](Sources/DemoApp/DemoOutcomes.swift) and run:

```sh
cd Examples/JenkinsDemo
swift test
```
