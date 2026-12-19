import AVFoundation
import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import Foundation
import os

/// One channel of a real microphone with the HAL's timestamps, so a sound in
/// the room can be placed on the uptime clock the mixer and the desk use.
final class RoomEar {
    struct Take {
        let samples: [Float]
        /// The uptime of the first frame of every buffer the microphone delivered.
        let stamps: [(frame: Int, time: Double)]

        func time(_ frame: Double) -> Double {
            let stamp = stamps.last { Double($0.frame) <= frame } ?? stamps[0]
            return stamp.time + (frame - Double(stamp.frame)) / 48_000
        }

        func frame(at time: Double) -> Int {
            let stamp = stamps.last { $0.time <= time } ?? stamps[0]
            return stamp.frame + Int(((time - stamp.time) * 48_000).rounded())
        }
    }

    private struct Tape {
        var samples = [Float]()
        var stamps = [(frame: Int, host: UInt64)]()
    }

    private let device: AudioObjectID
    private var proc: AudioDeviceIOProcID?
    private let tape = OSAllocatedUnfairLock(initialState: Tape())
    private let scale: Double
    private let offset: Double
    /// Seconds between a sound at the capsule and the stamp on its frame.
    let latency: Double
    let name: String

    init(_ hardware: AudioHardwareDevice) throws {
        device = hardware.id
        name = (try? hardware.name) ?? "microphone"
        guard try hardware.nominalSampleRate == 48_000 else { throw FieldError("\(name) is not at 48 kHz.") }
        let stream = ((try? hardware.streams) ?? []).compactMap { s -> Int? in
            guard (try? s.direction) == .input else { return nil }
            return try? s.latency
        }.max() ?? 0
        latency = Double(((try? hardware.inputLatency) ?? 0) + stream) / 48_000
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        scale = Double(info.numer) / Double(info.denom) / 1e9
        offset = ProcessInfo.processInfo.systemUptime - Double(mach_absolute_time()) * scale
        guard abs(offset) < 0.001 else { throw FieldError("The uptime clock and the audio clock disagree.") }
        var id: AudioDeviceIOProcID?
        let tape = tape
        let status = AudioDeviceCreateIOProcIDWithBlock(&id, device, nil) { _, input, time, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, let data = first.mData, first.mNumberChannels > 0 else { return }
            let width = Int(first.mNumberChannels)
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size / width
            let floats = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count * width)
            let host = time.pointee.mHostTime
            tape.withLockUnchecked { tape in
                tape.stamps.append((tape.samples.count, host))
                for i in 0 ..< count { tape.samples.append(floats[i * width]) }
            }
        }
        guard status == 0, let id else { throw FieldError("The microphone reader failed \(status).") }
        proc = id
        tape.withLock { $0.samples.reserveCapacity(48_000 * 90) }
        let started = AudioDeviceStart(device, id)
        guard started == 0 else { throw FieldError("The microphone reader did not start \(started).") }
    }

    deinit {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
    }

    func take() -> Take {
        let copy = tape.withLock { $0 }
        return Take(samples: copy.samples, stamps: copy.stamps.map { ($0.frame, Double($0.host) * scale + offset) })
    }
}

/// The outputs and AirPlay receivers this Mac can reach, with the delay each reports.
func listRealOutputs() throws {
    let inventory = try Inventory.read()
    for device in inventory.outputs {
        print(String(format: "output   %@ · %@ · %d ch · reports %@", device.name, device.transport.label,
                     device.outputChannelCount, device.latencyMS.map { String(format: "%.1f ms", $0) } ?? "no delay"))
    }
    for receiver in inventory.receivers {
        print("receiver \(receiver.name)\(receiver.needsPairing ? " · needs pairing in Control Center" : "")")
    }
    if let mic = try system.defaultInputDevice {
        print("input    \((try? mic.name) ?? "?") · \(Int((try? mic.nominalSampleRate) ?? 0)) Hz")
    }
}

