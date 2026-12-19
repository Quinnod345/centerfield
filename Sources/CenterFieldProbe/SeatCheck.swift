import AVFoundation
import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import Foundation
import os

/// A real room, end to end. Real speakers are swept and heard by this Mac's
/// microphone, the delays that line them up are put in place and swept again,
/// and then the replay's ticks are played through the same speakers and heard
/// at the same microphone. The loopback checks prove the schedule to a sample.
/// This one asks whether air, drivers and a real microphone agree with it.
///
/// It plays sweeps and ticks out loud. Name one stereo output, or two outputs
/// to make a room of two devices, each taken as one speaker.
///
/// A speaker in another room is timed by repeated louder sweeps. Its tick is
/// too quiet to hear from here, so its part of the tick check is reported as
/// not heard and not as a pass. CF_SEAT_SAVE names a file to keep the timed
/// room in, for `follow` to check after the speaker reconnects.
@MainActor func checkSeat(_ wanted: [String]) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    var inventory = try Inventory.read()
    var devices = [AudioDeviceSummary]()
    for name in wanted {
        let found = try realOutput(named: name)
        devices.append(found.0)
        inventory = found.1
    }
    guard let input = inventory.inputs.first(where: { $0.id == mic.id }) else { throw FieldError("The microphone is not an input the mixer can use.") }
    let outs = devices.map { Destination($0) }
    let source = FieldSource(name: "Calibration", kind: .system)
    // One stereo device is a left and a right speaker. Two devices are one speaker each.
    let speakers: [RoomSpeaker] = outs.count == 1
        ? [.init(.left, outs[0].id, 0), .init(.right, outs[0].id, 1)]
        : [.init(.left, outs[0].id, 0), .init(.right, outs[1].id, 0)]
    let room = ListeningRoom(layout: .stereo, source: source.id, speakers: speakers)
    var field = try room.applying(to: .init(sources: [source], outputs: outs))
    func name(_ address: SpeakerAddress) -> String {
        let device = devices[outs.firstIndex { $0.id == address.output } ?? 0].name
        return outs.count == 1 ? "\(device) \(address.channel == 0 ? "left" : "right")" : device
    }
    print("Room · " + speakers.map { name($0.address) }.joined(separator: " and ") + " · heard by \(input.name)")

    // 1. Sweep each speaker and time its arrival at the microphone. A speaker
    // heard faintly, from another room, is swept again louder and several times.
    let addresses = speakers.map(\.address)
    let again = OSAllocatedUnfairLock(initialState: false)
    let far = OSAllocatedUnfairLock(initialState: Set<SpeakerAddress>())
    let onProgress: @Sendable (MeasurementProgress) -> Void = { report in
        guard report.again, let speaker = report.speaker else { return }
        far.withLock { _ = $0.insert(speaker.address) }
        guard again.withLock({ old in defer { old = true }; return !old }) else { return }
        print("Faint · sweeping again, louder, starting with the \(speaker.role.displayName.lowercased()) speaker")
    }
    let plan = try RoomMeasurement.measure(in: field, input: input, progress: onProgress)
    var timings = [(address: SpeakerAddress, timing: SpeakerTiming)]()
    for address in addresses {
        guard let reading = plan.corrections[address], let arrival = reading.arrivalMS else { throw FieldError("No reading for \(name(address)).") }
        timings.append((address, reading))
        print(String(format: "Measured · %@ arrives %.2f ms after it is sent, match %.3f · delay to add %.2f ms, trim %+.1f dB",
                     name(address), arrival, reading.confidence ?? 0, reading.delayMS, reading.trimDB))
    }
    let arrivals = timings.compactMap(\.timing.arrivalMS)
    let spread = (arrivals.max() ?? 0) - (arrivals.min() ?? 0)

    // 2. Put the delays in and sweep again.
    for (index, out) in field.outputs.enumerated() {
        for item in timings where item.address.output == out.id { field.outputs[index].setTiming(item.timing, at: item.address.channel) }
    }
    again.withLock { $0 = false }
    let proof = try RoomMeasurement.verify(in: field, input: input, progress: onProgress)
    guard let after = proof.spreadMS else { throw FieldError("The check sweep gave no spread.") }
    for address in addresses {
        if let reading = proof.readings[address], let arrival = reading.arrivalMS {
            print(String(format: "Swept again · %@ arrives %.2f ms after it is sent with its delay in, match %.3f",
                         name(address), arrival, reading.confidence ?? 0))
        }
    }
    print(String(format: "Swept again with the delays · %.2f ms apart before, %.2f ms apart after", spread, after))
    if let file = ProcessInfo.processInfo.environment["CF_SEAT_SAVE"] {
        try JSONEncoder().encode(field).write(to: URL(fileURLWithPath: file))
        print("Saved · the timed room is in \(file)")
    }
    let distant = far.withLock { $0 }
    // A faint speaker is timed to within the two milliseconds its repeats must agree to.
    let allowed = distant.isEmpty ? RoomReplay.lockedMS : max(RoomReplay.lockedMS, Double(SeatCheck.faintMS))

    // 3. Play the replay's ticks through the same speakers and listen.
    guard let replay = RoomReplay(timings) else { throw FieldError("No replay.") }
    let ear = try RoomEar(mic)
    Thread.sleep(forTimeInterval: 0.4)
    let tick = RoomTicks.tick
    // The same tick a quarter-cycle on, so the search follows the tick's
    // outline and not the phase a speaker and a room leave it in.
    let turned: [Float] = (0 ..< tick.count).map { i in
        let x = Double(i) / Double(tick.count)
        return Float(0.07 * cos(2 * .pi * 2 * x) * (0.5 - 0.5 * cos(2 * .pi * x)))
    }
    let energy = tick.reduce(0.0) { $0 + Double($1) * Double($1) }
    /// How strongly the tick's shape shows at each frame, and the frames of the clearest ones.
    func ticks(_ x: [Float], from: Int) -> [(frame: Int, strength: Double)] {
        guard x.count - tick.count > from else { return [] }
        var score = [Double](repeating: 0, count: x.count)
        for i in from ..< x.count - tick.count {
            var sum = 0.0, quarter = 0.0
            for k in 0 ..< tick.count {
                sum += Double(x[i + k]) * Double(tick[k])
                quarter += Double(x[i + k]) * Double(turned[k])
            }
            score[i] = hypot(sum, quarter) / energy
        }
        var found = [(frame: Int, strength: Double)]()
        // The strongest, then the strongest at least 20 ms from any already found.
        for _ in 0 ..< 3 {
            var best = (frame: -1, strength: 0.0)
            for i in from ..< x.count - tick.count where score[i] > best.strength && found.allSatisfy({ abs($0.frame - i) > 960 }) {
                best = (i, score[i])
            }
            if best.frame >= 0 { found.append(best) }
        }
        return found
    }
    var worstGap = 0.0, worstStart = 0.0, unheard = false
    for take in RoomReplay.Take.allCases {
        let from = ear.take().samples.count
        let began = OSAllocatedUnfairLock(initialState: 0.0)
        try RoomTicks.play(in: field, replay: replay, take: take) { time in began.withLock { $0 = time } }
        Thread.sleep(forTimeInterval: 0.4)
        let heard = ear.take()
        if let folder = ProcessInfo.processInfo.environment["CF_HEARD_DUMP"] {
            try heard.samples.withUnsafeBufferPointer { Data(buffer: $0) }
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("seat-\(take.rawValue).f32"))
        }
        let found = ticks(heard.samples, from: from)
        guard let first = found.first else { throw FieldError("No tick reached the microphone.") }
        // The floor: what the same search finds where nothing played.
        let floor = found.count > 2 ? found[2].strength : 0
        let picture = replay.span(take) * 1000
        let origin = RoomTicks.origin(ran: began.withLock { $0 }, replay: replay, take: take, in: field, inventory: inventory)
        let second = found.count > 1 && found[1].strength > max(first.strength * 0.25, floor * 3) ? found[1] : nil
        let earliest = min(first.frame, second?.frame ?? first.frame)
        let start = (heard.time(Double(earliest)) - ear.latency - origin) * 1000
        worstStart = max(worstStart, abs(start))
        if picture * 48 > 960, second == nil, !distant.isEmpty {
            unheard = true
            print(String(format: "Ticks · %@ take, slowed %.0f× · the picture shows two arrivals %.2f ms apart · one tick heard, "
                             + "%+.2f ms from where the rings start · the far speaker's tick is too quiet to hear from this room",
                         take.rawValue, replay.slow, picture, start))
        } else if picture * 48 > 960 {
            // Far enough apart to hear as two.
            guard let second else { throw FieldError("The \(take.rawValue) take shows two arrivals \(picture) ms apart, but the microphone heard one tick.") }
            let gap = Double(abs(second.frame - first.frame)) / 48
            worstGap = max(worstGap, abs(gap - picture))
            print(String(format: "Ticks · %@ take, slowed %.0f× · two ticks heard %.2f ms apart, the picture shows %.2f · "
                             + "first tick %+.2f ms from where the rings start · %.0f× over the room",
                         take.rawValue, replay.slow, gap, picture, start, first.strength / max(floor, 1e-12)))
        } else {
            // One landing in the picture: the microphone must hear one tick, not two.
            try require(second == nil, "The \(take.rawValue) take shows one landing, but the microphone heard two ticks "
                        + "\(Double(abs((second?.frame ?? 0) - first.frame)) / 48) ms apart.")
            print(String(format: "Ticks · %@ take, slowed %.0f× · one tick heard, the picture shows the speakers %.2f ms apart · "
                             + "tick %+.2f ms from where the rings start · %.0f× over the room",
                         take.rawValue, replay.slow, picture, start, first.strength / max(floor, 1e-12)))
        }
    }
    try require(after <= allowed, String(format: "The speakers were still %.2f ms apart with the delays in.", after))
    try require(worstGap <= 1, String(format: "The ticks were %.2f ms off the picture.", worstGap))
    try require(worstStart <= 1000.0 / 60, String(format: "The ticks and the rings start %.2f ms apart.", worstStart))
    if unheard {
        print(String(format: "PASS · a real room with a far speaker · %.2f ms apart measured, %.2f ms with the delays · the near tick "
                         + "%.2f ms from the rings · NOT HEARD: the far speaker's tick", spread, after, worstStart))
    } else {
        print(String(format: "PASS · a real room · %.2f ms apart measured, %.2f ms with the delays · ticks within %.2f ms of the picture "
                         + "and %.2f ms of the rings (one frame is 16.7 ms)", spread, after, worstGap, worstStart))
    }
}

