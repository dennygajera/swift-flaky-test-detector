import Foundation

public struct RegressionFinding: Encodable {
    /// Earliest observed failure when all completed attempts have timestamps
    /// and the baseline strictly precedes the current observations.
    public let firstObservedFailureAt: Date?
    /// The commit is attributed only when the earliest failure has an unambiguous SHA.
    public let firstObservedFailingCommit: String?
}

struct RegressionDetector {
    func detect(previous: [TestResult], current: [TestResult]) -> RegressionFinding {
        let passing = previous.filter { $0.status == .passed }
        let failing = current.filter { $0.status == .failed }
        let passingTimes = passing.compactMap(\.timestamp)
        let failingTimes = failing.compactMap(\.timestamp)
        guard passingTimes.count == passing.count, failingTimes.count == failing.count,
              let lastPass = passingTimes.max(), let firstFailure = failingTimes.min(),
              lastPass < firstFailure else {
            return RegressionFinding(firstObservedFailureAt: nil, firstObservedFailingCommit: nil)
        }
        let earliest = failing.filter { $0.timestamp == firstFailure }
        let commits = earliest.compactMap { normalized($0.environment?.commitSHA) }
        let uniqueCommits = Set(commits)
        let firstCommit = commits.count == earliest.count && uniqueCommits.count == 1 ? uniqueCommits.first : nil
        return RegressionFinding(firstObservedFailureAt: firstFailure, firstObservedFailingCommit: firstCommit)
    }
}