/// Find a real output by name. An AirPlay receiver that has no driver yet is
/// asked for one, the way Find speakers does in the app.
func realOutput(named wanted: String) throws -> (AudioDeviceSummary, Inventory) {
    var inventory = try Inventory.read()
    func match(_ outputs: [AudioDeviceSummary]) -> AudioDeviceSummary? {
        let real = outputs.filter { $0.transport != .virtual }
        return real.first { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
            ?? real.first { $0.name.localizedCaseInsensitiveContains(wanted) }
    }
    if let device = match(inventory.outputs) { return (device, inventory) }
    let receivers = inventory.receivers
    guard let receiver = receivers.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame })
        ?? receivers.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }) else {
        throw FieldError("No output or receiver named \(wanted). Outputs: \(inventory.outputs.map(\.name)). Receivers: \(receivers.map(\.name)).")
    }
    let made = try AirPlay.request(receiver)
    for _ in 0 ..< 60 {
        Thread.sleep(forTimeInterval: 0.25)
        inventory = try Inventory.read()
        if let device = inventory.outputs.first(where: { made.contains($0.id) }) ?? match(inventory.outputs) {
            return (device, inventory)
        }
    }
    throw FieldError("\(receiver.name) did not become an output.")
}

/// Where a tone's level steps up between two frames: the split that leaves the
/// least squared error when the power on each side is replaced by its mean.
/// It uses every frame on both sides, so it still finds the rise of a tone the
/// room's noise nearly covers, where a threshold would fire on the noise.
func rise(_ level: [Double], from: Int, to: Int) -> (frame: Int, before: Double, after: Double)? {
    let count = to - from
    guard from >= 0, to <= level.count, count > 4_800 else { return nil }
    var sum = [Double](repeating: 0, count: count + 1), squares = [Double](repeating: 0, count: count + 1)
    for i in 0 ..< count {
        let power = level[from + i] * level[from + i]
        sum[i + 1] = sum[i] + power
        squares[i + 1] = squares[i] + power * power
    }
    var best = (cost: Double.infinity, split: 0)
    for k in 480 ..< count - 480 {
        let left = sum[k], right = sum[count] - left
        let cost = squares[count] - left * left / Double(k) - right * right / Double(count - k)
        if cost < best.cost { best = (cost, k) }
    }
    let k = best.split
    return (from + k, sum[k] / Double(k), (sum[count] - sum[k]) / Double(count - k))
}

/// The same reading taken of the mixer's own fade, in frames after the fade
/// begins. Subtracting it moves a reading back to where the sound started,
/// whatever window measured it.
func riseOffset(window: Int) -> Double {
    let start = 48_000, ramp = Int(Arrival.ramp * 48_000)
    let tone = (0 ..< 96_000).map { i -> Float in
        let gain = i < start ? 0 : i < start + ramp ? 0.5 - 0.5 * cos(Double.pi * Double(i - start) / Double(ramp)) : 1
        return Float(gain * sin(2 * Double.pi * 1500 * Double(i) / 48_000))
    }
    let found = rise(envelope(tone, hz: 1500, window: window), from: start - 24_000, to: start + 40_000)
    return Double((found?.frame ?? start) - start)
}