enum SeatCheck {
    /// How closely a faint speaker's repeats must agree, in milliseconds.
    static let faintMS = 2
    /// How far apart a followed room may be. One HomePod, timed over six
    /// connections, arrived between 155.5 and 160.4 ms after the delay it
    /// reported, so a room that follows it lands within about five.
    static let followedMS = 5.0
}

/// A room timed earlier, checked again without measuring. Load the room that
/// `seat` saved, bind it to the outputs as they are now, and sweep it with its
/// delays in. After an AirPlay speaker reconnects it reports a new delay. This
/// shows whether the saved room followed it. It plays sweeps out loud.
@MainActor func checkFollow(_ file: String) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    let saved = try JSONDecoder().decode(Field.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    let inventory = try Inventory.read()
    guard let input = inventory.inputs.first(where: { $0.id == mic.id }) else { throw FieldError("The microphone is not an input the mixer can use.") }
    let missing = inventory.unavailable(saved)
    try require(missing.isEmpty, "The saved room's outputs are not all connected: \(saved.outputs.filter { missing.contains($0.id) }.map(\.name)).")
    let field = inventory.resolvingMonitors(in: saved)
    guard let room = field.room else { throw FieldError("The saved file holds no room.") }
    for speaker in room.speakers {
        guard let before = saved.output(speaker.output)?.timing(speaker.channel), let now = field.output(speaker.output) else { continue }
        let timing = now.timing(speaker.channel)
        let reported = inventory.device(for: now)?.latencyMS ?? 0
        print(String(format: "Bound · %@ · reports %.1f ms now%@ · delay %.2f ms, was %.2f ms", now.name, reported,
                     before.reportedMS.map { String(format: ", %.1f ms when timed", $0) } ?? "", timing.delayMS, before.delayMS))
    }
    let proof = try RoomMeasurement.verify(in: field, input: input)
    guard let spread = proof.spreadMS else { throw FieldError("The check sweep gave no spread.") }
    for speaker in room.speakers {
        if let arrival = proof.readings[speaker.address]?.arrivalMS {
            print(String(format: "Swept · %@ arrives %.2f ms after it is sent with its delay in", field.name(speaker.output), arrival))
        }
    }
    let unfollowed = try RoomMeasurement.verify(in: saved, input: input)
    print(String(format: "RESULT · followed the reported delay: %.2f ms apart · left as saved: %.2f ms apart", spread, unfollowed.spreadMS ?? -1))
    try require(spread <= SeatCheck.followedMS, String(format: "The saved room is %.2f ms apart after following the reported delay.", spread))
    print(String(format: "PASS · the saved room followed its AirPlay speaker · %.2f ms apart without measuring again", spread))
}

