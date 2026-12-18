import AVFoundation
import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import Foundation
import os

/// Reads the digital loopback with the HAL's own timestamps, so a sample can
/// be placed on the uptime clock the mixer and the desk both use.
final class TimedReader {
    struct Take {
        let left: [Float]
        let right: [Float]
        /// The uptime of the first frame of every buffer the device delivered.
        let stamps: [(frame: Int, time: Double)]

        /// Uptime of a frame. Frames may fall between samples.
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
    /// Seconds per host tick, and what to add to reach `ProcessInfo.systemUptime`.
    private let scale: Double
    private let offset: Double

    init(_ hardware: AudioHardwareDevice) throws {
        device = hardware.id
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        scale = Double(info.numer) / Double(info.denom) / 1e9
        offset = ProcessInfo.processInfo.systemUptime - Double(mach_absolute_time()) * scale
        guard abs(offset) < 0.001 else { throw FieldError("The uptime clock and the audio clock disagree.") }
        var id: AudioDeviceIOProcID?
        let tape = tape
        let status = AudioDeviceCreateIOProcIDWithBlock(&id, device, nil) { _, input, time, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, let data = first.mData else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let floats = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
            let host = time.pointee.mHostTime
            tape.withLockUnchecked { tape in
                tape.stamps.append((tape.samples.count / 2, host))
                if first.mNumberChannels == 2 {
                    tape.samples.append(contentsOf: floats)
                } else if list.count == 2, let other = list[1].mData {
                    let right = UnsafeBufferPointer(start: other.assumingMemoryBound(to: Float.self), count: count)
                    for i in 0 ..< count { tape.samples.append(floats[i]); tape.samples.append(right[i]) }
                }
            }
        }
        guard status == 0, let id else { throw FieldError("Loopback reader failed \(status).") }
        proc = id
        tape.withLock { $0.samples.reserveCapacity(48_000 * 2 * 20) }
        let started = AudioDeviceStart(device, id)
        guard started == 0 else { throw FieldError("Loopback reader did not start \(started).") }
    }

    deinit {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
    }

    /// Everything heard so far.
    func take() -> Take {
        let copy = tape.withLock { $0 }
        return Take(left: stride(from: 0, to: copy.samples.count - 1, by: 2).map { copy.samples[$0] },
                    right: stride(from: 1, to: copy.samples.count, by: 2).map { copy.samples[$0] },
                    stamps: copy.stamps.map { ($0.frame, Double($0.host) * scale + offset) })
    }
}

/// The amplitude of one tone around every frame. The window must hold whole
/// cycles of every steady tone in the signal, so the others cancel exactly.
func envelope(_ x: [Float], hz: Double, window: Int) -> [Double] {
    let n = x.count, half = window / 2
    var re = [Double](repeating: 0, count: n + 1), im = [Double](repeating: 0, count: n + 1)
    for i in 0 ..< n {
        let phase = 2 * Double.pi * hz * Double(i) / 48_000
        re[i + 1] = re[i] + Double(x[i]) * cos(phase)
        im[i + 1] = im[i] + Double(x[i]) * sin(phase)
    }
    var out = [Double](repeating: 0, count: n)
    guard n > window else { return out }
    for i in half ..< n - half {
        out[i] = 2 * hypot(re[i + half] - re[i - half], im[i + half] - im[i - half]) / Double(window)
    }
    return out
}

/// A steady tone fitted over a span of whole cycles. Returns the tone at any frame.
func steadyTone(_ x: [Float], hz: Double, over span: Range<Int>) -> (Double) -> Double {
    var re = 0.0, im = 0.0
    for i in span {
        let phase = 2 * Double.pi * hz * Double(i) / 48_000
        re += Double(x[i]) * cos(phase)
        im += Double(x[i]) * sin(phase)
    }
    let scale = 2 / Double(span.count)
    return { frame in
        let phase = 2 * Double.pi * hz * frame / 48_000
        return scale * (re * cos(phase) + im * sin(phase))
    }
}

/// The half-way point of a tone's fade-in, to a fraction of a frame. The
/// answer does not depend on how loud the tone ends up.
func halfway(_ envelope: [Double], from: Int = 0) -> Double? {
    let settled = envelope.suffix(9_600).prefix(7_200).sorted()
    guard settled.count == 7_200 else { return nil }
    let level = settled[settled.count / 2] / 2
    guard level > 1e-5, let i = (max(1, from) ..< envelope.count).first(where: { envelope[$0] >= level }) else { return nil }
    return Double(i - 1) + (level - envelope[i - 1]) / (envelope[i] - envelope[i - 1])
}

/// A new connection on the live mixer, heard through the digital loopback.
/// The sound has to stay away for its hold, come up with no click, land when
/// the mixer said it would, and leave the connection already playing alone.
@MainActor func checkArrival() throws {
    let hardware = try loopback(idle: true)
    let inventory = try Inventory.read()
    guard let device = inventory.outputs.first(where: { $0.id == hardware.id && $0.outputChannelCount == 2 }),
          device.transport == .virtual else { throw FieldError("The digital loopback device is unavailable.") }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("Digital capture is not authorized for the probe. No permissions changed.")
    }
    let out = Destination(device)
    let steady = FieldSource(name: "Signal A", kind: .tone(750))
    let fresh = FieldSource(name: "Signal B", kind: .tone(1500))
    var field = Field(sources: [steady, fresh], outputs: [out], headphoneID: out.id)
    field.connect(steady.id, to: out.id, gainDB: -6)
    let reader = try TimedReader(hardware)
    Thread.sleep(forTimeInterval: 0.2)
    try require(reader.take().left.allSatisfy { abs($0) < 1e-6 }, "The digital loopback is in use.")
    let session = try StudioSession(field, inventory: inventory)
    defer { session.stop() }
    Thread.sleep(forTimeInterval: 1.0)

