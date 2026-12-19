# Xcode result fixtures

These JSON files were exported using `xcrun xcresulttool get test-results tests --path <bundle>` from local Xcode runs.

- `xcode-single-run.json` contains five passing demo XCTest cases.
- `xcode-repeated-run.json` contains six XCTest cases executed twice.
- `xcode-ambiguous-destinations.json` contains the five demo cases run on both arm64 and x86_64 on the same Mac. The export lists both architectures but uses the same device identifier for both test nodes.

Machine device identifiers have been replaced with a generic value. The test hierarchy, destinations, results, and durations are preserved.