/// A new connection on the live mixer, played by a real speaker and heard by
/// this Mac's microphone. The loopback check proves the mixer's own timing to
/// a fraction of a frame. This one asks the question the loopback cannot: does
/// a wireless or built-in speaker really sound when its device said it would?
/// The answer includes the sound's trip across the room, about 3 ms a metre,
/// and from another room the time the tone takes to build there.
@MainActor func checkHeard(_ wanted: String, trials: Int, gainDB: Float) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    let (device, inventory) = try realOutput(named: wanted)
    let out = Destination(device)
    // The mixer needs one cable to run. Keep it 60 dB down: a tone at full
    // level would put its own harmonics from a real speaker under the one being timed.
    let steady = FieldSource(name: "Signal A", kind: .tone(750))
    let fresh = FieldSource(name: "Signal B", kind: .tone(1500))
    var field = Field(sources: [steady, fresh], outputs: [out])
    field.connect(steady.id, to: out.id, gainDB: -60)
    let delay = inventory.pathDelay(out, in: field)
    print(String(format: "Output %@ · %@ · reports %@ · the mixer adds %.1f ms · heard by %@",
                 device.name, device.transport.label,
                 device.latencyMS.map { String(format: "%.1f ms", $0) } ?? "no delay (assumed \(device.isAirPlay ? "2500" : "0") ms)",
                 (delay - (device.latencyMS ?? (device.isAirPlay ? 2_500 : 0)) / 1000) * 1000, (try? mic.name) ?? "?"))
    let ear = try RoomEar(mic)
    let session = try StudioSession(field, inventory: inventory)
    defer { session.stop() }
    // Let the output start and the room go quiet before anything is timed.
    Thread.sleep(forTimeInterval: delay + 2.0)

    // 10 ms of whole cycles times a speaker beside the microphone to a
    // millisecond. A faint one needs a longer look, which costs sharpness.
    let windows = [480, 1_920, 4_800]
    let offsets = windows.map(riseOffset)
    var errors = [Double](), used = 0
    for trial in 1 ... trials {
        var next = field
        next.connect(fresh.id, to: out.id, gainDB: gainDB)
        guard let path = next.paths.last, path.from == fresh.id else { throw FieldError("No new connection.") }
        let commit = ProcessInfo.processInfo.systemUptime
        try session.adjust(next)
        guard let mark = session.levels().arrivals[path.id] else { throw FieldError("The mixer gave no arrival.") }
        Thread.sleep(forTimeInterval: mark.wait + 1.5)
        let take = ear.take()
        let x = take.samples, n = x.count
        let committed = take.frame(at: commit)
        try require(committed > 24_000 && n - committed > 48_000, "Not enough microphone audio around the connection.")
        if let folder = ProcessInfo.processInfo.environment["CF_HEARD_DUMP"] {
            // The raw take, for working out a reading by hand: 48 kHz mono Float32 and the frames that matter.
            let url = URL(fileURLWithPath: folder)
            try x.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: url.appendingPathComponent("take-\(trial).f32"))
            let note = String(format: "{\"committed\": %d, \"landing\": %d, \"latency\": %.6f, \"hold\": %.6f, \"wait\": %.6f, \"mic\": %.6f}",
                              committed, take.frame(at: mark.landing), mark.latency, mark.hold, mark.wait, ear.latency)
            try note.write(to: url.appendingPathComponent("take-\(trial).json"), atomically: true, encoding: .utf8)
        }
        // The sharpest window that shows the tone at least 6 dB over the room.
        var reading: (frame: Double, over: Double, window: Int)?
        var faintest = -Double.infinity
        for (window, offset) in zip(windows, offsets) {
            let level = envelope(x, hz: 1500, window: window)
            guard let found = rise(level, from: committed - 24_000, to: n - window) else { continue }
            let over = 10 * log10(max(found.after, 1e-18) / max(found.before, 1e-18))
            faintest = max(faintest, over)
            if over >= 6 {
                reading = (Double(found.frame) - offset, over, window)
                break
            }
        }
        if let reading {
            // Where the fade began, on the clock the mixer made its promise on.
            let heard = take.time(reading.frame) - ear.latency
            let error = (heard - mark.landing) * 1000
            errors.append(error)
            used = max(used, reading.window)
            let health = session.levels()
            print(String(format: "Arrival %d · device delay %.1f ms, hold %.1f ms · heard %.1f ms after the connection, "
                             + "predicted %.1f ms, %+.1f ms · tone %.0f dB over the room in %d ms looks%@",
                         trial, mark.latency * 1000, mark.hold * 1000, (heard - mark.started) * 1000, mark.wait * 1000, error,
                         reading.over, reading.window / 48,
                         health.underruns + health.overruns == 0 ? "" : " · \(health.underruns) underruns and \(health.overruns) overruns so far"))
        } else {
            print(String(format: "Arrival %d · not heard (%.1f dB over the room)", trial, faintest))
        }
        try session.adjust(field)
        Thread.sleep(forTimeInterval: delay + 1.2)
    }
    let levels = session.levels()
    guard errors.count >= max(2, (trials + 1) / 2) else {
        throw FieldError("The microphone heard \(errors.count) of \(trials) arrivals. The speaker may be out of earshot or turned down.")
    }
    let sorted = errors.sorted()
    let middle = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    print(String(format: "RESULT · %@ · %d of %d arrivals heard, the middle one %+.1f ms from the prediction, %.1f ms between the earliest and latest · "
                     + "looks of up to %d ms · microphone delay %.1f ms removed · underruns %d, overruns %d (one frame is 16.7 ms)",
                 device.name, errors.count, trials, middle, sorted[sorted.count - 1] - sorted[0], used / 48,
                 ear.latency * 1000, levels.underruns, levels.overruns))
}

