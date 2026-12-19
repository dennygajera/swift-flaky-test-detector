# Contributing to Swift Flaky Test Detector

Thank you for your interest in improving Swift Flaky Test Detector!

We welcome contributions from iOS developers, SDETs,
QA engineers and DevOps engineers.

## How you can contribute

- Report bugs
- Improve documentation
- Add unit and integration tests
- Improve Xcode result parsing
- Suggest new features
- Improve CI/CD integrations
- Optimise performance

## Getting started

1. Fork the repository.
2. Clone your fork.
3. Create a feature branch.
4. Implement your changes.
5. Run the test suite.
6. Submit a pull request.

## Development requirements

- Swift 5.9 or later
- Xcode 16 or later for native xcresult integration

## Build and test

```bash
swift build
swift test
swift run flaky-test-detector Examples/test-results.json
```

## Branch naming

- feature/feature-name
- fix/issue-description
- docs/documentation-update
- test/test-description

## Pull request guidelines

- Keep changes focused.
- Include tests for new functionality.
- Maintain backward compatibility where possible.
- Update documentation when necessary.
- Ensure all existing tests pass.
- Explain the problem and proposed solution.

## Reporting bugs

Please include:

- Swift version
- Xcode version, if applicable
- Operating system
- Steps to reproduce
- Expected behaviour
- Actual behaviour
- Sanitised sample test results where possible

Never include confidential information, credentials,
or proprietary application data.

## Feature requests

Open a GitHub issue describing the problem,
your proposed solution and its expected benefits.

## Thank you

Every meaningful contribution helps improve the
reliability of automated testing in the Swift community.
