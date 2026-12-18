import XCTest
import CenterFieldDSP
@testable import CenterFieldCore

/// The room replay stretches measured time by one factor and changes nothing
/// else. These hold its picture and its ticks to the measured numbers.
final class RoomReplayTests: XCTestCase {
    private let receiver = UUID(), ceiling = UUID()

    private func timings(_ list: [(UUID, Int, Double, Double)]) -> [(address: SpeakerAddress, timing: SpeakerTiming)] {
        list.map { (SpeakerAddress($0.0, $0.1), SpeakerTiming(delayMS: $0.3, basis: .microphone, arrivalMS: $0.2)) }
    }

    /// A wired receiver a few milliseconds apart, as a real room measures.
    private var wired: RoomReplay {
        RoomReplay(timings([(receiver, 0, 37.20, 12.40), (receiver, 1, 41.85, 7.75), (receiver, 2, 49.60, 0), (receiver, 4, 44.10, 5.32)]))!
    }

    func testOneSlowFactorMakesAnySpreadVisibleAndBothTakesShareIt() {
        for (spread, factor) in [(0.4, 1000.0), (4.0, 100), (12.4, 50), (35.0, 10), (180.0, 2), (360.0, 1), (1826.0, 1)] {
            let replay = RoomReplay(timings([(receiver, 0, 30, spread), (receiver, 1, 30 + spread, 0)]))!
            XCTAssertEqual(replay.slow, factor, "\(spread) ms")
            XCTAssertEqual(replay.spreadMS(.measured), spread, accuracy: 1e-9)
            XCTAssertEqual(replay.span(.measured), spread * factor / 1000, accuracy: 1e-9)
            if factor > 1 {
                XCTAssertGreaterThanOrEqual(replay.span(.measured), RoomReplay.shortest)
                XCTAssertLessThanOrEqual(replay.span(.measured), 2.0)
            }
            XCTAssertEqual(replay.spreadMS(.synced), 0, accuracy: 1e-9)
            XCTAssertEqual(replay.span(.synced), 0, accuracy: 1e-9, "the synced take is stretched by the same factor, not flattered")
        }
        XCTAssertTrue(RoomReplay.factors.contains(wired.slow))
        // A room already together still replays, at the slowest speed.
        XCTAssertEqual(RoomReplay(timings([(receiver, 0, 30, 0), (receiver, 1, 30, 0)]))?.slow, RoomReplay.factors.last)
        // One speaker, or a speaker nobody has heard, is nothing to compare.
        XCTAssertNil(RoomReplay(timings([(receiver, 0, 30, 0)])))
        XCTAssertNil(RoomReplay([(SpeakerAddress(receiver, 0), SpeakerTiming(arrivalMS: 30)), (SpeakerAddress(receiver, 1), SpeakerTiming())]))
    }

    func testEveryRingLandsWhenItsSpeakerWasMeasuredWithinAFrame() throws {
        let replay = wired
        XCTAssertEqual(replay.slow, 50)
        let run = ReplayRun(replay, take: .measured, origin: 1000)
        let first = try XCTUnwrap(replay.voices.map(\.arrivalMS).min())
        var worst = 0.0
        for voice in replay.voices {
            let due = 1000 + (voice.arrivalMS - first) * 50 / 1000
            XCTAssertEqual(run.lands(voice), due, accuracy: 1e-9)
            XCTAssertNil(run.travel(voice, at: due - RoomReplay.lead - 0.001), "a ring has not left before its time")
            XCTAssertEqual(try XCTUnwrap(run.travel(voice, at: due - RoomReplay.lead / 2)), 0.5, accuracy: 1e-9)
            XCTAssertEqual(run.travel(voice, at: due + 3), 1)
            // On a 60 Hz display the ring is drawn landed on the first frame at or after its time.
            var frame = run.begins
            while !run.landed(voice, at: frame) { frame += 1.0 / 60 }
            worst = max(worst, frame - due)
            XCTAssertLessThan(frame - due, 1.0 / 60)
        }
        XCTAssertEqual(run.lastLanding - run.origin, replay.spreadMS(.measured) * 50 / 1000, accuracy: 1e-9)
        XCTAssertEqual(run.ends, run.lastLanding + RoomReplay.tail)
        XCTAssertFalse(run.locks, "the measured take never claims a lock")
        print(String(format: "Replay ring drawn within %.1f ms of its measured arrival (limit 16.7)", worst * 1000))
    }

