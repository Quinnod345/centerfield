import CenterFieldDSP
import CoreAudio
import Foundation

/// Isolate the test on the same output-only AUHAL driver used by the mix.
/// The finite test signal plays even if the desk is stopped. No input opens.
@MainActor public final class SpeakerCalibrator {
    private let outputDeviceID: AudioObjectID
    private let sampleRate: Double
    private let amplitude: Float
    private var port: AudioPort?

    public init(outputDeviceID: AudioObjectID, sampleRate: Double, amplitude: Float = 0.025) {
        self.outputDeviceID = outputDeviceID
        self.sampleRate = sampleRate
        self.amplitude = min(0.045, amplitude)
    }

    public var isRunning: Bool { port != nil }

    public func start(channel: Int, expecting device: AudioDeviceSummary? = nil) throws {
        stop()
        let available = try CoreAudioRouter().listOutputDevices()
        guard let live = available.first(where: { $0.id == outputDeviceID }),
              (device ?? live).id == outputDeviceID, (device ?? live).isCurrent(in: available),
              (0..<live.outputChannelCount).contains(channel) else {
            throw FieldError("The speaker changed. Check the room before testing.")
        }
        let rate = live.sampleRate ?? sampleRate
        let candidate = try AudioPort(live.outputChannelCount, from: rate, to: rate)
        guard cf_identify(candidate.raw, Int32(channel), rate, amplitude) else {
            throw FieldError("Couldn’t prepare this speaker test.")
        }
        try candidate.start(outputDeviceID, input: false)
        port = candidate
    }

    public func stop() {
        port?.stop()
        port = nil
    }
}
