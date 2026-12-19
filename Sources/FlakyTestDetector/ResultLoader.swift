import Foundation

public struct ResultLoadError: LocalizedError {
    public let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

public struct ResultLoader {
    public init() {}

    public func load(from url: URL, commitSHA: String? = nil) throws -> [TestResult] {
        do {
            let results: [TestResult]
            if url.pathExtension.lowercased() == "xcresult" {
                let data = try readXcodeBundle(url, component: "tests")
                let summary = try? JSONDecoder().decode(
                    XcodeRunSummary.self, from: readXcodeBundle(url, component: "summary")
                )
                results = try decodeXcodeResults(data, timestamp: summary?.timestamp)
            } else {
                let data = try Data(contentsOf: url)
                if try JSONSerialization.jsonObject(with: data) is [String: Any] {
                    results = try decodeXcodeResults(data)
                } else {
                    results = try decodeHistory(data)
                }
            }

            guard !results.isEmpty else {
                throw ResultLoadError("No test attempts found.")
            }
            guard results.allSatisfy({ !$0.testID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw ResultLoadError("Test identifiers must not be empty.")
            }
            guard results.allSatisfy({ $0.duration.map { $0.isFinite && $0 >= 0 } ?? true }) else {
                throw ResultLoadError("Test durations must be finite, nonnegative values in seconds.")
            }
            guard let commitSHA = normalized(commitSHA) else { return results }
            return try results.map { result in
                if let recorded = normalized(result.environment?.commitSHA), recorded != commitSHA {
                    throw ResultLoadError("Input commit '\(recorded)' conflicts with supplied commit '\(commitSHA)'.")
                }
                return TestResult(
                    testID: result.testID,
                    status: result.status,
                    duration: result.duration,
                    timestamp: result.timestamp,
                    environment: (result.environment ?? TestEnvironment()).assigningCommit(commitSHA)
                )
            }
        } catch let error as DecodingError {
            throw ResultLoadError("\(url.path): Invalid test results JSON. \(error)")
        } catch {
            throw ResultLoadError("\(url.path): \(error.localizedDescription)")
        }
    }

    private func decodeHistory(_ data: Data) throws -> [TestResult] {
        let decoder = JSONDecoder()
        let dateFormatter = ISO8601DateFormatter()
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = fractionalFormatter.date(from: value) ?? dateFormatter.date(from: value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO 8601 timestamp.")
            }
            return date
        }
        return try decoder.decode([TestResult].self, from: data)
    }

    private func readXcodeBundle(_ url: URL, component: String) throws -> Data {
        #if os(macOS)
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcresulttool", "get", "test-results", component, "--path", url.path, "--compact"]
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ResultLoadError("xcresulttool \(component) exited with status \(process.terminationStatus). Xcode 16 or later is required.")
        }
        return data
        #else
        throw ResultLoadError("Reading .xcresult bundles requires Xcode on macOS. Export the test-results JSON on macOS first.")
        #endif
    }

    func decodeXcodeResults(_ data: Data, timestamp: Date? = nil) throws -> [TestResult] {
        let report = try JSONDecoder().decode(XcodeReport.self, from: data)
        let context = XcodeExecutionContext(
            device: report.devices.count == 1 ? report.devices.first : nil,
            configuration: report.configurations.count == 1 ? report.configurations.first : nil,
            timestamp: timestamp ?? report.startTime.map(Date.init(timeIntervalSince1970:))
        )
        return try report.testNodes.flatMap { try $0.attempts(report: report, context: context) }
    }
}

private struct XcodeRunSummary: Decodable {
    let startTime: Double?

    var timestamp: Date? { startTime.map(Date.init(timeIntervalSince1970:)) }
}

private struct XcodeDevice: Decodable, Hashable {
    let deviceId: String?
    let deviceName: String?
    let modelName: String?
    let osVersion: String?
    let platform: String?
    let architecture: String?
    let osBuildNumber: String?

    init(node: XcodeNode) {
        deviceId = node.nodeIdentifier
        deviceName = node.name
        modelName = nil
        osVersion = nil
        platform = nil
        architecture = nil
        osBuildNumber = nil
    }
}

private struct XcodeConfiguration: Decodable, Hashable {
    let configurationId: String?
    let configurationName: String?

    init(node: XcodeNode) {
        configurationId = node.nodeIdentifier
        configurationName = node.name
    }
}

private struct XcodeExecutionContext {
    var device: XcodeDevice?
    var configuration: XcodeConfiguration?
    var testPlan: String?
    var timestamp: Date?

    var environment: TestEnvironment? {
        TestEnvironment(
            deviceName: device?.deviceName,
            osVersion: device?.osVersion,
            configuration: configuration?.configurationName,
            deviceID: device?.deviceId,
            deviceModel: device?.modelName,
            platform: device?.platform,
            architecture: device?.architecture,
            testPlan: testPlan,
            configurationID: configuration?.configurationId,
            osBuildNumber: device?.osBuildNumber
        ).groupingEnvironment(includeCommit: true)
    }
}

private struct XcodeReport: Decodable {
    let testNodes: [XcodeNode]
    let devices: [XcodeDevice]
    let configurations: [XcodeConfiguration]
    let startTime: Double?

    private enum CodingKeys: String, CodingKey {
        case testNodes, devices, startTime
        case configurations = "testPlanConfigurations"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        testNodes = try container.decode([XcodeNode].self, forKey: .testNodes)
        devices = Array(Set(try container.decodeIfPresent([XcodeDevice].self, forKey: .devices) ?? []))
        configurations = Array(Set(try container.decodeIfPresent([XcodeConfiguration].self, forKey: .configurations) ?? []))
        startTime = try container.decodeIfPresent(Double.self, forKey: .startTime)
    }

