import Foundation

public enum TestStatus: String, Codable {
    case passed
    case failed
    case skipped
    case expectedFailure
}

/// One observed execution of a test. Every record counts as a separate attempt.
public struct TestResult: Codable {
    public let testID: String
    public let status: TestStatus

    public init(testID: String, status: TestStatus) {
        self.testID = testID
        self.status = status
    }
}
