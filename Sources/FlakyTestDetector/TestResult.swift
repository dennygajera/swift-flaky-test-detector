import Foundation

public enum TestStatus: String, Codable {
    case passed
    case failed
    case skipped
    case expectedFailure
}

/// Identifies the conditions under which a test was executed.
public struct TestEnvironment: Codable, Hashable {
    public let deviceName: String?
    public let osVersion: String?
    public let commitSHA: String?
    public let configuration: String?
    public let deviceID: String?
    public let deviceModel: String?
    public let platform: String?
    public let architecture: String?
    public let testPlan: String?
    public let configurationID: String?
    public let osBuildNumber: String?

    public init(
        deviceName: String? = nil,
        osVersion: String? = nil,
        commitSHA: String? = nil,
        configuration: String? = nil,
        deviceID: String? = nil,
        deviceModel: String? = nil,
        platform: String? = nil,
        architecture: String? = nil,
        testPlan: String? = nil,
        configurationID: String? = nil,
        osBuildNumber: String? = nil
    ) {
        self.deviceName = deviceName
        self.osVersion = osVersion
        self.commitSHA = commitSHA
        self.configuration = configuration
        self.deviceID = deviceID
        self.deviceModel = deviceModel
        self.platform = platform
        self.architecture = architecture
        self.testPlan = testPlan
        self.configurationID = configurationID
        self.osBuildNumber = osBuildNumber
    }

    /// A deterministic, readable description of a group's recorded conditions.
    public var label: String {
        let fields: [(String, String?)] = [
            ("Device", deviceName), ("Model", deviceModel), ("Device ID", deviceID),
            ("Platform", platform), ("OS", osVersion), ("OS build", osBuildNumber),
            ("Architecture", architecture), ("Plan", testPlan), ("Configuration", configuration),
            ("Configuration ID", configurationID), ("Commit", commitSHA)
        ]
        return fields.compactMap { title, value in value.map { "\(title): \($0)" } }.joined(separator: " · ")
    }

    var sortValues: [String] {
        [deviceName, deviceModel, deviceID, platform, osVersion, osBuildNumber, architecture,
         testPlan, configuration, configurationID, commitSHA].map { $0 ?? "" }
    }

    func groupingEnvironment(includeCommit: Bool) -> TestEnvironment? {
        let environment = TestEnvironment(
            deviceName: normalized(deviceName),
            osVersion: normalized(osVersion),
            commitSHA: includeCommit ? normalized(commitSHA) : nil,
            configuration: normalized(configuration),
            deviceID: normalized(deviceID),
            deviceModel: normalized(deviceModel),
            platform: normalized(platform),
            architecture: normalized(architecture),
            testPlan: normalized(testPlan),
            configurationID: normalized(configurationID),
            osBuildNumber: normalized(osBuildNumber)
        )
        return environment.sortValues.allSatisfy(\.isEmpty) ? nil : environment
    }

    func assigningCommit(_ sha: String) -> TestEnvironment {
        TestEnvironment(
            deviceName: deviceName, osVersion: osVersion, commitSHA: sha, configuration: configuration,
            deviceID: deviceID, deviceModel: deviceModel, platform: platform, architecture: architecture,
            testPlan: testPlan, configurationID: configurationID, osBuildNumber: osBuildNumber
        )
    }
}

func normalized(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

/// One observed execution of a test. Every record counts as a separate attempt.
public struct TestResult: Codable {
    public let testID: String
    public let status: TestStatus
    public let duration: Double?
    public let timestamp: Date?
    public let environment: TestEnvironment?

    public init(
        testID: String,
        status: TestStatus,
        duration: Double? = nil,
        timestamp: Date? = nil,
        environment: TestEnvironment? = nil
    ) {
        self.testID = testID
        self.status = status
        self.duration = duration
        self.timestamp = timestamp
        self.environment = environment
    }
}