    func context(for node: XcodeNode, inheriting context: XcodeExecutionContext) throws -> XcodeExecutionContext {
        var updated = context
        switch node.nodeType {
        case "Test Plan":
            updated.testPlan = node.name
        case "Device":
            updated.device = try device(for: node)
        case "Test Plan Configuration":
            let identifiers = configurations.filter { node.nodeIdentifier != nil && $0.configurationId == node.nodeIdentifier }
            var matches = identifiers.isEmpty ? configurations.filter { $0.configurationName == node.name } : identifiers
            if matches.count > 1 {
                let names = matches.filter { $0.configurationName == node.name }
                if !names.isEmpty { matches = names }
            }
            guard matches.count <= 1 else {
                throw ResultLoadError("Ambiguous Xcode test plan configuration '\(node.name)'.")
            }
            if matches.isEmpty && !configurations.isEmpty {
                throw ResultLoadError("Unrecognized Xcode test plan configuration '\(node.name)'.")
            }
            updated.configuration = matches.first ?? XcodeConfiguration(node: node)
        default:
            break
        }
        if let startTime = node.startTime {
            updated.timestamp = Date(timeIntervalSince1970: startTime)
        }
        return updated
    }

    private func device(for node: XcodeNode) throws -> XcodeDevice {
        let identifiers = devices.filter { node.nodeIdentifier != nil && $0.deviceId == node.nodeIdentifier }
        var matches = identifiers.isEmpty
            ? devices.filter { $0.deviceName == node.name || $0.modelName == node.name }
            : identifiers

        if matches.count > 1 {
            let names = matches.filter { $0.deviceName == node.name || $0.modelName == node.name }
            if !names.isEmpty { matches = names }
        }
        if matches.count > 1, let details = node.details {
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "(),;"))
            let fields = Set(details.components(separatedBy: separators))
            let versionMatches = matches.filter { device in
                device.osVersion.map { fields.contains($0) } ?? false
            }
            if !versionMatches.isEmpty { matches = versionMatches }
            let architectureMatches = matches.filter { device in
                device.architecture.map { fields.contains($0) } ?? false
            }
            if !architectureMatches.isEmpty { matches = architectureMatches }
        }
        guard matches.count <= 1 else {
            throw ResultLoadError(
                "Ambiguous Xcode device '\(node.name)': the export does not distinguish its destinations. Analyze separate result bundles for each destination."
            )
        }
        if matches.isEmpty && !devices.isEmpty {
            throw ResultLoadError("Unrecognized Xcode device '\(node.name)'.")
        }
        return matches.first ?? XcodeDevice(node: node)
    }

    func validate(_ context: XcodeExecutionContext, testID: String) throws {
        if devices.count > 1 && context.device == nil {
            throw ResultLoadError("Xcode result for \(testID) does not identify one of its multiple devices.")
        }
        if configurations.count > 1 && context.configuration == nil {
            throw ResultLoadError("Xcode result for \(testID) does not identify one of its multiple configurations.")
        }
    }
}

private struct XcodeNode: Decodable {
    let name: String
    let nodeType: String
    let nodeIdentifier: String?
    let details: String?
    let result: String?
    let durationInSeconds: Double?
    let startTime: Double?
    let children: [XcodeNode]?

    /// Find test cases and qualify their IDs with the containing test bundle.
    func attempts(
        report: XcodeReport,
        context: XcodeExecutionContext,
        bundle: String? = nil,
        suites: [String] = []
    ) throws -> [TestResult] {
        let context = try report.context(for: self, inheriting: context)
        switch nodeType {
        case "Unit test bundle", "UI test bundle":
            return try (children ?? []).flatMap { try $0.attempts(report: report, context: context, bundle: name) }
        case "Test Suite":
            return try (children ?? []).flatMap {
                try $0.attempts(report: report, context: context, bundle: bundle, suites: suites + [name])
            }
        case "Test Case":
            let identifier = nodeIdentifier ?? (suites + [name]).joined(separator: "/")
            let testID = [bundle, identifier].compactMap { $0 }.joined(separator: "/")
            return try executionAttempts(testID: testID, report: report, context: context)
        default:
            return try (children ?? []).flatMap {
                try $0.attempts(report: report, context: context, bundle: bundle, suites: suites)
            }
        }
    }

    /// Use individual executions when the report contains repetitions or test case runs.
    /// Aggregate parent results and diagnostic nodes must not count as extra attempts.
    private func executionAttempts(testID: String, report: XcodeReport, context: XcodeExecutionContext) throws -> [TestResult] {
        let context = try report.context(for: self, inheriting: context)
        let executionTypes = ["Device", "Test Plan Configuration", "Arguments", "Repetition", "Test Case Run"]
        let executions = (children ?? []).filter { executionTypes.contains($0.nodeType) }
        let identifier = nodeType == "Arguments" ? "\(testID)/\(name)" : testID

        if !executions.isEmpty {
            let attempts = try executions.flatMap {
                try $0.executionAttempts(testID: identifier, report: report, context: context)
            }
            if !attempts.isEmpty { return attempts }
        }

        guard let result else { return [] }
        try report.validate(context, testID: identifier)
        let status: TestStatus
        switch result {
        case "Passed": status = .passed
        case "Failed": status = .failed
        case "Skipped": status = .skipped
        case "Expected Failure": status = .expectedFailure
        default:
            throw ResultLoadError("Unsupported Xcode result '\(result)' for \(identifier).")
        }
        return [TestResult(
            testID: identifier,
            status: status,
            duration: durationInSeconds,
            timestamp: context.timestamp,
            environment: context.environment
        )]
    }
}
