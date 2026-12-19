import Foundation

public struct ResultLoadError: LocalizedError {
    public let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

public struct ResultLoader {
    public init() {}

    public func load(from url: URL) throws -> [TestResult] {
        do {
            let results: [TestResult]
            if url.pathExtension.lowercased() == "xcresult" {
                results = try decodeXcodeResults(readXcodeBundle(url))
            } else {
                let data = try Data(contentsOf: url)
                if try JSONSerialization.jsonObject(with: data) is [String: Any] {
                    results = try decodeXcodeResults(data)
                } else {
                    results = try JSONDecoder().decode([TestResult].self, from: data)
                }
            }

            guard !results.isEmpty else {
                throw ResultLoadError("No test attempts found.")
            }
            guard results.allSatisfy({ !$0.testID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw ResultLoadError("Test identifiers must not be empty.")
            }
            return results
        } catch let error as DecodingError {
            throw ResultLoadError("\(url.path): Invalid test results JSON. \(error)")
        } catch {
            throw ResultLoadError("\(url.path): \(error.localizedDescription)")
        }
    }

    private func readXcodeBundle(_ url: URL) throws -> Data {
        #if os(macOS)
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcresulttool", "get", "test-results", "tests", "--path", url.path, "--compact"]
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ResultLoadError("xcresulttool exited with status \(process.terminationStatus). Xcode 16 or later is required.")
        }
        return data
        #else
        throw ResultLoadError("Reading .xcresult bundles requires Xcode on macOS. Export the test-results JSON on macOS first.")
        #endif
    }

    func decodeXcodeResults(_ data: Data) throws -> [TestResult] {
        let report = try JSONDecoder().decode(XcodeReport.self, from: data)
        return try report.testNodes.flatMap { try $0.attempts() }
    }
}

private struct XcodeReport: Decodable {
    let testNodes: [XcodeNode]
}

private struct XcodeNode: Decodable {
    let name: String
    let nodeType: String
    let nodeIdentifier: String?
    let result: String?
    let children: [XcodeNode]?

    /// Find test cases and qualify their IDs with the containing test bundle.
    func attempts(bundle: String? = nil, suites: [String] = []) throws -> [TestResult] {
        switch nodeType {
        case "Unit test bundle", "UI test bundle":
            return try (children ?? []).flatMap { try $0.attempts(bundle: name) }
        case "Test Suite":
            return try (children ?? []).flatMap { try $0.attempts(bundle: bundle, suites: suites + [name]) }
        case "Test Case":
            let identifier = nodeIdentifier ?? (suites + [name]).joined(separator: "/")
            let testID = [bundle, identifier].compactMap { $0 }.joined(separator: "/")
            return try executionAttempts(testID: testID)
        default:
            return try (children ?? []).flatMap { try $0.attempts(bundle: bundle, suites: suites) }
        }
    }

    /// Use individual executions when the report contains repetitions or test case runs.
    /// Aggregate parent results and diagnostic nodes must not count as extra attempts.
    private func executionAttempts(testID: String) throws -> [TestResult] {
        let executionTypes = ["Device", "Test Plan Configuration", "Arguments", "Repetition", "Test Case Run"]
        let executions = (children ?? []).filter { executionTypes.contains($0.nodeType) }
        let identifier = nodeType == "Arguments" ? "\(testID)/\(name)" : testID

        if !executions.isEmpty {
            let attempts = try executions.flatMap { try $0.executionAttempts(testID: identifier) }
            if !attempts.isEmpty { return attempts }
        }

        guard let result else { return [] }
        let status: TestStatus
        switch result {
        case "Passed": status = .passed
        case "Failed": status = .failed
        case "Skipped": status = .skipped
        case "Expected Failure": status = .expectedFailure
        default:
            throw ResultLoadError("Unsupported Xcode result '\(result)' for \(identifier).")
        }
        return [TestResult(testID: identifier, status: status)]
    }
}
