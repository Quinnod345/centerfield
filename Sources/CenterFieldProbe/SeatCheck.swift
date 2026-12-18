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

    // 1. Sweep each speaker and time its arrival at the microphone.
    let plan = try RoomMeasurement.measure(in: field, input: input)
    let addresses = speakers.map(\.address)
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
    let proof = try RoomMeasurement.verify(in: field, input: input)
    guard let after = proof.spreadMS else { throw FieldError("The check sweep gave no spread.") }
    for address in addresses {
        if let reading = proof.readings[address], let arrival = reading.arrivalMS {
            print(String(format: "Swept again · %@ arrives %.2f ms after it is sent with its delay in, match %.3f",
                         name(address), arrival, reading.confidence ?? 0))
        }
    }
    print(String(format: "Swept again with the delays · %.2f ms apart before, %.2f ms apart after", spread, after))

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
    var worstGap = 0.0, worstStart = 0.0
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
        if picture * 48 > 960 {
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
    try require(after <= RoomReplay.lockedMS, String(format: "The speakers were still %.2f ms apart with the delays in.", after))
    try require(worstGap <= 1, String(format: "The ticks were %.2f ms off the picture.", worstGap))
    try require(worstStart <= 1000.0 / 60, String(format: "The ticks and the rings start %.2f ms apart.", worstStart))
    print(String(format: "PASS · a real room · %.2f ms apart measured, %.2f ms with the delays · ticks within %.2f ms of the picture "
                     + "and %.2f ms of the rings (one frame is 16.7 ms)", spread, after, worstGap, worstStart))
}
