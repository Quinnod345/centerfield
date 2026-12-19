import CenterFieldDSP
import Foundation

public struct MeasurementProgress: Sendable {
    public let speaker: RoomSpeaker?
    /// How far through the current pass, 0 to 1.
    public let completed: Double
    /// True while faint speakers are being swept again, louder.
    public let again: Bool
    /// Seconds of sweeping left in the current pass.
    public let secondsLeft: Double

    init(speaker: RoomSpeaker?, completed: Double, again: Bool = false, secondsLeft: Double = 0) {
        self.speaker = speaker
        self.completed = completed
        self.again = again
        self.secondsLeft = secondsLeft
    }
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
///
/// A speaker that comes back too faint to trust, such as one in another room,
/// is swept again in a second pass: louder, several times, and trusted only
/// when the repeats agree. A speaker heard clearly is never played louder.
public enum RoomMeasurement {
    struct Segment {
        let speaker: RoomSpeaker
        let sweep: Sweep
        let frames: Int
        let end: Int
    }

    /// What the microphone made of one sweep pair, before anything is judged.
    struct Heard {
        let segment: Segment
        let result: ProbeFeatures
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

    private static func sweep(for speaker: RoomSpeaker, boostDB: Double = 0) -> Sweep {
        if boostDB > 0 { return Sweep(bass: speaker.role == .lfe, boostDB: boostDB) }
        return speaker.role == .lfe ? .sub : .main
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
        var results = try capture(in: field, input: input, channel: channel, corrected: false, progress: progress)
        // Keep what each AirPlay output reported while it was timed. The room follows it after a reconnect.
        let inventory = try Inventory.read()
        for address in results.readings.keys {
            guard let output = field.output(address.output), let device = inventory.device(for: output),
                  device.isAirPlay else { continue }
            results.readings[address]?.reportedMS = device.latencyMS
        }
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
        let first = try record(in: field, input: input, channel: channel, corrected: corrected,
                               progress: progress, read: { try listen($0, $1, in: field) })
        let faint = faint(in: first)
        guard !faint.isEmpty else { return try settle(first, field: field, corrected: corrected) }
        let again = try record(in: field, input: input, channel: channel, corrected: corrected, louder: faint,
                               rounds: rounds(for: faint.count), only: Set(faint.keys), again: true,
                               progress: progress, read: { try listen($0, $1, in: field) })
        return try settle(first, again: again, field: field, corrected: corrected)
    }

    /// The speakers one sweep pair could not prove, and how much louder to sweep each.
    static func faint(in first: [Heard]) -> [SpeakerAddress: Double] {
        var result = [SpeakerAddress: Double]()
        for heard in first where !heard.result.clipped && (try? heard.result.timing()) == nil {
            let played = heard.segment.sweep.boostDB
            result[heard.segment.speaker.address] = max(played, Sweep.boost(for: heard.result.levelDB - played))
        }
        return result
    }

    /// Fewer repeats each when many speakers are faint, so one pass holds them all.
    static func rounds(for speakers: Int) -> Int {
        max(1, min(Sweep.repeats, Int(CFMaxProbes) / max(1, speakers)))
    }

    /// One reading of one sweep pair, trusted or not.
    public struct Evidence: Sendable {
        public let speaker: SpeakerAddress
        public let arrivalMS: Double
        /// At the usual sweep level, whatever level this pair was played at.
        public let levelDB: Double
        public let confidence: Double
        /// How alike the two sweeps' echoes are, 0 to 1.
        public let agreement: Double
        public let clipped: Bool
        /// Every arrival this pair heard, strongest first, in milliseconds.
        public let arrivalsMS: [Double]
        let result: ProbeFeatures
        let searched: Int
    }

    /// What the repeats of one speaker agree on, as the app would settle it.
    /// It throws the reason when they don't agree.
    public static func agreed(_ readings: [Evidence]) throws -> SpeakerTiming {
        try SweepConsensus.timing(readings.map(\.result), searched: readings.first?.searched ?? 1)
    }

    /// Sweep the whole room `rounds` times in one session and return every
    /// reading in the order played. Nothing is judged and nothing is saved.
    /// It shows how far one speaker's arrival moves between sweeps.
    /// `louder` raises the sweep for the speakers it names, in decibels.
    public static func survey(in field: Field, input: InputDevice, channel: Int = 0, rounds: Int, corrected: Bool = false,
                              louder: [SpeakerAddress: Double] = [:]) throws -> [Evidence] {
        try record(in: field, input: input, channel: channel, corrected: corrected, louder: louder, rounds: rounds,
                   progress: { _ in }, read: { try listen($0, $1, in: field) }).map {
            Evidence(speaker: $0.segment.speaker.address, arrivalMS: Double($0.result.lag) / 48,
                     levelDB: $0.result.levelDB - $0.segment.sweep.boostDB, confidence: $0.result.confidence(),
                     agreement: $0.result.features[6], clipped: $0.result.clipped,
                     arrivalsMS: $0.result.arrivals.map { Double($0.lag) / 48 }, result: $0.result,
                     searched: $0.segment.frames - $0.segment.sweep.wave.count + 1)
        }
    }

