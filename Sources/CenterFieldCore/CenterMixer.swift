import Foundation

public struct CenterMixSettings: Equatable, Sendable, Codable {
    public static let centerSendRange: ClosedRange<Float> = 0...6
    public static let dryGainRange: ClosedRange<Float> = 0...1.5
    public static let stereoCenterFocusRange: ClosedRange<Float> = 0...1
    public static let centerBassGuardRange: ClosedRange<Float> = 0...300

    public var centerSend: Float
    public var dryGain: Float
    public var stereoCenterFocus: Float
    public var centerBassGuardHz: Float
    public var preserveExistingCenter: Bool
    public var hardLimit: Bool
    public var channelControls: ChannelControlSet
    public var channelSends: ChannelSendSet
    public var equalizer: Equalizer?

    public init(
        centerSend: Float = 0.45,
        dryGain: Float = 1.0,
        stereoCenterFocus: Float = 0.2,
        centerBassGuardHz: Float = 0,
        preserveExistingCenter: Bool = true,
        hardLimit: Bool = true,
        channelControls: ChannelControlSet = ChannelControlSet(),
        channelSends: ChannelSendSet = ChannelSendSet()
    ) {
        self.centerSend = centerSend.clamped(to: Self.centerSendRange)
        self.dryGain = dryGain.clamped(to: Self.dryGainRange)
        self.stereoCenterFocus = stereoCenterFocus.clamped(to: Self.stereoCenterFocusRange)
        self.centerBassGuardHz = centerBassGuardHz.clamped(to: Self.centerBassGuardRange)
        self.preserveExistingCenter = preserveExistingCenter
        self.hardLimit = hardLimit
        self.channelControls = channelControls
        self.channelSends = channelSends
    }

    /// Returns a copy with per-channel controls and sends clamped to a channel
    /// count, dropping anything that doesn't fit. Used when moving a mix between
    /// devices with different channel layouts.
    public func aligned(channelCount: Int) -> CenterMixSettings {
        var copy = self
        copy.channelControls = channelControls.aligned(channelCount: channelCount)
        copy.channelSends = channelSends.aligned(channelCount: channelCount)
        return copy
    }
}

public enum CenterMixer {
    public static let standardCenterChannelIndex = 3

    public static func processPlanar(
        inputChannels: [[Float]],
        outputChannelCount: Int,
        settings: CenterMixSettings,
        speakerMap: SpeakerChannelMap? = nil,
        sampleRate: Double = 48_000
    ) -> [[Float]] {
        guard outputChannelCount > 0 else { return [] }
        let frameCount = inputChannels.map(\.count).max() ?? 0
        guard frameCount > 0 else {
            return Array(repeating: [], count: outputChannelCount)
        }

        var output = Array(
            repeating: Array(repeating: Float.zero, count: frameCount),
            count: outputChannelCount
        )

        let map = speakerMap ?? .fallback(channelCount: outputChannelCount)

        for channel in 0..<outputChannelCount {
            for frame in 0..<frameCount {
                var value = sample(inputChannels, channel: channel, frame: frame)
                if channel == map.left || channel == map.right {
                    value *= settings.dryGain
                }
                output[channel][frame] = value
            }
        }

        if inputChannels.count >= 2, let center = map.center, center < outputChannelCount {
            addHardwareCenterFill(
                inputChannels: inputChannels,
                output: &output,
                settings: settings,
                speakerMap: map
            )
        } else if inputChannels.count >= 2 && outputChannelCount == 2 {
            addStereoCenterFocus(
                inputChannels: inputChannels,
                output: &output,
                settings: settings,
                speakerMap: map
            )
        }

        applyChannelSends(&output, sends: settings.channelSends, sampleRate: sampleRate)

        if let center = map.center, center < output.count {
            highPass(
                &output[center],
                cutoffHz: settings.centerBassGuardHz,
                sampleRate: sampleRate
            )
        }

        for channel in output.indices {
            equalize(&output[channel], settings.equalizer, sampleRate)
        }
        applyChannelControls(&output, controls: settings.channelControls, sampleRate: sampleRate)

        return settings.hardLimit ? limited(output) : output
    }

    private static func addHardwareCenterFill(
        inputChannels: [[Float]],
        output: inout [[Float]],
        settings: CenterMixSettings,
        speakerMap: SpeakerChannelMap
    ) {
        guard let centerChannel = speakerMap.center else { return }
        let frameCount = output[centerChannel].count
        if !settings.preserveExistingCenter {
            output[centerChannel].removeAll(keepingCapacity: true)
            output[centerChannel] = Array(repeating: 0, count: frameCount)
        }

        for frame in 0..<frameCount {
            let l = speakerMap.left.map { sample(inputChannels, channel: $0, frame: frame) } ?? 0
            let r = speakerMap.right.map { sample(inputChannels, channel: $0, frame: frame) } ?? 0
            let center = (l + r) * 0.5 * settings.centerSend
            output[centerChannel][frame] += center
        }
    }

