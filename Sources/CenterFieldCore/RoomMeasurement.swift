import CenterFieldDSP
import Foundation

public struct MeasurementProgress: Sendable {
    public let speaker: RoomSpeaker?
    public let completed: Double
}

/// A fresh check is evidence about the current draft. It never overwrites
/// the original measurements, changes a trim or persists a microphone capture.
public struct RoomVerification: Equatable, Sendable {
    public let readings: [SpeakerAddress: SpeakerTiming]
    public let spreadMS: Double?

    public init(readings: [SpeakerAddress: SpeakerTiming]) throws {
        let times = readings.values.compactMap(\.arrivalMS)
        guard !times.isEmpty, times.count == readings.count,
              readings.values.allSatisfy({ $0.valid && $0.basis == .microphone && ($0.confidence ?? 0) >= 0.8 }) else {
            throw FieldError("Check every speaker again before comparing arrivals.")
        }
        self.readings = readings
        spreadMS = times.count < 2 ? nil : times.max()! - times.min()!
    }

    public func observed(_ address: SpeakerAddress, with correction: SpeakerTiming) -> SpeakerTiming? {
        guard var reading = readings[address], let arrival = reading.arrivalMS else { return nil }
        reading.arrivalMS = max(0, arrival - correction.delayMS)
        reading.delayMS = correction.delayMS
        reading.trimDB = correction.trimDB
        return reading
    }
}

/// Use the exact output drivers, FIFO targets, resamplers and shared timeline
/// used for music. The microphone is never a graph connection. Recordings live
/// only in the temporary rig. A scan can also produce a coarse reflection
/// profile. Saving that profile requires an explicit choice in the room.
public enum RoomMeasurement {
    struct Segment {
        let speaker: RoomSpeaker
        let sweep: Sweep
        let frames: Int
        let end: Int
    }

    /// Predict how long the listener must stay still without starting any devices.
    public static func duration(of room: ListeningRoom, outputs: [Destination], inventory: Inventory,
                                corrected: Bool) -> TimeInterval? {
        guard !room.speakers.isEmpty else { return nil }
        var frames = Int(CFProbeLead)
        for speaker in room.speakers {
            guard let output = outputs.first(where: { $0.id == speaker.output }),
                  let device = inventory.device(for: output), device.speakerMap == output.map,
                  (0..<device.outputChannelCount).contains(speaker.channel) else { return nil }
            let delay = corrected ? output.timing(speaker.channel).delayMS : 0
            guard let tail = try? tailFrames(for: device, delay: delay) else { return nil }
            frames += sweep(for: speaker).wave.count + Int(tail)
        }
        return Double(frames) / Double(CFSampleRate)
    }

    private static func sweep(for speaker: RoomSpeaker) -> Sweep {
        speaker.role == .lfe ? .sub : .main
    }

    private static func tailFrames(for device: AudioDeviceSummary, delay: Double) throws -> Int32 {
        let expected = device.latencyMS ?? (device.isAirPlay ? 2500 : 0)
        guard delay + expected < 5850 else {
            throw FieldError("This speaker would take too long to check. Reduce its delay and try again.")
        }
        let tailMS = min(6000.0, max(device.isAirPlay ? 3600 : 720, delay + expected + 650))
        return Int32((tailMS * Double(CFSampleRate) / 1000).rounded())
    }

    public static func measure(in field: Field, input: InputDevice, channel: Int = 0,
                               progress: @Sendable (MeasurementProgress) -> Void = { _ in }) throws -> TimingPlan {
        try scan(in: field, input: input, channel: channel, progress: progress).timing
    }

    public static func scan(in field: Field, input: InputDevice, channel: Int = 0,
                            progress: @Sendable (MeasurementProgress) -> Void = { _ in }) throws -> RoomScan {
        let results = try capture(in: field, input: input, channel: channel, corrected: false, progress: progress)
        let subs = field.room?.speakers.filter { $0.role == .lfe }.map(\.address) ?? []
        let timing = try TimingPlan(arrivals: results.readings, subwoofers: Set(subs))
        return RoomScan(timing: timing, microphone: RoomScan.identifier(input, channel: channel), profiles: results.profiles)
    }

    public static func verify(in field: Field, input: InputDevice, channel: Int = 0,
                              progress: @Sendable (MeasurementProgress) -> Void = { _ in }) throws -> RoomVerification {
        let readings = try capture(in: field, input: input, channel: channel, corrected: true, progress: progress)
        return try RoomVerification(readings: readings.readings)
    }