    private static func record<Result>(in field: Field, input: InputDevice, channel: Int, corrected: Bool,
                                       louder: [SpeakerAddress: Double] = [:], rounds: Int = 1,
                                       only: Set<SpeakerAddress>? = nil, again: Bool = false,
                                       progress: @Sendable (MeasurementProgress) -> Void,
                                       read: (OpaquePointer, [Segment]) throws -> Result) throws -> Result {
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
                                   monitors: monitors, devices: devices, corrected: corrected, louder: louder,
                                   rounds: rounds, only: only)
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
            progress(.init(speaker: current, completed: Double(position)/Double(total), again: again,
                           secondsLeft: Double(total - position) / Double(CFSampleRate)))
            Thread.sleep(forTimeInterval: 0.025)
        }

        cf_halt(engine)
        microphone.stop()
        for port in ports { port.stop() }
        try checkBuffers(engine, input: input, monitors: monitors)
        progress(.init(speaker: nil, completed: 1, again: again))
        let measurements = try read(engine, segments)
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
                        monitors: [Destination], devices: [AudioDeviceSummary], corrected: Bool,
                        louder: [SpeakerAddress: Double] = [:], rounds: Int = 1,
                        only: Set<SpeakerAddress>? = nil) throws -> [Segment] {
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
        // Every device in the room stays open and keeps its timing. `only` names the speakers that sound.
        let sounding = room.speakers.filter { only?.contains($0.address) ?? true }
        guard rounds >= 1, !sounding.isEmpty, rounds * sounding.count <= Int(CFMaxProbes) else {
            throw FieldError("That is too many sweeps for one pass.")
        }
        for speaker in (0 ..< rounds).flatMap({ _ in sounding }) {
            guard let index = monitors.firstIndex(where: { $0.id == speaker.output }) else {
                throw FieldError("A speaker is missing from this room.")
            }
            let device = devices[index]
            let sweep = sweep(for: speaker, boostDB: louder[speaker.address] ?? 0)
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

    static func listen(_ engine: OpaquePointer, _ segments: [Segment], in field: Field) throws -> [Heard] {
        try segments.enumerated().map { i, segment in
            try Task.checkCancellation()
            guard let samples = cf_probe_result(engine, Int32(i)) else { throw FieldError("Incomplete sweep.") }
            let capture = Array(UnsafeBufferPointer(start: samples, count: segment.frames))
            do {
                return Heard(segment: segment, result: try SweepAnalyzer.analyze(capture, sweep: segment.sweep))
            } catch {
                throw FieldError("\(field.name(segment.speaker.output)) · \(segment.speaker.role.displayName). \(error.localizedDescription)")
            }
        }
    }

    static func analyze(_ engine: OpaquePointer, segments: [Segment], field: Field, corrected: Bool) throws ->
                        (readings: [SpeakerAddress: SpeakerTiming], profiles: [SpeakerAddress: ReflectionProfile]) {
        try settle(listen(engine, segments, in: field), field: field, corrected: corrected)
    }

    /// Judge what was heard. A speaker with repeats in `again` is judged by
    /// their agreement. Every other speaker stands on its one sweep pair.
    static func settle(_ first: [Heard], again: [Heard] = [], field: Field, corrected: Bool) throws ->
                       (readings: [SpeakerAddress: SpeakerTiming], profiles: [SpeakerAddress: ReflectionProfile]) {
        var results = [SpeakerAddress: SpeakerTiming]()
        var profiles = [SpeakerAddress: ReflectionProfile]()
        for heard in first {
            let segment = heard.segment, address = segment.speaker.address
            let repeats = again.filter { $0.segment.speaker.address == address }
            do {
                var sample: SpeakerTiming
                if let loud = repeats.first?.segment {
                    sample = try SweepConsensus.timing(repeats.map(\.result), searched: loud.frames - loud.sweep.wave.count + 1)
                } else {
                    sample = try heard.result.timing()
                    // A louder sweep reads louder by its own boost. Compare speakers at one level.
                    sample.levelDB = sample.levelDB.map { $0 - segment.sweep.boostDB }
                }
                if !corrected, segment.speaker.role == .lfe {
                    sample.trimDB = field.output(segment.speaker.output)?.timing(segment.speaker.channel).trimDB ?? 0
                }
                results[address] = sample
                // A faint speaker's echoes are below the room. Keep a profile only from a clear sweep.
                if !corrected, repeats.isEmpty { profiles[address] = heard.result.reflections }
            } catch {
                throw FieldError("\(field.name(segment.speaker.output)) · \(segment.speaker.role.displayName). \(error.localizedDescription)")
            }
        }
        return (results, profiles)
    }
}
