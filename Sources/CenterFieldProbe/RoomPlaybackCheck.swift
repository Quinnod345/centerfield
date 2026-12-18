import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import Foundation
import Synchronization

/// A separate client hears the real HAL output. Keep this test limited to the
/// preflighted, non-default digital loopback and generated audio.
@MainActor func checkRoomPlayback(_ hardware: AudioHardwareDevice, _ device: AudioDeviceSummary, in inventory: Inventory) throws {
    let fresh = try loopback(idle: true)
    guard fresh.id == hardware.id, device.id == hardware.id, device.transport == .virtual,
          device.hardwareUID == (try fresh.uid) else { throw FieldError("Loopback identity changed.") }
    let master = try monitorGain(hardware)
    let scale = pow(10, Double(master)/20)
    try require(scale > 0, "Loopback is muted. No device settings changed.")
    print("Digital loopback master \(master) dB")
    let output = Destination(device)
    let voice = FieldSource(name: "Digital test", kind: .tone(600))
    let room = ListeningRoom(layout: .stereo, source: voice.id, speakers: [.init(.left, output.id, 0), .init(.right, output.id, 1)])
    var field = try room.applying(to: .init(sources: [voice], outputs: [output]))
    let left = EQTarget.channel(output, 0)
    left.write(Equalizer(preampDB: -6), to: &field)
    field.outputs[0].setTiming(.init(delayMS: 12.5), at: 1)
    let reader = try Reader(hardware)
    func collect(_ seconds: Double) throws -> (l: [Float], r: [Float]) {
        var samples = [Float]()
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            samples.append(contentsOf: reader.stereo())
            Thread.sleep(forTimeInterval: 0.008)
        }
        try require(cf_overruns(reader.port) == 0 && samples.count > Int(48_000 * seconds),
                    "The digital reader lost audio during playback.")
        return (stride(from: 0, to: samples.count, by: 2).map { samples[$0] },
                stride(from: 1, to: samples.count, by: 2).map { samples[$0] })
    }
    func relativeDB(_ pair: (l: [Float], r: [Float])) -> Double {
        let l = measure(Array(pair.l.suffix(12_000)), rate: 48_000, hz: 600)
        let r = measure(Array(pair.r.suffix(12_000)), rate: 48_000, hz: 600)
        return 20 * log10(l / r)
    }

    let silence = try collect(0.15)
    try require((silence.l + silence.r).allSatisfy { abs($0) < 1e-6 }, "The digital loopback is in use.")
    let studio = try StudioSession(field, inventory: inventory)
    defer { studio.stop() }
    let first = try collect(0.8)
    // A new connection fades in, so a fixed threshold is crossed later on the
    // quieter channel. The half-way point of each fade does not move with level.
    guard let l = halfway(envelope(first.l, hz: 600, window: 80)),
          let r = halfway(envelope(first.r, hz: 600, window: 80)) else { throw FieldError("No room output.") }
    let delta = Int((r - l).rounded())
    let initial = relativeDB(first)
    let reference = measure(Array(first.r.suffix(12_000)), rate: 48_000, hz: 600)
    try require(abs(reference / (0.01584893 * scale) - 1) < 0.015, "Unexpected master gain on the independent reference channel.")
    try require(abs(delta - 600) <= 1, "Speaker delay was \(delta) samples, expected 600.")
    try require(abs(initial + 6) < 0.05, "Expected a −6 dB preamp, got \(initial) dB.")
    left.write(Equalizer([.init(.bell, 600, -9, 1)]), to: &field)
    try studio.adjust(field)
    let next = relativeDB(try collect(0.55))
    try require(abs(next + 9) < 0.05, "Expected a −9 dB bell, got \(next) dB.")
    let levels = studio.levels()
    try require(levels.underruns + levels.overruns == 0, "Room output dropped audio.")
    print(String(format: "PASS · live HAL speaker delay %d samples, preamp %.3f dB, live bell %.3f dB, no buffer drops", delta, initial, next))
    studio.stop()

    _ = try collect(0.25)
    let tone = SpeakerCalibrator(outputDeviceID: device.id, sampleRate: 48_000)
    try tone.start(channel: 1, expecting: device)
    defer { tone.stop() }
    let notes = try collect(1.55)
    let peak = notes.r.map(abs).max() ?? 0
    let spill = notes.l.map(abs).max() ?? 1
    let sourcePeak = Double(peak) / scale
    try require((0.024...0.02501).contains(sourcePeak) && spill < 1e-7 && notes.r.suffix(4800).allSatisfy { $0 == 0 },
                "Speaker check failed isolation, peak or finite playback. Peak \(peak), spill \(spill).")
    print(String(format: "PASS · two-note test, peak %.6f before master, %.6f after, other channel %.6f, silent by end", sourcePeak, peak, spill))
}

func checkRoomCancellation(_ field: Field, input: InputDevice) throws {
    let running = DispatchSemaphore(value: 0)
    let stopped = DispatchSemaphore(value: 0)
    let result = Mutex<String>("no result")
    let worker = Task.detached(priority: .userInitiated) {
        defer { stopped.signal() }
        do {
            _ = try RoomMeasurement.measure(in: field, input: input) { update in
                if update.speaker != nil { running.signal() }
            }
            result.withLock { $0 = "unexpected measurement" }
        } catch is CancellationError { result.withLock { $0 = "cancelled" } }
        catch { result.withLock { $0 = error.localizedDescription } }
    }
    defer { worker.cancel() }
    try require(running.wait(timeout: .now() + 6) == .success, "Sweep did not start. \(result.withLock { $0 })")
    let start = ProcessInfo.processInfo.systemUptime
    worker.cancel()
    try require(stopped.wait(timeout: .now() + 3) == .success && result.withLock { $0 == "cancelled" },
                "Sweep did not cancel. \(result.withLock { $0 })")
    print(String(format: "PASS · cancelled an active sweep in %.1f ms with no result", (ProcessInfo.processInfo.systemUptime - start) * 1e3))
}