    func testInSyncLandsTogetherAndOnlyAnAlignedRoomLocks() throws {
        // Delays that leave 0.18 ms between the first and last arrival.
        let replay = RoomReplay(timings([(receiver, 0, 37.20, 12.40), (receiver, 1, 41.85, 7.75), (receiver, 2, 49.60, 0), (receiver, 4, 44.10, 5.32)]))!
        XCTAssertEqual(replay.spreadMS(.synced), 0.18, accuracy: 1e-9)
        let run = ReplayRun(replay, take: .synced, origin: 500)
        let landings = replay.voices.map(run.lands)
        XCTAssertLessThan(try XCTUnwrap(landings.max()) - (try XCTUnwrap(landings.min())), 1.0 / 60, "one frame holds every arrival")
        XCTAssertEqual(try XCTUnwrap(landings.max()) - 500, 0.18 * 50 / 1000, accuracy: 1e-9)
        XCTAssertTrue(run.locks)
        var frame = run.begins, landed = [Int]()
        while frame < run.ends {
            landed.append(replay.voices.filter { run.landed($0, at: frame) }.count)
            frame += 1.0 / 60
        }
        XCTAssertEqual(Set(landed), [0, 4], "no frame shows the room half arrived")
        // Three milliseconds apart is not a lock, and the replay does not pretend it is.
        let loose = RoomReplay(timings([(receiver, 0, 37.2, 9.4), (receiver, 1, 49.6, 0)]))!
        XCTAssertEqual(loose.spreadMS(.synced), 3, accuracy: 1e-9)
        XCTAssertFalse(loose.locks(.synced))
        XCTAssertFalse(replay.locks(.measured))
    }

