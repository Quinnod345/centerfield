import CenterFieldCore
import XCTest

final class SettingsCodableTests: XCTestCase {
    func testSettingsRoundTripPreservesValues() throws {
        let settings = CenterMixSettings(
            centerSend: 3.2,
            dryGain: 0.85,
            stereoCenterFocus: 0.4,
            centerBassGuardHz: 140,
            preserveExistingCenter: false,
            hardLimit: true,
            channelControls: ChannelControlSet(controls: [
                ChannelControl(channelIndex: 0, gainDecibels: -3),
                ChannelControl(channelIndex: 3, gainDecibels: 6, isSoloed: true),
                ChannelControl(channelIndex: 2, gainDecibels: -12, isMuted: true)
            ]),
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 3, gainDecibels: -6, highPassHz: 90),
                ChannelSend(sourceChannel: 1, destinationChannel: 3, gainDecibels: -6, isEnabled: false)
            ])
        )

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CenterMixSettings.self, from: data)

        XCTAssertEqual(decoded, settings)
    }

    func testRoundTrippedSettingsProduceIdenticalMix() throws {
        let settings = CenterMixSettings(
            centerSend: 2.5,
            dryGain: 0.9,
            hardLimit: false,
            channelControls: ChannelControlSet(controls: [
                ChannelControl(channelIndex: 3, gainDecibels: 4)
            ]),
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -6)
            ])
        )
        let input: [[Float]] = [[0.4], [0.2], [0.0], [0.0], [0.1], [0.0]]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CenterMixSettings.self, from: data)

        let original = CenterMixer.processPlanar(inputChannels: input, outputChannelCount: 6, settings: settings)
        let restored = CenterMixer.processPlanar(inputChannels: input, outputChannelCount: 6, settings: decoded)

        XCTAssertEqual(original, restored)
    }
}