    private static func capture(in field: Field, input: InputDevice, channel: Int, corrected: Bool,
                                progress: @Sendable (MeasurementProgress) -> Void) throws ->
                                (readings: [SpeakerAddress: SpeakerTiming], profiles: [SpeakerAddress: ReflectionProfile]) {
        try Task.checkCancellation()
        try field.validate()
        guard let room = field.room, !room.speakers.isEmpty else { throw FieldError("Assign speakers first.") }
        let inventory = try Inventory.read()
        let monitors = field.monitors.filter { room.outputIDs.contains($0.id) }
        let devices = try monitors.map { out -> AudioDeviceSummary in
            guard let device = inventory.device(for: out), device.speakerMap == out.map else {
                throw FieldError("Check \(out.name) before measuring. Its channels changed or it disconnected.")
            }
            return device
        }
        guard (0..<input.channels).contains(channel), inventory.input(withUID: input.uid) == input,
              input.rate > 0, !input.uid.hasPrefix("dev.centerfield.") else {
            throw FieldError("Choose a connected microphone and channel.")
        }

        let microphone = try AudioPort(input.channels, from: input.rate, to: 48_000)
        // Leave three mixer blocks after the hardware period. Keep enough
        // ring capacity at high sample rates.
        let ratio = input.rate / 48_000
        let span = max(1536.0, ceil(Double(input.packet) / ratio) + 768)
        let lead = Double(input.safety) / ratio
        guard (span + lead) * ratio + Double(input.packet) < 16_384,
              cf_room_clock(microphone.raw, span, lead) else {
            throw FieldError("Choose a microphone with a smaller input buffer.")
        }
        let engine = cf_studio()!
        let plan = cf_plan()!
        var ports = [AudioPort]()
        defer {
            cf_halt(engine)
            microphone.stop()
            for port in ports { port.stop() }
            cf_free(engine)
            cf_plan_free(plan)
        }
        let clock = try RoomClockPolicy(devices)
        for (index, device) in devices.enumerated() {
            try Task.checkCancellation()
            let port = try AudioPort(device.outputChannelCount, from: 48_000, to: device.sampleRate ?? 48_000)
            try clock.prepare(port, device: device)
            try port.start(device.id, input: false)
            ports.append(port)
            cf_attach(plan, false, Int32(index), port.raw)
        }
        cf_attach(plan, true, 0, microphone.raw)
        let segments = try prepare(engine, plan: plan, field: field, input: input, channel: channel,
                                   monitors: monitors, devices: devices, corrected: corrected)
        try Task.checkCancellation()
        try microphone.start(input.id, input: true)
        let total = Int(cf_probe_length(engine))
        let deadline = ContinuousClock.now + .seconds(Double(total)/48_000 + 6)
        cf_run(engine)
        var nextCheck = ContinuousClock.now + .milliseconds(500)
        while true {
            try Task.checkCancellation()
            let position = Int(cf_probe_position(engine))
            if position >= total { break }
            guard ContinuousClock.now < deadline else { throw FieldError("The audio clock stopped. Try measuring again.") }
            if ContinuousClock.now > nextCheck {
                let live = try Inventory.read()
                guard live.input(withUID: input.uid) == input,
                      zip(monitors, devices).allSatisfy({ live.device(for: $0.0) == $0.1 }) else {
                    throw FieldError("A device changed during measurement. Your previous timing is still in place.")
                }
                nextCheck = ContinuousClock.now + .milliseconds(500)
            }
            let current = position < CFProbeLead ? nil : segments.first { position < $0.end }?.speaker
            progress(.init(speaker: current, completed: Double(position)/Double(total)))
            Thread.sleep(forTimeInterval: 0.025)
        }

        cf_halt(engine)
        microphone.stop()
        for port in ports { port.stop() }
        try checkBuffers(engine, input: input, monitors: monitors)
        progress(.init(speaker: nil, completed: 1))
        let measurements = try analyze(engine, segments: segments, field: field, corrected: corrected)
        try Task.checkCancellation()
        let current = try Inventory.read()
        guard current.input(withUID: input.uid) == input,
              zip(monitors, devices).allSatisfy({ current.device(for: $0.0) == $0.1 }) else {
            throw FieldError("A device changed. Check the layout and measure again.")
        }
        return measurements
    }