/// Can this Mac's microphone hear a speaker at all? Plays the test tone through
/// one real output for a few seconds and prints its level at the microphone each
/// second, against the room before it started. Run it before `heard`: a
/// television can take several seconds to wake, and a speaker in another room
/// is never heard.
@MainActor func checkAudible(_ wanted: String, seconds: Int, gainDB: Float) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    let (device, inventory) = try realOutput(named: wanted)
    let out = Destination(device)
    let steady = FieldSource(name: "Signal A", kind: .tone(750))
    let fresh = FieldSource(name: "Signal B", kind: .tone(1500))
    var field = Field(sources: [steady, fresh], outputs: [out])
    field.connect(steady.id, to: out.id, gainDB: -60)
    let ear = try RoomEar(mic)
    let session = try StudioSession(field, inventory: inventory)
    defer { session.stop() }
    Thread.sleep(forTimeInterval: 2.0)
    let before = ear.take().samples
    // The tone's mean power over a second, in 100 ms looks.
    func power(_ x: [Float]) -> Double {
        let level = envelope(Array(x.suffix(48_000)), hz: 1500, window: 4_800)[2_400 ..< 45_600]
        return level.reduce(0) { $0 + $1 * $1 } / Double(level.count)
    }
    let quiet = power(before)
    var next = field
    next.connect(fresh.id, to: out.id, gainDB: gainDB)
    let connected = ProcessInfo.processInfo.systemUptime
    try session.adjust(next)
    print("Output \(device.name) · \(device.transport.label) · tone at \(Int(gainDB)) dB for \(seconds) s · heard by \((try? mic.name) ?? "?")")
    var best = -Double.infinity
    for second in 1 ... seconds {
        Thread.sleep(forTimeInterval: 1.0)
        let x = ear.take().samples
        let over = 10 * log10(max(power(x), 1e-18) / max(quiet, 1e-18))
        best = max(best, over)
        print(String(format: "second %2d · tone %+.1f dB over the room", second, over))
    }
    try session.adjust(field)
    Thread.sleep(forTimeInterval: 0.3)
    if let folder = ProcessInfo.processInfo.environment["CF_HEARD_DUMP"] {
        let all = ear.take()
        let url = URL(fileURLWithPath: folder)
        try all.samples.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: url.appendingPathComponent("audible.f32"))
        try "{\"connected\": \(all.frame(at: connected))}".write(to: url.appendingPathComponent("audible.json"), atomically: true, encoding: .utf8)
    }
    print(String(format: "RESULT · %@ · loudest %+.1f dB over the room · %@", device.name, best,
                 best >= 6 ? "the microphone hears it" : "the microphone does not hear it"))
}

/// Record this Mac's microphone to a file of 32-bit floats at 48 kHz and print
/// the uptime of its first frame. It plays nothing. It is for timing a sound
/// that something else is sending, such as a speaker fed outside the mixer.
@MainActor func recordEar(seconds: Double, to file: String) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    let ear = try RoomEar(mic)
    Thread.sleep(forTimeInterval: seconds)
    let heard = ear.take()
    try heard.samples.withUnsafeBufferPointer { Data(buffer: $0) }.write(to: URL(fileURLWithPath: file))
    print(String(format: "Recorded · %d frames from %@ · first frame at uptime %.6f s · microphone delay %.2f ms",
                 heard.samples.count, ear.name, heard.time(0), ear.latency * 1000))
}
