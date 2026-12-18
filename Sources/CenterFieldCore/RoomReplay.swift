import CenterFieldDSP
import Foundation

/// The room's arrivals, played back slowly enough to see and hear. A few
/// milliseconds between speakers is the whole problem a room has, and nobody
/// can perceive it at full speed. The numbers are the measured ones: only
/// time is stretched, by one factor for both takes.
public struct RoomReplay: Equatable, Sendable {
    public enum Take: String, Sendable, CaseIterable {
        /// Each speaker as the microphone heard it, before any delay.
        case measured
        /// The same speakers with the room's delays in place.
        case synced
    }

    public struct Voice: Equatable, Sendable, Identifiable {
        public let address: SpeakerAddress
        public let arrivalMS: Double
        public let delayMS: Double
        public var id: SpeakerAddress { address }
        public func time(_ take: Take) -> Double { take == .measured ? arrivalMS : arrivalMS + delayMS }
    }

    /// How much slower than life a replay may run.
    public static let factors: [Double] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
    /// A replayed spread lasts at least this long, so the eye can order it.
    public static let shortest = 0.35
    /// A room closer than this is in sync to the ear.
    public static let lockedMS = 1.0
    /// A ring leaves its speaker this long before it reaches the seat.
    public static let lead = 0.6
    /// What stays on screen after the last arrival.
    public static let tail = 0.9

    public let voices: [Voice]
    public let slow: Double

    /// Needs two speakers that have both been heard by a microphone or estimated.
    public init?(_ timings: [(address: SpeakerAddress, timing: SpeakerTiming)]) {
        let heard = timings.compactMap { item in
            item.timing.arrivalMS.map { Voice(address: item.address, arrivalMS: $0, delayMS: item.timing.delayMS) }
        }
        guard heard.count >= 2, heard.count == timings.count else { return nil }
        voices = heard
        let spread = (heard.map(\.arrivalMS).max() ?? 0) - (heard.map(\.arrivalMS).min() ?? 0)
        slow = Self.factors.first { spread * $0 / 1000 >= Self.shortest } ?? Self.factors[Self.factors.count - 1]
    }

    public func spreadMS(_ take: Take) -> Double {
        let times = voices.map { $0.time(take) }
        return (times.max() ?? 0) - (times.min() ?? 0)
    }

    /// Seconds after the first arrival of a take that this speaker lands, at replay speed.
    public func offset(_ voice: Voice, _ take: Take) -> Double {
        (voice.time(take) - (voices.map { $0.time(take) }.min() ?? 0)) * slow / 1000
    }

    /// From the first arrival of a take to its last, at replay speed.
    public func span(_ take: Take) -> Double { spreadMS(take) * slow / 1000 }

    public func locks(_ take: Take) -> Bool { take == .synced && spreadMS(.synced) <= Self.lockedMS }
}

/// One playing of a take, on the uptime clock.
public struct ReplayRun: Equatable, Sendable {
    public let replay: RoomReplay
    public let take: RoomReplay.Take
    /// When the first sound of this run reaches the listener.
    public let origin: TimeInterval

    public init(_ replay: RoomReplay, take: RoomReplay.Take, origin: TimeInterval) {
        self.replay = replay
        self.take = take
        self.origin = origin
    }

    public func lands(_ voice: RoomReplay.Voice) -> TimeInterval { origin + replay.offset(voice, take) }
    public func landed(_ voice: RoomReplay.Voice, at time: TimeInterval) -> Bool { time >= lands(voice) }

    /// How far a speaker's ring has come towards the seat, 0 to 1. Nil before it leaves.
    public func travel(_ voice: RoomReplay.Voice, at time: TimeInterval) -> Double? {
        let left = lands(voice) - RoomReplay.lead
        guard time >= left else { return nil }
        return min(1, (time - left) / RoomReplay.lead)
    }

    public var begins: TimeInterval { origin - RoomReplay.lead }
    public var lastLanding: TimeInterval { origin + replay.span(take) }
    public var ends: TimeInterval { lastLanding + RoomReplay.tail }
    public var locks: Bool { replay.locks(take) }
}

/// Plays a take through the real speakers as quiet ticks. The synced take
/// starts every tick on the same mixer frame and lets the room's own delay
/// lines do the rest. The measured take puts the stretched stagger back on top.
public enum RoomTicks {
    /// Silence before the first tick, while every device clock settles.
    public static let leadFrames = Int(CFProbeLead)

    /// A short, soft-edged click: two cycles of 1 kHz with no step at either end.
    public static let tick: [Float] = {
        let count = 96
        return (0 ..< count).map { i in
            let x = Double(i) / Double(count)
            return Float(0.07 * sin(2 * .pi * 2 * x) * (0.5 - 0.5 * cos(2 * .pi * x)))
        }
    }()