    private static func addStereoCenterFocus(
        inputChannels: [[Float]],
        output: inout [[Float]],
        settings: CenterMixSettings,
        speakerMap: SpeakerChannelMap
    ) {
        let frameCount = min(output[0].count, output[1].count)

        for frame in 0..<frameCount {
            let l = speakerMap.left.map { sample(inputChannels, channel: $0, frame: frame) } ?? 0
            let r = speakerMap.right.map { sample(inputChannels, channel: $0, frame: frame) } ?? 0
            let shared = (l + r) * 0.5 * settings.stereoCenterFocus
            if let left = speakerMap.left, left < output.count {
                output[left][frame] += shared
            }
            if let right = speakerMap.right, right < output.count {
                output[right][frame] += shared
            }
        }
    }

    private static func sample(_ channels: [[Float]], channel: Int, frame: Int) -> Float {
        guard channel >= 0, channel < channels.count, frame >= 0, frame < channels[channel].count else {
            return 0
        }
        return channels[channel][frame]
    }

    private static func equalize(_ samples: inout [Float], _ eq: Equalizer?, _ rate: Double) {
        guard let eq, eq.valid, eq.active, rate.isFinite, rate > 0 else { return }
        let gain = pow(10.0, eq.preampDB / 20)
        var signal = samples.map { Double($0) * gain }
        for band in eq.bands where band.active {
            let c = band.coefficients(rate: rate)
            var a = 0.0, b = 0.0
            for i in signal.indices {
                let x = signal[i], y = c.b0 * x + a
                a = c.b1 * x - c.a1 * y + b
                b = c.b2 * x - c.a2 * y
                signal[i] = y
            }
        }
        samples = signal.map { $0.isFinite && abs($0) <= 1e30 ? Float($0) : 0 }
    }

    private static func applyChannelControls(_ output: inout [[Float]], controls: ChannelControlSet, sampleRate: Double) {
        let alignedControls = controls.aligned(channelCount: output.count)
        let hasSolo = alignedControls.hasSolo

        for control in alignedControls.controls where control.channelIndex < output.count {
            if hasSolo && !control.isSoloed {
                output[control.channelIndex] = Array(repeating: 0, count: output[control.channelIndex].count)
                continue
            }

            equalize(&output[control.channelIndex], control.equalizer, sampleRate)
            let gain = control.linearGain
            guard gain != 1 else { continue }
            for frame in output[control.channelIndex].indices {
                output[control.channelIndex][frame] *= gain
            }
        }
    }

    private static func applyChannelSends(_ output: inout [[Float]], sends: ChannelSendSet, sampleRate: Double) {
        let alignedSends = sends.aligned(channelCount: output.count)
        guard !alignedSends.sends.isEmpty else { return }

        let sourceSnapshot = output
        for send in alignedSends.sends {
            let gain = send.linearGain
            guard gain != 0 else { continue }
            var source = sourceSnapshot[send.sourceChannel]
            if send.highPassHz > 0 {
                highPass(&source, cutoffHz: send.highPassHz, sampleRate: sampleRate)
            }
            equalize(&source, send.equalizer, sampleRate)
            let frameCount = min(source.count, output[send.destinationChannel].count)

            for frame in 0..<frameCount {
                output[send.destinationChannel][frame] += source[frame] * gain
            }
        }
    }

    /// Linkwitz-Riley 4th-order high-pass (24 dB/octave) applied in place — two
    /// cascaded Butterworth biquads. Used by both the center bass guard and the
    /// per-send crossovers so a duplicated signal can be stripped of bass
    /// steeply enough that an AVR's bass management doesn't double it.
    private static func highPass(
        _ channel: inout [Float],
        cutoffHz: Float,
        sampleRate: Double
    ) {
        guard cutoffHz > 0, sampleRate > 0, !channel.isEmpty else { return }
        let coeffs = BiquadHighPass(cutoffHz: cutoffHz, sampleRate: Float(sampleRate))
        var stageA = BiquadState()
        var stageB = BiquadState()
        for index in channel.indices {
            let a = coeffs.process(channel[index], &stageA)
            channel[index] = coeffs.process(a, &stageB)
        }
    }

    private static func limited(_ channels: [[Float]]) -> [[Float]] {
        channels.map { channel in
            channel.map { sample in
                sample.clamped(to: -1...1)
            }
        }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