    func testARoomThatIsNotAlignedStillSoundsLikeItsPicture() throws {
        // A delay nudged a millisecond too long: the picture shows it 200 times
        // slower, and the ticks have to reach the seat that far apart too.
        let replay = try XCTUnwrap(RoomReplay(timings([(receiver, 0, 41.5, 2.75), (receiver, 1, 43.25, 0)])))
        XCTAssertEqual(replay.slow, 200)
        XCTAssertEqual(replay.spreadMS(.synced), 1, accuracy: 1e-9)
        var worst = 0.0
        for take in RoomReplay.Take.allCases {
            let starts = RoomTicks.schedule(replay, take: take)
            // A tick reaches the seat after its start, its delay line and its measured way there.
            let seat = replay.voices.map { Double(try! XCTUnwrap(starts[$0.address])) / 48_000 + $0.time(.synced) / 1000 }
            let first = try XCTUnwrap(seat.min())
            for (voice, heard) in zip(replay.voices, seat) {
                worst = max(worst, abs(heard - first - replay.offset(voice, take)))
            }
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(starts.values.min()), RoomTicks.leadFrames)
        }
        XCTAssertLessThan(worst, 1.0 / 48_000, "within one sample of the picture")
    }

    func testTheFirstRingIsTimedFromTheRigAndNotFromTheMicrophone() throws {
        let avr = AudioDeviceSummary(id: 7, uid: "avr", name: "Receiver", outputChannelCount: 6, speakerMap: .fallback(channelCount: 6),
                                     sampleRate: 48_000, transport: .hdmi, latencyMS: 12, bufferFrames: 512)
        var out = Destination(avr)
        let source = FieldSource(name: "Mac", kind: .system)
        let near = SpeakerTiming(delayMS: 1.75, basis: .microphone, arrivalMS: 41.5)
        let far = SpeakerTiming(delayMS: 0, basis: .microphone, arrivalMS: 43.25)
        out.setTiming(near, at: 0)
        out.setTiming(far, at: 1)
        let room = ListeningRoom(layout: .stereo, source: source.id, speakers: [.init(.left, out.id, 0), .init(.right, out.id, 1)])
        let field = try room.applying(to: .init(sources: [source], outputs: [out]))
        let inventory = Inventory(outputs: [avr])
        let left = SpeakerAddress(out.id, 0), right = SpeakerAddress(out.id, 1)
        let replay = try XCTUnwrap(RoomReplay([(left, near), (right, far)]))
        // The room's speakers share one clock: 1536 frames in hand, then the receiver's own 12 ms.
        let path = 1536.0 / 48_000 + 0.012
        XCTAssertEqual(inventory.pathDelay(field.outputs[0], in: field), path, accuracy: 1e-9)
        for take in RoomReplay.Take.allCases {
            // The first tick leaves after the rig's lead, its delay line and the way through the device.
            let origin = RoomTicks.origin(ran: 100, replay: replay, take: take, in: field, inventory: inventory)
            XCTAssertEqual(origin, 100 + 1 + 0.00175 + path, accuracy: 1e-9, "\(take)")
            // A microphone adds its own buffer to every arrival it reports. That must not move the picture.
            let padded = try XCTUnwrap(RoomReplay([(left, SpeakerTiming(delayMS: 1.75, basis: .microphone, arrivalMS: 73.5)),
                                                   (right, SpeakerTiming(delayMS: 0, basis: .microphone, arrivalMS: 75.25))]))
            XCTAssertEqual(RoomTicks.origin(ran: 100, replay: padded, take: take, in: field, inventory: inventory), origin, accuracy: 1e-12)
        }
    }

    /// Render a programmed rig offline and return where each channel peaked.
    private func peaks(_ room: ListeningRoom, _ monitors: [Destination], _ replay: RoomReplay,
                       _ take: RoomReplay.Take, frames total: Int) throws -> [SpeakerAddress: (frame: Int, value: Float)] {
        let engine = cf_studio()!, plan = cf_plan()!
        defer { cf_free(engine); cf_plan_free(plan) }
        try RoomTicks.prepare(engine, plan: plan, room: room, monitors: monitors, channels: monitors.map(\.channels),
                              replay: replay, take: take)
        XCTAssertEqual(Int(cf_tick_length(engine)), (RoomTicks.schedule(replay, take: take).values.max() ?? 0) + RoomTicks.tick.count)
        var found = [SpeakerAddress: (frame: Int, value: Float)]()
        var position = 0
        while position < total {
            cf_render(engine, Int32(CFBlock))
            for (index, monitor) in monitors.enumerated() {
                let buffer = UnsafeBufferPointer(start: cf_out_buffer(engine, Int32(index)), count: Int(CFBlock) * monitor.channels)
                for frame in 0 ..< Int(CFBlock) {
                    for channel in 0 ..< monitor.channels {
                        let value = buffer[frame * monitor.channels + channel]
                        let address = SpeakerAddress(monitor.id, channel)
                        if abs(value) > abs(found[address]?.value ?? 0) { found[address] = (position + frame, value) }
                    }
                }
            }
            position += Int(CFBlock)
            XCTAssertEqual(Int(cf_tick_position(engine)), position)
        }
        return found
    }

    func testTicksLeaveEachSpeakerOnTheirScheduledSampleThroughTheRealDelayLines() throws {
        let source = FieldSource(name: "Mac", kind: .system)
        var front = Destination(name: "Receiver", deviceUID: "avr", map: .fallback(channelCount: 6))
        var top = Destination(name: "Ceiling", deviceUID: "air", map: .fallback(channelCount: 2))
        let layout: [(SpeakerChannelRole, Int, Bool, Double, Double, Double)] = [
            (.left, 0, true, 37.20, 12.40, 0), (.right, 1, true, 41.85, 7.75, -3), (.center, 2, true, 49.60, 0, 0),
            (.heightLeft, 0, false, 44.10, 5.50, 0), (.heightRight, 1, false, 46.00, 3.60, 0)]
        var speakers = [RoomSpeaker]()
        var measured = [(address: SpeakerAddress, timing: SpeakerTiming)]()
        for (role, channel, wired, arrival, delay, trim) in layout {
            let timing = SpeakerTiming(delayMS: delay, trimDB: trim, basis: .microphone, arrivalMS: arrival)
            if wired { front.setTiming(timing, at: channel) } else { top.setTiming(timing, at: channel) }
            let speaker = RoomSpeaker(role, wired ? front.id : top.id, channel)
            speakers.append(speaker)
            measured.append((speaker.address, timing))
        }
        let room = ListeningRoom(layout: .fiveOneTwo, source: source.id, speakers: speakers)
        let replay = try XCTUnwrap(RoomReplay(measured))
        XCTAssertEqual(replay.slow, 50)
        let crest = try XCTUnwrap(RoomTicks.tick.indices.max { abs(RoomTicks.tick[$0]) < abs(RoomTicks.tick[$1]) })
        var worst = 0
        for take in RoomReplay.Take.allCases {
            let starts = RoomTicks.schedule(replay, take: take)
            let found = try peaks(room, [front, top], replay, take, frames: 96_000)
            for (speaker, entry) in zip(speakers, layout) {
                let timing = entry.2 ? front.timing(speaker.channel) : top.timing(speaker.channel)
                let stagger = take == .measured ? (entry.3 - 37.20) * 50 / 1000 : 0
                let start = RoomTicks.leadFrames + Int((stagger * 48_000).rounded())
                XCTAssertEqual(starts[speaker.address], start)
                // Out of the delay line the tick is exactly its delay later.
                let due = start + Int((timing.delayMS * 48).rounded()) + crest
                let heard = try XCTUnwrap(found[speaker.address])
                worst = max(worst, abs(heard.frame - due))
                XCTAssertEqual(heard.frame, due, "\(take) \(speaker.role)")
                XCTAssertEqual(abs(heard.value), abs(RoomTicks.tick[crest]) * Float(pow(10, timing.trimDB / 20)), accuracy: 1e-6)
            }
            // Speakers the room does not use stay silent.
            for channel in 3 ..< 6 { XCTAssertNil(found[SpeakerAddress(front.id, channel)]) }
            if take == .synced {
                // Add each speaker's measured arrival and the room lands together.
                let ears = zip(speakers, layout).map { speaker, entry in
                    Double(found[speaker.address]!.frame - crest) / 48 + entry.3
                }
                XCTAssertLessThan(ears.max()! - ears.min()!, RoomReplay.lockedMS)
            }
        }
        XCTAssertLessThan(Double(worst) / 48, 1, "within 1 ms of schedule")
        print("Tick error against schedule: \(worst) samples (limit 48, which is 1 ms)")
    }

    func testATickIsShortQuietAndHasNoStep() {
        let tick = RoomTicks.tick
        XCTAssertLessThanOrEqual(Double(tick.count) / 48, 2.5, "milliseconds")
        XCTAssertEqual(tick[0], 0)
        XCTAssertEqual(tick[tick.count - 1], 0, accuracy: 1e-3)
        XCTAssertLessThan(tick.map(abs).max()!, 0.08)
        XCTAssertEqual(tick.reduce(0, +), 0, accuracy: 1e-4, "no DC to thump a woofer")
        let steepest = zip(tick, tick.dropFirst()).map { abs($1 - $0) }.max()!
        XCTAssertLessThan(steepest, 0.012)
    }

    func testARigRefusesTicksItCannotPlayAndNeverMixesProgramAudio() throws {
        let engine = cf_studio()!, plan = cf_plan()!
        defer { cf_free(engine); cf_plan_free(plan) }
        cf_input(plan, 0, 2, 440, 0.5)
        cf_output(plan, 0, 1, 2, 0, 1, -1, 1, 0, 0, true, true)
        cf_path(plan, 0, 1, 0, 0, 1, 0)
        XCTAssertTrue(cf_commit(engine, plan))
        let tick = RoomTicks.tick
        XCTAssertFalse(cf_tick(engine, 1, 0, 0, tick, Int32(tick.count)), "no such output")
        XCTAssertFalse(cf_tick(engine, 0, 2, 0, tick, Int32(tick.count)), "no such channel")
        XCTAssertFalse(cf_tick(engine, 0, 0, -1, tick, Int32(tick.count)))
        XCTAssertFalse(cf_tick(engine, 0, 0, 0, tick, 0))
        XCTAssertEqual(cf_tick_length(engine), 0)
        XCTAssertTrue(cf_tick(engine, 0, 1, 100, tick, Int32(tick.count)))
        var loudest: Float = 0, other: Float = 0
        for _ in 0 ..< 4 {
            cf_render(engine, Int32(CFBlock))
            let buffer = UnsafeBufferPointer(start: cf_out_buffer(engine, 0), count: Int(CFBlock) * 2)
            for frame in 0 ..< Int(CFBlock) {
                other = max(other, abs(buffer[frame * 2]))
                loudest = max(loudest, abs(buffer[frame * 2 + 1]))
            }
        }
        XCTAssertEqual(other, 0, "the tone on the desk does not leak into a replay")
        XCTAssertEqual(loudest, tick.map(abs).max()!, accuracy: 1e-6)
    }
}
