import AVFoundation
import CenterFieldCore
import CoreAudio
import Foundation

/// Never test a room on a physical endpoint. The default devices and every
/// microphone other than the non-default idle digital loopback are excluded.
@MainActor func checkRoom() throws {
    let d = try loopback(idle: true)
    let before = try Inventory.read()
    let inputID = try AudioHardwareSystem.shared.defaultInputDevice?.id
    guard let output = before.outputs.first(where: { $0.id == d.id && $0.outputChannelCount == 2 }),
          let input = before.inputs.first(where: { $0.id == d.id && $0.channels == 2 }),
          output.hardwareUID == input.uid, output.transport == .virtual else {
        throw FieldError("The digital loopback device is unavailable.")
    }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("Digital capture is not authorized for the probe. No permissions changed.")
    }
    let out = Destination(output)
    let source = FieldSource(name: "Calibration", kind: .system)
    var results = [Double]()
    for (speaker, mic) in [(0,0), (1,1), (0,1)] {
        _ = try loopback(idle: false)
        let address = SpeakerAddress(out.id, speaker)
        let layout = ListeningRoom(layout: .stereo, source: source.id, speakers: [
            .init(speaker == 0 ? .left : .right, out.id, speaker)
        ])
        let field = try layout.applying(to: .init(sources: [source], outputs: [out]))
        let plan: TimingPlan
        do { plan = try RoomMeasurement.measure(in: field, input: input, channel: mic) }
        catch where speaker != mic && error.localizedDescription.contains("sweeps didn’t agree") {
            print("PASS · wrong channel rejected")
            continue
        }
        guard speaker == mic, let reading = plan.corrections[address], let arrival = reading.arrivalMS,
              let score = reading.confidence, score >= 0.8, arrival >= 5 && arrival < 250 else {
            throw FieldError("Implausible speaker measurement.")
        }
        print(String(format: "PASS · loopback %d → %d, %.2f ms arrival, %.4f match", speaker+1, mic+1, arrival, score))
        results.append(arrival)
        if speaker == 0 {
            var check = field
            check.outputs[0].setTiming(.init(delayMS: 12.5, trimDB: -6), at: speaker)
            let proof = try RoomMeasurement.verify(in: check, input: input, channel: mic)
            guard let observed = proof.readings[address], let after = observed.arrivalMS,
                  let prior = reading.levelDB, let level = observed.levelDB else {
                throw FieldError("No corrected sweep reading.")
            }
            let delta = after - arrival, gain = level - prior
            print(String(format: "Corrected sweep · added delay %.3f ms, gain %+.3f dB", delta, gain))
            try require(abs(delta - 12.5) <= 2 && abs(gain + 6) < 0.25, "Measured correction missed its target.")
        }
    }
    let verification = ListeningRoom(layout: .stereo, source: source.id, speakers: [.init(.left, out.id, 0)])
    try checkRoomCancellation(verification.applying(to: .init(sources: [source], outputs: [out])), input: input)
    try checkRoomPlayback(d, output, in: before)
    let after = try Inventory.read()
    try require(results.count == 2 && before.defaultID == after.defaultID, "Default output changed during measurement.")
    try require(try AudioHardwareSystem.shared.defaultInputDevice?.id == inputID, "Default input changed during measurement.")
}