    /// The mixer frame each speaker's tick starts on, before its delay line.
    /// A tick has to reach the seat when its ring does: the take's own gap
    /// after the first, stretched. The room's real gaps are still there, in
    /// the air and in the delay lines, so the schedule takes them back out.
    /// In an aligned room that leaves the stretched stagger for the measured
    /// take and one shared frame for the synced one.
    public static func schedule(_ replay: RoomReplay, take: RoomReplay.Take) -> [SpeakerAddress: Int] {
        let last = replay.voices.map { $0.time(.synced) }.max() ?? 0
        var frames = [SpeakerAddress: Int]()
        for voice in replay.voices {
            let early = (last - voice.time(.synced)) / 1000
            frames[voice.address] = leadFrames + Int(((replay.offset(voice, take) + early) * Double(CFSampleRate)).rounded())
        }
        return frames
    }

    /// Uptime at which the first tick of a take reaches the seat, for a rig
    /// whose clock started at `ran`. The rings are drawn from here. Each
    /// speaker says when its tick leaves; how long the sound then spends in
    /// the air is not known on its own, so the nearest speaker sets the time
    /// and a ring can lead its tick by that flight: a few milliseconds.
    public static func origin(ran: TimeInterval, replay: RoomReplay, take: RoomReplay.Take, in field: Field,
                              inventory: Inventory) -> TimeInterval {
        let starts = schedule(replay, take: take)
        let leaves = replay.voices.compactMap { voice -> Double? in
            guard let start = starts[voice.address] else { return nil }
            let path = field.output(voice.address.output).map { inventory.pathDelay($0, in: field) } ?? 0
            return Double(start) / Double(CFSampleRate) + voice.delayMS / 1000 + path - replay.offset(voice, take)
        }
        return ran + (leaves.max() ?? Double(leadFrames) / Double(CFSampleRate))
    }

    /// Program a rig for a take. The same call serves the devices and the offline check.
    static func prepare(_ engine: OpaquePointer, plan: OpaquePointer, room: ListeningRoom, monitors: [Destination],
                        channels: [Int], replay: RoomReplay, take: RoomReplay.Take) throws {
        guard monitors.count == channels.count else { throw FieldError("Check the room before replaying it.") }
        let loudest = max(0, room.speakers.compactMap { speaker in
            monitors.first { $0.id == speaker.output }?.timing(speaker.channel).trimDB
        }.max() ?? 0)
        for (index, monitor) in monitors.enumerated() {
            cf_output(plan, Int32(index), UInt64(index + 1), Int32(channels[index]), -1, -1, -1, 1, 0, 0, true, true)
            for speaker in room.speakers where speaker.output == monitor.id {
                var timing = monitor.timing(speaker.channel)
                timing.trimDB -= loudest
                cf_trim(plan, Int32(index), Int32(speaker.channel), timing.linearGain)
                cf_timing(plan, Int32(index), Int32(speaker.channel), UInt64(speaker.channel + 1), Int32(timing.frames))
            }
        }
        guard cf_commit(engine, plan) else { throw FieldError("Couldn’t prepare the replay.") }
        let starts = schedule(replay, take: take)
        for speaker in room.speakers {
            guard let index = monitors.firstIndex(where: { $0.id == speaker.output }),
                  let start = starts[speaker.address],
                  cf_tick(engine, Int32(index), Int32(speaker.channel), Int32(start), tick, Int32(tick.count)) else {
                throw FieldError("Couldn’t prepare \(speaker.role.displayName) for the replay.")
            }
        }
    }

    /// Play one take and return when its last tick has left every speaker.
    /// `ran` receives the uptime at which the rig's clock started.
    public static func play(in field: Field, replay: RoomReplay, take: RoomReplay.Take,
                            ran: @Sendable (TimeInterval) -> Void) throws {
        try Task.checkCancellation()
        try field.validate()
        guard let room = field.room, !room.speakers.isEmpty else { throw FieldError("Assign speakers first.") }
        let inventory = try Inventory.read()
        let monitors = field.monitors.filter { room.outputIDs.contains($0.id) }
        let devices = try monitors.map { out -> AudioDeviceSummary in
            guard let device = inventory.device(for: out), device.speakerMap == out.map else {
                throw FieldError("Check \(out.name) before replaying. Its channels changed or it disconnected.")
            }
            return device
        }
        let engine = cf_studio()!
        let plan = cf_plan()!
        var ports = [AudioPort]()
        defer {
            cf_halt(engine)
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
        try prepare(engine, plan: plan, room: room, monitors: monitors, channels: devices.map(\.outputChannelCount),
                    replay: replay, take: take)
        try Task.checkCancellation()
        // Let the last tick through the longest delay line and the slowest device.
        let slowest = devices.map { $0.latencyMS ?? ($0.isAirPlay ? 2500 : 0) }.max() ?? 0
        let delay = room.speakers.compactMap { speaker in
            monitors.first { $0.id == speaker.output }?.timing(speaker.channel).delayMS
        }.max() ?? 0
        let total = Int(cf_tick_length(engine)) + Int((delay + slowest + 400) * Double(CFSampleRate) / 1000)
        let deadline = ContinuousClock.now + .seconds(Double(total) / Double(CFSampleRate) + 6)
        cf_run(engine)
        ran(ProcessInfo.processInfo.systemUptime)
        while Int(cf_tick_position(engine)) < total {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw FieldError("The audio clock stopped. Try the replay again.") }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }
}