    static func checkBuffers(_ engine: OpaquePointer, input: InputDevice, monitors: [Destination]) throws {
        func check(_ name: String, input: Bool, slot: Int) throws {
            guard let health = cf_probe_health(engine, input, Int32(slot))?.pointee else {
                throw FieldError("Couldn’t verify \(name). Measure again.")
            }
            guard health.underruns == 0 && health.overruns == 0 else {
                let count = health.underruns + health.overruns
                throw FieldError("\(name) dropped \(count) audio \(count == 1 ? "buffer" : "buffers") during measurement. Close other audio apps and measure again.")
            }
        }
        try check(input.name + " input", input: true, slot: 0)
        for (i, monitor) in monitors.enumerated() {
            try check(monitor.name + " output", input: false, slot: i)
        }
    }

    /// The same measurement program runs on HAL and in the deterministic
    /// room test. Device ownership stays in capture, outside the render loop.
    static func prepare(_ engine: OpaquePointer, plan: OpaquePointer, field: Field, input: InputDevice, channel: Int,
                        monitors: [Destination], devices: [AudioDeviceSummary], corrected: Bool) throws -> [Segment] {
        guard let room = field.room, monitors.count == devices.count, (0..<input.channels).contains(channel) else {
            throw FieldError("Check the room and microphone channel.")
        }
        // Retain the relative level between speakers, even with a manually
        // boosted channel, without exceeding the dry test peak on any output.
        let attenuation = max(0, room.speakers.compactMap {
            field.output($0.output)?.timing($0.channel).trimDB
        }.max() ?? 0)
        for (index, device) in devices.enumerated() {
            cf_output(plan, Int32(index), UInt64(index + 1), Int32(device.outputChannelCount), -1,-1,-1, 1,0,0,true,true)
            if corrected {
                let monitor = monitors[index]
                for speaker in room.speakers where speaker.output == monitor.id {
                    var timing = monitor.timing(speaker.channel)
                    timing.trimDB -= attenuation
                    cf_trim(plan, Int32(index), Int32(speaker.channel), timing.linearGain)
                    cf_timing(plan, Int32(index), Int32(speaker.channel), UInt64(speaker.channel + 1), Int32(timing.frames))
                }
            }
        }
        cf_input(plan, 0, Int32(input.channels), 0, 0)
        guard cf_commit(engine, plan) else { throw FieldError("Couldn’t prepare the timing pass.") }

        var segments = [Segment]()
        for speaker in room.speakers {
            guard let index = monitors.firstIndex(where: { $0.id == speaker.output }) else {
                throw FieldError("A speaker is missing from this room.")
            }
            let device = devices[index]
            let sweep = sweep(for: speaker)
            let delay = corrected ? monitors[index].timing(speaker.channel).delayMS : 0
            let tail = try tailFrames(for: device, delay: delay)
            guard cf_probe_segment(engine, Int32(index), Int32(speaker.channel), Int32(channel),
                                   sweep.wave, Int32(sweep.wave.count), tail) else {
                throw FieldError("Couldn’t prepare \(speaker.role.displayName). Check the speaker assignments.")
            }
            segments.append(.init(speaker: speaker, sweep: sweep, frames: sweep.wave.count + Int(tail),
                                  end: Int(cf_probe_length(engine))))
        }
        return segments
    }

    static func analyze(_ engine: OpaquePointer, segments: [Segment], field: Field, corrected: Bool) throws ->
                        (readings: [SpeakerAddress: SpeakerTiming], profiles: [SpeakerAddress: ReflectionProfile]) {
        var results = [SpeakerAddress: SpeakerTiming]()
        var profiles = [SpeakerAddress: ReflectionProfile]()
        for (i, segment) in segments.enumerated() {
            try Task.checkCancellation()
            guard let samples = cf_probe_result(engine, Int32(i)) else { throw FieldError("Incomplete sweep.") }
            let capture = Array(UnsafeBufferPointer(start: samples, count: segment.frames))
            do {
                let result = try SweepAnalyzer.analyze(capture, sweep: segment.sweep)
                var sample = try result.timing()
                if !corrected, segment.speaker.role == .lfe {
                    sample.trimDB = field.output(segment.speaker.output)?.timing(segment.speaker.channel).trimDB ?? 0
                }
                results[segment.speaker.address] = sample
                if !corrected { profiles[segment.speaker.address] = result.reflections }
            } catch {
                throw FieldError("\(field.name(segment.speaker.output)) · \(segment.speaker.role.displayName). \(error.localizedDescription)")
            }
        }
        return (results, profiles)
    }
}
