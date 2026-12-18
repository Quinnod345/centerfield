import CenterFieldCore
import XCTest

final class CenterMixerTests: XCTestCase {
    func testAddsLeftAndRightIntoHardwareCenter() {
        let input: [[Float]] = [
            [1.0, 0.5, -0.5],
            [0.0, 0.5, 0.5]
        ]
        let settings = CenterMixSettings(centerSend: 0.5, dryGain: 1, hardLimit: false)

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings
        )

        XCTAssertEqual(output[0], [1.0, 0.5, -0.5])
        XCTAssertEqual(output[1], [0.0, 0.5, 0.5])
        XCTAssertEqual(output[2], [0.0, 0.0, 0.0])
        XCTAssertEqual(output[3], [0.25, 0.25, 0.0])
    }

    func testCanReplaceExistingCenterChannel() {
        let input: [[Float]] = [
            [0.2],
            [0.6],
            [0.9]
        ]
        let settings = CenterMixSettings(
            centerSend: 1,
            dryGain: 1,
            preserveExistingCenter: false,
            hardLimit: false
        )

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings
        )

        XCTAssertEqual(output[2], [0.9])
        XCTAssertEqual(output[3], [0.4])
    }

    func testStereoFallbackAddsSharedCenterFocusToBothChannels() {
        let input: [[Float]] = [
            [0.4, -0.4],
            [0.2, 0.4]
        ]
        let settings = CenterMixSettings(
            centerSend: 1,
            dryGain: 1,
            stereoCenterFocus: 0.5,
            hardLimit: false
        )

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 2,
            settings: settings
        )

        XCTAssertEqual(output[0][0], 0.55, accuracy: 0.0001)
        XCTAssertEqual(output[0][1], -0.4, accuracy: 0.0001)
        XCTAssertEqual(output[1][0], 0.35, accuracy: 0.0001)
        XCTAssertEqual(output[1][1], 0.4, accuracy: 0.0001)
    }

    func testHardLimiterClampsOutput() {
        let input: [[Float]] = [
            [1.0],
            [1.0]
        ]
        let settings = CenterMixSettings(centerSend: 4, dryGain: 2, hardLimit: true)

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings
        )

        XCTAssertEqual(output[0], [1.0])
        XCTAssertEqual(output[1], [1.0])
        XCTAssertEqual(output[3], [1.0])
    }

    func testUsesAudioMidiSpeakerMapForCenterAndLFE() {
        let input: [[Float]] = [
            [0.2],
            [0.4],
            [0.8],
            [0.1],
            [0.5],
            [0.6]
        ]
        let audioMIDIMap = SpeakerChannelMap(
            left: 0,
            right: 1,
            center: 3,
            lfe: 2,
            leftSurround: 4,
            rightSurround: 5,
            channelCount: 6
        )
        let settings = CenterMixSettings(centerSend: 1, dryGain: 1, hardLimit: false)

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings,
            speakerMap: audioMIDIMap
        )

        XCTAssertEqual(output[0], [0.2])
        XCTAssertEqual(output[1], [0.4])
        XCTAssertEqual(output[2], [0.8], "LFE/subwoofer must not receive the center fill.")
        XCTAssertEqual(output[3], [0.4], "Center should preserve 0.1 and add (0.2 + 0.4) / 2.")
        XCTAssertEqual(output[4], [0.5])
        XCTAssertEqual(output[5], [0.6])
    }

    func testPerChannelGainTrimsMappedChannelsIndependently() {
        let input: [[Float]] = [
            [0.2],
            [0.4],
            [0.8],
            [0.1],
            [0.5],
            [0.6]
        ]
        let controls = ChannelControlSet(controls: [
            ChannelControl(channelIndex: 2, gainDecibels: -6),
            ChannelControl(channelIndex: 3, gainDecibels: 6),
            ChannelControl(channelIndex: 4, gainDecibels: -60)
        ])
        let settings = CenterMixSettings(
            centerSend: 1,
            dryGain: 1,
            hardLimit: false,
            channelControls: controls
        )

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings
        )

        XCTAssertEqual(output[2][0], 0.8 * controls.control(for: 2)!.linearGain, accuracy: 0.0001)
        XCTAssertEqual(output[3][0], 0.4 * controls.control(for: 3)!.linearGain, accuracy: 0.0001)
        XCTAssertEqual(output[4][0], 0, accuracy: 0.0001)
        XCTAssertEqual(output[5][0], 0.6, accuracy: 0.0001)
    }

    func testMuteAndSoloGateChannelsAfterCenterFill() {
        let input: [[Float]] = [
            [0.2],
            [0.4],
            [0.8],
            [0.1],
            [0.5],
            [0.6]
        ]
        let settings = CenterMixSettings(
            centerSend: 1,
            dryGain: 1,
            hardLimit: false,
            channelControls: ChannelControlSet(controls: [
                ChannelControl(channelIndex: 2, isMuted: true),
                ChannelControl(channelIndex: 3, isSoloed: true)
            ])
        )

        let output = CenterMixer.processPlanar(
            inputChannels: input,
            outputChannelCount: 6,
            settings: settings
        )

        XCTAssertEqual(output[0], [0])
        XCTAssertEqual(output[1], [0])
        XCTAssertEqual(output[2], [0])
        XCTAssertEqual(output[3], [0.4])
        XCTAssertEqual(output[4], [0])
        XCTAssertEqual(output[5], [0])
    }

    func testBridgeCanBleedAnyChannelIntoAnotherChannel() {
        let settings = CenterMixSettings(
            centerSend: 0,
            dryGain: 1,
            hardLimit: false,
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -6)
            ])
        )

        let output = CenterMixer.processPlanar(
            inputChannels: [
                [1.0],
                [0.0],
                [0.0],
                [0.0],
                [0.25],
                [0.0]
            ],
            outputChannelCount: 6,
            settings: settings
        )

        let expectedBleed = ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -6).linearGain
        XCTAssertEqual(output[4][0], 0.25 + expectedBleed, accuracy: 0.0001)
        XCTAssertEqual(output[0][0], 1.0, accuracy: 0.0001)
    }

    func testBridgeUsesSnapshotAndDoesNotCascadeThroughOtherBridges() {
        let settings = CenterMixSettings(
            centerSend: 0,
            hardLimit: false,
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 1, gainDecibels: 0),
                ChannelSend(sourceChannel: 1, destinationChannel: 2, gainDecibels: 0)
            ])
        )

        let output = CenterMixer.processPlanar(
            inputChannels: [
                [1.0],
                [0.0],
                [0.0]
            ],
            outputChannelCount: 3,
            settings: settings
        )

        XCTAssertEqual(output[1], [1.0])
        XCTAssertEqual(output[2], [0.0], "Bridge output should not become the source of another bridge in the same frame.")
    }

    func testBridgeFeedsDestinationBeforeTrimControls() {
        let settings = CenterMixSettings(
            centerSend: 0,
            hardLimit: false,
            channelControls: ChannelControlSet(controls: [
                ChannelControl(channelIndex: 4, gainDecibels: 6)
            ]),
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -6)
            ])
        )

        let output = CenterMixer.processPlanar(
            inputChannels: [
                [1.0],
                [0.0],
                [0.0],
                [0.0],
                [0.25],
                [0.0]
            ],
            outputChannelCount: 6,
            settings: settings
        )

        let bridgeGain = ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -6).linearGain
        let trimGain = ChannelControl(channelIndex: 4, gainDecibels: 6).linearGain
        XCTAssertEqual(output[4][0], (0.25 + bridgeGain) * trimGain, accuracy: 0.0001)
    }

    func testCenterSendCanGoHotterThanOriginalCeiling() {
        let settings = CenterMixSettings(centerSend: 4.5, hardLimit: false)

        XCTAssertEqual(settings.centerSend, 4.5)
    }

    func testCenterBassGuardAttenuatesLowCenterContent() {
        let frameCount = 4096
        let sampleRate = 48_000.0
        let lowTone = sine(frequency: 40, frameCount: frameCount, sampleRate: sampleRate)
        let highTone = sine(frequency: 1_000, frameCount: frameCount, sampleRate: sampleRate)
        let settings = CenterMixSettings(
            centerSend: 1,
            centerBassGuardHz: 140,
            hardLimit: false
        )

        let lowOutput = CenterMixer.processPlanar(
            inputChannels: [lowTone, lowTone],
            outputChannelCount: 6,
            settings: settings,
            sampleRate: sampleRate
        )
        let highOutput = CenterMixer.processPlanar(
            inputChannels: [highTone, highTone],
            outputChannelCount: 6,
            settings: settings,
            sampleRate: sampleRate
        )

        // 24 dB/oct Linkwitz-Riley: 40 Hz is ~1.8 octaves below 140 Hz, so it is
        // attenuated far more than a one-pole (6 dB/oct) ever could be.
        XCTAssertLessThan(rms(lowOutput[3]), rms(highOutput[3]) * 0.12)
    }

    func testCrossoverSlopeIsSteep() {
        let frameCount = 8192
        let sampleRate = 48_000.0
        let cutoff: Float = 120
        let belowOctave = sine(frequency: 60, frameCount: frameCount, sampleRate: sampleRate)
        let passband = sine(frequency: 2_000, frameCount: frameCount, sampleRate: sampleRate)
        let zeros = [Float](repeating: 0, count: frameCount)

        func bleed(_ tone: [Float]) -> [Float] {
            let settings = CenterMixSettings(
                centerSend: 0,
                hardLimit: false,
                channelSends: ChannelSendSet(sends: [
                    ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: 0, highPassHz: cutoff)
                ])
            )
            return CenterMixer.processPlanar(
                inputChannels: [tone, zeros, zeros, zeros, zeros, zeros],
                outputChannelCount: 6,
                settings: settings,
                sampleRate: sampleRate
            )[4]
        }

        // One octave below a 120 Hz LR4 crossover should be down well past 18 dB
        // (ratio < ~0.13). A shallow one-pole would only reach ~ -7 dB (~0.45).
        XCTAssertLessThan(rms(bleed(belowOctave)), rms(bleed(passband)) * 0.16)
    }

    func testChannelSendHighPassRemovesLowFrequencyFromBleed() {
        let frameCount = 4096
        let sampleRate = 48_000.0
        let low = sine(frequency: 40, frameCount: frameCount, sampleRate: sampleRate)
        let high = sine(frequency: 1_000, frameCount: frameCount, sampleRate: sampleRate)
        let zeros = [Float](repeating: 0, count: frameCount)

        func bleed(_ tone: [Float]) -> [Float] {
            let settings = CenterMixSettings(
                centerSend: 0,
                hardLimit: false,
                channelSends: ChannelSendSet(sends: [
                    ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: 0, highPassHz: 150)
                ])
            )
            return CenterMixer.processPlanar(
                inputChannels: [tone, zeros, zeros, zeros, zeros, zeros],
                outputChannelCount: 6,
                settings: settings,
                sampleRate: sampleRate
            )[4]
        }

        XCTAssertLessThan(
            rms(bleed(low)),
            rms(bleed(high)) * 0.12,
            "A 150 Hz LR4 crossover should strongly attenuate the 40 Hz bleed while passing 1 kHz."
        )
    }

    func testChannelSendWithoutCrossoverPassesLowFrequency() {
        let frameCount = 2048
        let sampleRate = 48_000.0
        let low = sine(frequency: 40, frameCount: frameCount, sampleRate: sampleRate)
        let zeros = [Float](repeating: 0, count: frameCount)
        let settings = CenterMixSettings(
            centerSend: 0,
            hardLimit: false,
            channelSends: ChannelSendSet(sends: [
                ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: 0, highPassHz: 0)
            ])
        )

        let output = CenterMixer.processPlanar(
            inputChannels: [low, zeros, zeros, zeros, zeros, zeros],
            outputChannelCount: 6,
            settings: settings,
            sampleRate: sampleRate
        )

        XCTAssertEqual(rms(output[4]), rms(low), accuracy: 0.02, "With the crossover off, the full bleed reaches the destination.")
    }

    private func sine(frequency: Double, frameCount: Int, sampleRate: Double) -> [Float] {
        (0..<frameCount).map { frame in
            Float(sin((Double(frame) / sampleRate) * frequency * 2 * Double.pi))
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        let sumSquares = samples.reduce(Float.zero) { total, sample in
            total + sample * sample
        }
        return sqrt(sumSquares / Float(max(1, samples.count)))
    }
}