    let frame = 1000.0 / 60
    let ramp = Arrival.ramp * 48_000
    var worst = 0.0
    for trial in 1 ... 3 {
        var next = field
        next.connect(fresh.id, to: out.id, gainDB: -6)
        guard let path = next.paths.last, path.from == fresh.id else { throw FieldError("No new connection.") }
        let commit = ProcessInfo.processInfo.systemUptime
        try session.adjust(next)
        guard let mark = session.levels().arrivals[path.id] else { throw FieldError("The mixer gave no arrival.") }
        Thread.sleep(forTimeInterval: 0.75)
        let take = reader.take()
        let x = take.left, n = x.count
        let committed = take.frame(at: commit)
        try require(committed > 12_800 && n - committed > 24_000, "Not enough loopback audio around the connection.")

        // The tone that was already playing, from before the connection, carried forward.
        let before = steadyTone(x, hz: 750, over: committed - 9_600 ..< committed)
        let level = envelope(x, hz: 1500, window: 64)
        guard let half = halfway(level, from: committed) else { throw FieldError("The new connection never arrived.") }
        let after = steadyTone(x.enumerated().map { $1 - Float(before(Double($0))) }, hz: 1500, over: n - 9_600 ..< n - 3_200)
        let loud = envelope(Array(x[(n - 9_600)...]), hz: 1500, window: 64).sorted()[4_800]

        // Slide a raised-cosine fade under the recording until nothing else is left.
        func leftover(_ start: Double) -> (peak: Double, energy: Double) {
            var peak = 0.0, energy = 0.0
            for i in Int(start) - 240 ..< Int(start + ramp) + 240 {
                let u = Double(i) - start
                let gain = u <= 0 ? 0 : u >= ramp ? 1 : 0.5 - 0.5 * cos(.pi * u / ramp)
                let rest = Double(x[i]) - before(Double(i)) - gain * after(Double(i))
                peak = max(peak, abs(rest))
                energy += rest * rest
            }
            return (peak, energy)
        }
        var start = half - ramp / 2, best = leftover(start)
        for step in -48 ... 48 {
            let candidate = half - ramp / 2 + Double(step) / 4
            let result = leftover(candidate)
            if result.energy < best.energy { start = candidate; best = result }
        }

        // Before the fade begins there is only the tone that was already there.
        var held = 0.0
        for i in committed ..< Int(start) - 1 { held = max(held, abs(Double(x[i]) - before(Double(i)))) }
        let heard = take.time(start)
        let error = (heard - mark.landing) * 1000
        worst = max(worst, abs(error))
        let silence = 20 * log10(max(held, 1e-12) / loud), click = 20 * log10(max(best.peak, 1e-12) / loud)
        print(String(format: "Arrival %d · asked to hold %.1f ms, device delay %.1f ms · sound %.1f ms after the connection, "
                         + "predicted %.1f ms, error %+.2f ms", trial, mark.hold * 1000, mark.latency * 1000,
                     (heard - mark.started) * 1000, mark.wait * 1000, error))
        print(String(format: "           before the fade, everything but the first tone is %.1f dB below the new one · "
                         + "the fade follows its curve to %.1f dB", silence, click))
        try require(abs(error) <= frame, "The sound landed \(error) ms from the prediction.")
        try require(silence < -80, "The connection was not silent for its hold, or the first tone changed.")
        try require(click < -40, "The fade did not follow its curve. Something clicked.")

        try session.adjust(field)
        Thread.sleep(forTimeInterval: 0.6)
    }
    let levels = session.levels()
    try require(levels.underruns + levels.overruns == 0, "The mixer dropped audio.")
    print(String(format: "PASS · three live connections landed within %.2f ms of the mixer's prediction (one frame is %.1f ms)", worst, frame))
}

