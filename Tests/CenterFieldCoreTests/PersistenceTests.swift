import CenterFieldCore
import XCTest

final class PersistenceTests: XCTestCase {
    private func makeTempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("centerfield-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("configuration.json", isDirectory: false)
    }

    func testLoadingMissingFileReturnsDefaults() {
        let config = ConfigurationStore(url: makeTempURL()).load()
        XCTAssertEqual(config, PersistedConfiguration())
        XCTAssertTrue(config.captureUsesSystemMix)
        XCTAssertTrue(config.deviceProfiles.isEmpty)
        XCTAssertTrue(config.scenes.isEmpty)
    }

    func testRoundTripPreservesProfilesScenesAndCrossover() {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let settings = CenterMixSettings(
            centerSend: 2.5,
            channelControls: ChannelControlSet(controls: [ChannelControl(channelIndex: 3, gainDecibels: 4)]),
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -10, highPassHz: 100)
            ])
        )
        let config = PersistedConfiguration(
            preferredOutputDeviceUID: "AVR-UID",
            captureUsesSystemMix: false,
            captureBundleIDs: ["com.apple.Music"],
            deviceProfiles: [
                DeviceProfile(deviceUID: "AVR-UID", deviceName: "Denon", channelCount: 6, settings: settings, updatedAt: Date(timeIntervalSince1970: 1_000_000))
            ],
            scenes: [SavedScene(name: "Movie night", channelCount: 6, settings: settings)]
        )

        let store = ConfigurationStore(url: url)
        XCTAssertTrue(store.save(config))

        let reloaded = ConfigurationStore(url: url).load()
        XCTAssertEqual(reloaded, config)
        XCTAssertEqual(reloaded.preferredOutputDeviceUID, "AVR-UID")
        XCTAssertEqual(reloaded.captureBundleIDs, ["com.apple.Music"])
        XCTAssertEqual(reloaded.deviceProfiles.first?.settings.channelSends.sends.first?.highPassHz, 100)
        XCTAssertEqual(reloaded.scenes.first?.name, "Movie night")
    }

    func testTolerantDecodeFillsMissingKeys() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"preferredOutputDeviceUID":"OnlyThisKey"}"#.data(using: .utf8)!.write(to: url)

        let config = ConfigurationStore(url: url).load()
        XCTAssertEqual(config.preferredOutputDeviceUID, "OnlyThisKey")
        XCTAssertTrue(config.captureUsesSystemMix)
        XCTAssertEqual(config.version, PersistedConfiguration.currentVersion)
        XCTAssertTrue(config.deviceProfiles.isEmpty)
    }

    func testCorruptFileFallsBackToDefaults() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "not json at all".data(using: .utf8)!.write(to: url)

        XCTAssertEqual(ConfigurationStore(url: url).load(), PersistedConfiguration())
    }
}
