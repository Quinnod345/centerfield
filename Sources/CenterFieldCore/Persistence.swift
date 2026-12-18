import Foundation

/// A user-named snapshot of the mix that can be recalled on any device.
public struct SavedScene: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var channelCount: Int
    public var settings: CenterMixSettings
    public var speakerMap: SpeakerChannelMap?

    public init(id: UUID = UUID(), name: String, channelCount: Int, settings: CenterMixSettings) {
        self.id = id
        self.name = name
        self.channelCount = channelCount
        self.settings = settings
    }
}

/// The remembered configuration for one physical output device, keyed by its
/// stable CoreAudio UID. Channel counts and roles differ per device, so each
/// device keeps its own mix.
public struct DeviceProfile: Identifiable, Codable, Equatable, Sendable {
    public var deviceUID: String
    public var deviceName: String
    public var channelCount: Int
    public var settings: CenterMixSettings
    public var speakerMap: SpeakerChannelMap?
    public var updatedAt: Date
    public var timings: [SpeakerTiming]?
    public var labelled: Bool?

    public var id: String { deviceUID }

    public init(deviceUID: String, deviceName: String, channelCount: Int, settings: CenterMixSettings, updatedAt: Date) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.channelCount = channelCount
        self.settings = settings
        self.updatedAt = updatedAt
    }
}

/// The full persisted state of the app.
public struct PersistedConfiguration: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var preferredOutputDeviceUID: String?
    public var captureUsesSystemMix: Bool
    public var captureBundleIDs: [String]
    public var deviceProfiles: [DeviceProfile]
    public var scenes: [SavedScene]

    public init(
        version: Int = PersistedConfiguration.currentVersion,
        preferredOutputDeviceUID: String? = nil,
        captureUsesSystemMix: Bool = true,
        captureBundleIDs: [String] = [],
        deviceProfiles: [DeviceProfile] = [],
        scenes: [SavedScene] = []
    ) {
        self.version = version
        self.preferredOutputDeviceUID = preferredOutputDeviceUID
        self.captureUsesSystemMix = captureUsesSystemMix
        self.captureBundleIDs = captureBundleIDs
        self.deviceProfiles = deviceProfiles
        self.scenes = scenes
    }

    private enum CodingKeys: String, CodingKey {
        case version, preferredOutputDeviceUID, captureUsesSystemMix, captureBundleIDs, deviceProfiles, scenes
    }

    // Tolerant decode so older/newer files (missing keys) still load with defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? PersistedConfiguration.currentVersion
        preferredOutputDeviceUID = try c.decodeIfPresent(String.self, forKey: .preferredOutputDeviceUID)
        captureUsesSystemMix = try c.decodeIfPresent(Bool.self, forKey: .captureUsesSystemMix) ?? true
        captureBundleIDs = try c.decodeIfPresent([String].self, forKey: .captureBundleIDs) ?? []
        deviceProfiles = try c.decodeIfPresent([DeviceProfile].self, forKey: .deviceProfiles) ?? []
        scenes = try c.decodeIfPresent([SavedScene].self, forKey: .scenes) ?? []
    }

    public func profile(forDeviceUID uid: String) -> DeviceProfile? {
        deviceProfiles.first { $0.deviceUID == uid }
    }
}

/// File-backed configuration store. Writes a single, human-readable, atomically
/// replaced JSON document under Application Support (or an injected URL for
/// tests). Persistence is best-effort: failures never crash the app.
public final class ConfigurationStore: @unchecked Sendable {
    public let url: URL

    public init(url: URL? = nil) {
        self.url = url ?? Self.defaultURL()
    }

    public func load() -> PersistedConfiguration {
        guard let data = try? Data(contentsOf: url) else { return PersistedConfiguration() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(PersistedConfiguration.self, from: data)) ?? PersistedConfiguration()
    }

    @discardableResult
    public func save(_ configuration: PersistedConfiguration) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(configuration)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("CenterField", isDirectory: true)
            .appendingPathComponent("configuration.json", isDirectory: false)
    }
}