/// The room replay's ticks through the real output path, heard through the
/// digital loopback. Each tick has to leave on the frame the schedule and the
/// room's delay lines give it, and the first has to leave when the rings are
/// drawn from. The second room is a millisecond out of line on purpose.
@MainActor func checkTicks() throws {
    let hardware = try loopback(idle: true)
    let inventory = try Inventory.read()
    guard let device = inventory.outputs.first(where: { $0.id == hardware.id && $0.outputChannelCount == 2 }),
          device.transport == .virtual else { throw FieldError("The digital loopback device is unavailable.") }
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("Digital capture is not authorized for the probe. No permissions changed.")
    }
    let out = Destination(device)
    let source = FieldSource(name: "Calibration", kind: .system)
    let left = SpeakerAddress(out.id, 0), right = SpeakerAddress(out.id, 1)
    let room = ListeningRoom(layout: .stereo, source: source.id, speakers: [.init(.left, out.id, 0), .init(.right, out.id, 1)])
    let reader = try TimedReader(hardware)
    Thread.sleep(forTimeInterval: 0.2)

    func find(_ channel: [Float], from: Int) -> Int? {
        let tick = RoomTicks.tick
        var best = 0.0, at: Int?
        guard channel.count - tick.count > from else { return nil }
        for i in from ..< channel.count - tick.count {
            var sum = 0.0
            for k in 0 ..< tick.count { sum += Double(channel[i + k]) * Double(tick[k]) }
            if sum > best { best = sum; at = i }
        }
        return best > 1e-6 ? at : nil
    }

    var worst = 0.0, latest = 0.0
    // A room a microphone could have measured: the left speaker is 1.75 ms
    // nearer. First with the delay that lines it up, then with one a millisecond too long.
    for (name, wait) in [("aligned", 1.75), ("a millisecond out", 2.75)] {
        var field = try room.applying(to: .init(sources: [source], outputs: [out]))
        let timings = [left: SpeakerTiming(delayMS: wait, arrivalMS: 41.5), right: SpeakerTiming(delayMS: 0, arrivalMS: 43.25)]
        field.outputs[0].setTiming(timings[left]!, at: 0)
        field.outputs[0].setTiming(timings[right]!, at: 1)
        guard let replay = RoomReplay([(left, timings[left]!), (right, timings[right]!)]) else { throw FieldError("No replay.") }
        for take in RoomReplay.Take.allCases {
            let from = reader.take().left.count
            let began = OSAllocatedUnfairLock(initialState: 0.0)
            try RoomTicks.play(in: field, replay: replay, take: take) { time in began.withLock { $0 = time } }
            Thread.sleep(forTimeInterval: 0.3)
            let heard = reader.take()
            guard let l = find(heard.left, from: from), let r = find(heard.right, from: from) else {
                throw FieldError("A tick never reached the loopback.")
            }
            let schedule = RoomTicks.schedule(replay, take: take)
            func due(_ address: SpeakerAddress) -> Int { schedule[address]! + Int((timings[address]!.delayMS * 48).rounded()) }
            let spacing = r - l, expected = due(right) - due(left)
            let miss = Double(spacing - expected) / 48
            // At the seat the right speaker's sound is 1.75 ms later still. That gap is what the picture shows, stretched.
            let seat = Double(spacing) / 48 + 1.75
            let picture = (replay.offset(replay.voices[1], take) - replay.offset(replay.voices[0], take)) * 1000
            // The first sound at the seat against the uptime the rings are drawn from.
            let origin = RoomTicks.origin(ran: began.withLock { $0 }, replay: replay, take: take, in: field, inventory: inventory)
            let first = (min(heard.time(Double(l)), heard.time(Double(r)) + 0.00175) - origin) * 1000
            worst = max(worst, abs(miss), abs(seat - picture))
            latest = max(latest, abs(first))
            print(String(format: "Ticks · %@ room, %@ take, slowed %.0f× · right leaves %d frames after left, scheduled %d, off by %.3f ms · "
                             + "at the seat %.2f ms apart, the picture shows %.2f · first tick %+.2f ms from where the rings start",
                         name, take.rawValue, replay.slow, spacing, expected, miss, seat, picture, first))
            try require(abs(miss) <= 1 && abs(seat - picture) <= 1, "The \(take.rawValue) ticks were off their schedule.")
            try require(abs(first) <= 1000.0 / 60, "The \(take.rawValue) ticks and rings start \(first) ms apart.")
        }
    }
    print(String(format: "PASS · replay ticks within %.3f ms of their schedule and their picture, and within %.2f ms of the rings (one frame is 16.7 ms)",
                 worst, latest))
}