/// How steady is a speaker's arrival? Sweep one or two real outputs several
/// times in one session and print every reading, trusted or not, beside the
/// delay each device reports. Two outputs are one speaker each. It plays
/// sweeps out loud. CF_SWEEP_BOOST raises them, in decibels: one figure for
/// every speaker, or one for each in order, such as "0,24".
@MainActor func checkSurvey(_ wanted: [String], rounds: Int) throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        throw FieldError("The microphone is not authorized for the probe. No permissions changed.")
    }
    guard let mic = try system.defaultInputDevice else { throw FieldError("No default input.") }
    var inventory = try Inventory.read()
    var devices = [AudioDeviceSummary]()
    for name in wanted {
        let found = try realOutput(named: name)
        devices.append(found.0)
        inventory = found.1
    }
    guard let input = inventory.inputs.first(where: { $0.id == mic.id }) else { throw FieldError("The microphone is not an input the mixer can use.") }
    let outs = devices.map { Destination($0) }
    let source = FieldSource(name: "Calibration", kind: .system)
    let speakers: [RoomSpeaker] = outs.count == 1
        ? [.init(.left, outs[0].id, 0), .init(.right, outs[0].id, 1)]
        : [.init(.left, outs[0].id, 0), .init(.right, outs[1].id, 0)]
    let field = try ListeningRoom(layout: .stereo, source: source.id, speakers: speakers).applying(to: .init(sources: [source], outputs: outs))
    let boosts = (ProcessInfo.processInfo.environment["CF_SWEEP_BOOST"] ?? "").split(separator: ",").compactMap { Double($0) }
    var louder = [SpeakerAddress: Double]()
    for (index, speaker) in speakers.enumerated() {
        let boost = boosts.count == 1 ? boosts[0] : boosts.indices.contains(index) ? boosts[index] : 0
        if boost > 0 { louder[speaker.address] = boost }
    }
    func name(_ address: SpeakerAddress) -> String {
        let device = devices[outs.firstIndex { $0.id == address.output } ?? 0].name
        return outs.count == 1 ? "\(device) \(address.channel == 0 ? "left" : "right")" : device
    }
    func reported() -> String {
        let live = (try? Inventory.read()) ?? inventory
        return zip(outs, devices).map { out, device in
            "\(device.name) \(live.device(for: out)?.latencyMS.map { String(format: "%.1f ms", $0) } ?? "gone")"
        }.joined(separator: ", ")
    }
    print("Reported before · \(reported())")
    let readings = try RoomMeasurement.survey(in: field, input: input, rounds: rounds, louder: louder)
    print("Reported after · \(reported())")
    for (index, reading) in readings.enumerated() {
        print(String(format: "Round %d · %@ · arrives %.2f ms · level %.1f dB · the two sweeps agree %.2f · confidence %.2f%@",
                     index / speakers.count + 1, name(reading.speaker), reading.arrivalMS, reading.levelDB, reading.agreement,
                     reading.confidence, reading.clipped ? " · clipped" : ""))
        if reading.arrivalsMS.count > 1 {
            print("          also heard at " + reading.arrivalsMS.map { String(format: "%.2f", $0) }.joined(separator: " "))
        }
    }
    var middles = [Double]()
    for speaker in speakers {
        let times = readings.filter { $0.speaker == speaker.address }.map(\.arrivalMS).sorted()
        let middle = times[times.count / 2]
        let near = times.filter { abs($0 - middle) <= 1.5 }
        middles.append(middle)
        print(String(format: "RESULT · %@ · middle arrival %.2f ms · %d of %d rounds within 1.5 ms of it, those %.2f ms apart · all rounds %.2f ms apart",
                     name(speaker.address), middle, near.count, times.count, (near.last ?? 0) - (near.first ?? 0), times[times.count - 1] - times[0]))
        do {
            let timing = try RoomMeasurement.agreed(readings.filter { $0.speaker == speaker.address })
            print(String(format: "AGREED · %@ · arrives %.2f ms · confidence %.2f", name(speaker.address), timing.arrivalMS ?? 0, timing.confidence ?? 0))
        } catch {
            print("NOT AGREED · \(name(speaker.address)) · \(error.localizedDescription)")
        }
    }
    if middles.count == 2 { print(String(format: "RESULT · the second arrives %.2f ms after the first", middles[1] - middles[0])) }
}
