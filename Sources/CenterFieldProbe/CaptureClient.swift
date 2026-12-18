import AVFoundation
import CenterFieldCore
import Foundation

/// A recording app's capture path. The only permitted source here is the
/// transient input created by the current probe. No microphone fallback.
final class CaptureClient: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "dev.centerfield.probe.capture")
    private var samples = [Float]()
    private var rate: Double = 0
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    func record(_ device: AVCaptureDevice, expected: Double) throws {
        guard device.uniqueID.hasPrefix("dev.centerfield.input."), device.localizedName.hasPrefix("CenterField Check "),
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw FieldError("The test client needs prior input authorization.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        try require(session.canAddInput(input), "Recording client rejected the named input.")
        session.addInput(input)
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
                                AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2]
        try require(session.canAddOutput(output), "Recording client could not add sample output.")
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        Thread.sleep(forTimeInterval: 1.25)
        session.stopRunning()
        output.setSampleBufferDelegate(nil, queue: nil)
        let (signal, fs) = queue.sync { (Array(samples.suffix(36000)), rate) }
        try require(signal.count >= 24000 && fs > 0, "No Float32 signal reached AVFoundation.")
        let wanted = measure(signal, rate: fs, hz: 750)
        let other = measure(signal, rate: fs, hz: 1500)
        let rejection = 20 * log10(max(1e-12, other) / max(wanted, 1e-12))
        print(String(format: "AVCaptureSession selected input • frames=%d fs=%.0f amplitude=%.8f leakage=%.2f dB",
                     signal.count, fs, wanted, rejection))
        try require(abs(wanted - expected) < expected * 0.07 && rejection < -60, "Recording client received the wrong mix.")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              let buffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        rate = format.mSampleRate
        let bytes = CMBlockBufferGetDataLength(buffer)
        guard bytes % 4 == 0, bytes <= 1_048_576 else { return }
        var data = [Float](repeating: 0, count: bytes / 4)
        guard CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: bytes, destination: &data) == noErr else { return }
        let stride = max(1, Int(format.mBytesPerFrame) / 4)
        for frame in 0 ..< min(data.count / stride, CMSampleBufferGetNumSamples(sampleBuffer)) {
            samples.append(data[frame * stride])
        }
    }
}
