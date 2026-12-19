import XCTest
import CenterFieldDSP
@testable import CenterFieldCore

/// A speaker heard from another room is too faint for one sweep pair to prove.
/// These tests hold the rule that replaces that proof: repeat the sweep, time
/// every pair on its own, and trust the arrival only when the repeats agree.
final class FaintSpeakerTests: XCTestCase {
    struct Noise {
        var state: UInt64
        mutating func roll() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: state >> 32)) / 2147483648
        }
    }

    private func reading(_ lag: Int, level: Double = -70, clipped: Bool = false) -> ProbeFeatures {
        .init(lag: lag, levelDB: level, features: [1, 0.08, 0.08, 0.9, 0.02, 0, 0.9], clipped: clipped, reflections: nil)
    }

    /// One sweep pair in room noise, as the microphone would return it.
    private func capture(_ sweep: Sweep, lag: Int, gain: Float, noise: Float, seed: UInt64) -> [Float] {
        var random = Noise(state: seed)
        var audio = [Float](repeating: 0, count: sweep.wave.count + 172_800)
        for i in audio.indices { audio[i] = random.roll() * noise }
        for i in sweep.wave.indices { audio[i + lag] += sweep.wave[i] * gain }
        return audio
    }

    func testRepeatsThatAgreeAreTrustedAndTakeTheirMiddle() throws {
        // The arrivals measured from a HomePod in another room, in frames. One stray is
        // 17 ms early. The other is inside two milliseconds and counts with the rest.
        let lags = [24_815, 24_012, 24_897, 24_901, 24_900, 24_897, 24_903, 24_907]
        let timing = try SweepConsensus.timing(lags.map { reading($0) }, searched: 172_800)
        XCTAssertEqual(timing.arrivalMS!, 24_900.0 / 48, accuracy: 0.0001, "the middle of the seven that agree")
        XCTAssertEqual(timing.basis, .microphone)
        XCTAssertGreaterThanOrEqual(timing.confidence!, 0.8)
        // A far speaker's level says nothing about the speakers beside the listener.
        XCTAssertNil(timing.levelDB)
        XCTAssertTrue(timing.valid)
    }

    func testFourOfEightAgreeingIsEnoughAndThreeIsNot() throws {
        let scattered = [3_000, 41_000, 77_500, 120_000]
        let four = ([10_000, 10_030, 10_060, 10_090] + scattered).map { reading($0) }
        XCTAssertEqual(try SweepConsensus.timing(four, searched: 172_800).arrivalMS!, 10_060.0 / 48, accuracy: 0.0001)
        let three = ([10_000, 10_030, 10_060, 15_000] + scattered).map { reading($0) }
        XCTAssertThrowsError(try SweepConsensus.timing(three, searched: 172_800))
        // Two milliseconds is the whole width, not a distance from the middle.
        let wide = ([10_000, 10_050, 10_100, 10_150] + scattered).map { reading($0) }
        XCTAssertThrowsError(try SweepConsensus.timing(wide, searched: 172_800))
    }

    func testNoiseSilenceAndClippingAreNeverTrusted() throws {
        var random = Noise(state: 91)
        for _ in 0 ..< 200 {
            let rounds = (0 ..< 8).map { _ in reading(Int(abs(random.roll()) * 172_000)) }
            let lags = rounds.map(\.lag).sorted()
            // Skip the rare draw that really does hold four within two milliseconds.
            if (0 ... 4).contains(where: { lags[$0 + 3] - lags[$0] <= SweepConsensus.tolerance }) { continue }
            XCTAssertThrowsError(try SweepConsensus.timing(rounds, searched: 172_800))
        }
        // A dead microphone returns the same nothing every time.
        XCTAssertThrowsError(try SweepConsensus.timing((0 ..< 8).map { _ in reading(0, level: -200) }, searched: 172_800))
        let clipped = (0 ..< 8).map { reading(10_000, clipped: $0 == 3) }
        XCTAssertThrowsError(try SweepConsensus.timing(clipped, searched: 172_800)) {
            XCTAssertTrue($0.localizedDescription.contains("clipped"))
        }
        XCTAssertThrowsError(try SweepConsensus.timing([], searched: 172_800))
    }

    func testAFaintSweepFailsAloneAndPassesByAgreement() throws {
        // The level the HomePod reached this microphone at, under the noise of a lived-in room.
        let quiet = Sweep.main, loud = Sweep(bass: false, boostDB: Sweep.loudest)
        let lag = 24_900
        let gain: Float = 0.0011, noise: Float = 0.004
        let alone = try SweepAnalyzer.analyze(capture(quiet, lag: lag, gain: gain, noise: noise, seed: 7), sweep: quiet)
        XCTAssertThrowsError(try alone.timing(), "one usual sweep pair cannot prove a speaker this faint")
        let rounds = try (0 ..< Sweep.repeats).map { round in
            try SweepAnalyzer.analyze(capture(loud, lag: lag, gain: gain, noise: noise, seed: UInt64(100 + round)), sweep: loud)
        }
        let timing = try SweepConsensus.timing(rounds, searched: 172_800)
        XCTAssertEqual(timing.arrivalMS!, Double(lag) / 48, accuracy: Double(SweepConsensus.tolerance) / 48)
        // The same repeats with no speaker in them agree on nothing.
        let empty = try (0 ..< Sweep.repeats).map { round in
            try SweepAnalyzer.analyze(capture(loud, lag: lag, gain: 0, noise: noise, seed: UInt64(300 + round)), sweep: loud)
        }
        XCTAssertThrowsError(try SweepConsensus.timing(empty, searched: 172_800))
    }

    func testASpeakerHeardByManyPathsIsTimedByTheArrivalThatRecurs() throws {
        // Through a doorway the HomePod reached the microphone by paths 2 to 40 ms apart, none much
        // stronger than the rest. Each pair chose a different one as its arrival, so no four first
        // choices agreed. Six of the eight pairs still heard the path at 25,040 frames.
        func heard(_ chosen: Int, _ others: [(Int, Float)]) -> ProbeFeatures {
            var item = reading(chosen)
            item.arrivals = others.map { .init(lag: $0.0, strength: $0.1) }
            return item
        }
        let rounds = [
            heard(45_188, [(45_188, 1), (46_498, 0.9), (75_836, 0.6)]),                       // drowned by a noise
            heard(156_514, [(156_514, 1), (157_592, 0.9), (25_490, 0.7), (25_070, 0.6)]),
            heard(1_896, [(3_891, 1), (3_818, 0.9), (25_031, 0.8), (25_327, 0.6)]),
            heard(24_091, [(26_079, 1), (25_543, 0.8), (25_069, 0.7), (25_464, 0.6)]),
            heard(24_977, [(26_077, 1), (25_106, 0.8), (25_234, 0.7), (25_029, 0.6), (24_977, 0.55)]),
            heard(24_976, [(26_076, 1), (25_106, 0.9), (27_492, 0.7), (25_028, 0.6), (24_976, 0.55)]),
            heard(24_416, [(25_234, 1), (25_148, 0.9), (26_078, 0.8), (25_030, 0.7), (24_416, 0.55)]),
            heard(140_000, [(140_000, 1), (91_000, 0.8)])                                     // and another
        ]
        XCTAssertGreaterThan(Set(rounds.map(\.lag)).count, 6, "the first choices are all over the place")
        let timing = try SweepConsensus.timing(rounds, searched: 172_800)
        XCTAssertEqual(timing.arrivalMS!, 25_031.0 / 48, accuracy: 1, "the path six pairs heard")
        XCTAssertGreaterThanOrEqual(timing.confidence!, 0.8)
        XCTAssertNil(timing.levelDB)
        // The same eight with that path taken out agree on nothing, even though four heard another one:
        // 26,076 to 26,079 frames is four pairs, which is still enough, so take that out as well.
        let without = rounds.map { round -> ProbeFeatures in
            var item = round
            item.arrivals = round.arrivals.filter { !(25_020 ... 25_120).contains($0.lag) && !(26_070 ... 26_085).contains($0.lag) }
            return item
        }
        XCTAssertThrowsError(try SweepConsensus.timing(without, searched: 172_800))
    }

    func testNoiseOfferingSixArrivalsAPairIsStillNotTrusted() throws {
        var random = Noise(state: 2_718)
        for _ in 0 ..< 300 {
            let rounds = (0 ..< 8).map { _ -> ProbeFeatures in
                let lags = (0 ..< ProbeFeatures.arrivalLimit).map { _ in Int(abs(random.roll()) * 172_000) }
                var item = reading(lags[0])
                item.arrivals = lags.enumerated().map { .init(lag: $0.element, strength: 1 - Float($0.offset) * 0.1) }
                return item
            }
            XCTAssertThrowsError(try SweepConsensus.timing(rounds, searched: 172_800))
        }
    }

    func testEchoesOfSimilarStrengthInNoiseAgreeOnOneOfThem() throws {
        // Three paths of similar strength, each below what one pair can prove.
        let loud = Sweep(bass: false, boostDB: Sweep.loudest)
        let paths: [(lag: Int, gain: Float)] = [(24_100, 0.0008), (24_420, 0.0010), (25_030, 0.0009)]
        let rounds = try (0 ..< Sweep.repeats).map { round -> ProbeFeatures in
            var audio = capture(loud, lag: paths[0].lag, gain: paths[0].gain, noise: 0.004, seed: UInt64(500 + round))
            for path in paths.dropFirst() {
                for i in loud.wave.indices { audio[i + path.lag] += loud.wave[i] * path.gain }
            }
            return try SweepAnalyzer.analyze(audio, sweep: loud)
        }
        XCTAssertTrue(rounds.allSatisfy { !$0.arrivals.isEmpty && $0.arrivals.count <= ProbeFeatures.arrivalLimit })
        XCTAssertTrue(rounds.allSatisfy { round in round.arrivals.contains { $0.lag == round.lag } },
                      "the arrival a pair chose is always among those it offers")
        let timing = try SweepConsensus.timing(rounds, searched: 172_800)
        let frame = timing.arrivalMS! * 48
        XCTAssertTrue(paths.contains { abs(Double($0.lag) - frame) <= Double(SweepConsensus.tolerance) }, "settled at \(frame)")
    }

    func testALouderSweepStaysBelowFullScaleAndIsNeverLouderThanNeeded() {
        XCTAssertLessThanOrEqual(Sweep.main.wave.map(abs).max()!, 0.02401)
        let loudest = Sweep(bass: false, boostDB: 99)
        XCTAssertEqual(loudest.boostDB, Sweep.loudest)
        XCTAssertLessThan(loudest.wave.map(abs).max()!, 0.4, "the loudest sweep peaks below −8 dBFS")
        XCTAssertEqual(Sweep(bass: false, boostDB: -3).boostDB, 0)
        XCTAssertEqual(Sweep.boost(for: -95), Sweep.loudest)
        XCTAssertEqual(Sweep.boost(for: -60), 10)
        XCTAssertEqual(Sweep.boost(for: -44), 0, "a speaker that already reads clearly is not played louder")
    }

    func testOnlyTheFaintSpeakersAreSweptAgain() throws {
        let devices = [
            AudioDeviceSummary(id: 1, uid: "near", name: "Desk", outputChannelCount: 2,
                               speakerMap: .fallback(channelCount: 2), sampleRate: 48000, transport: .speakers, latencyMS: 22),
            AudioDeviceSummary(id: 2, uid: "far", name: "Kitchen", outputChannelCount: 2,
                               speakerMap: .fallback(channelCount: 2), sampleRate: 48000, transport: .airPlay, latencyMS: 360)
        ]
        let outs = devices.map { Destination($0) }
        let source = FieldSource(name: "Calibration", kind: .system)
        let speakers: [RoomSpeaker] = [.init(.left, outs[0].id, 0), .init(.right, outs[1].id, 0)]
        let field = try ListeningRoom(layout: .stereo, source: source.id, speakers: speakers)
            .applying(to: .init(sources: [source], outputs: outs))
        let microphone = InputDevice(id: 5, name: "Seat", uid: "capture", channels: 1, rate: 48000)
        let engine = try XCTUnwrap(cf_studio()), plan = try XCTUnwrap(cf_plan())
        defer { cf_free(engine); cf_plan_free(plan) }
        cf_attach(plan, true, 0, nil)
        let far = speakers[1].address
        let segments = try RoomMeasurement.prepare(engine, plan: plan, field: field, input: microphone, channel: 0,
                                                   monitors: field.monitors, devices: devices, corrected: false,
                                                   louder: [far: 24], rounds: Sweep.repeats, only: [far])
        XCTAssertEqual(segments.count, Sweep.repeats)
        XCTAssertTrue(segments.allSatisfy { $0.speaker.address == far && $0.sweep.boostDB == 24 })
        // The near speaker's device is still part of the pass, so both keep the timing they were measured with.
        XCTAssertNotNil(cf_out_buffer(engine, 0))
        XCTAssertNotNil(cf_out_buffer(engine, 1))
        XCTAssertEqual(RoomMeasurement.rounds(for: 1), Sweep.repeats)
        XCTAssertEqual(RoomMeasurement.rounds(for: 12), 5)
        XCTAssertThrowsError(try RoomMeasurement.prepare(engine, plan: plan, field: field, input: microphone, channel: 0,
                                                         monitors: field.monitors, devices: devices, corrected: false,
                                                         rounds: 1, only: []))
    }

    func testAMeasuredAirPlaySpeakerFollowsItsReportedDelay() throws {
        func outputs(airPlay reported: Double, connection: Int) -> [AudioDeviceSummary] {
            [AudioDeviceSummary(id: 1, uid: "near", name: "Desk", outputChannelCount: 2,
                                speakerMap: .fallback(channelCount: 2), sampleRate: 48000, transport: .speakers, latencyMS: 22),
             AudioDeviceSummary(id: 141, uid: "95406408-5412-44BE-A673-A4BCD7E9F913-\(connection)-Audio", name: "AirPlay",
                                outputChannelCount: 2, speakerMap: .fallback(channelCount: 2), sampleRate: 48000,
                                transport: .airPlay, latencyMS: reported)]
        }
        let first = outputs(airPlay: 352.7, connection: 66136076974583)
        let outs = first.map { Destination($0) }
        let source = FieldSource(name: "Music", kind: .system)
        let near = SpeakerAddress(outs[0].id, 0), far = SpeakerAddress(outs[1].id, 0)
        let room = ListeningRoom(layout: .stereo, source: source.id, speakers: [.init(.left, near.output, 0), .init(.right, far.output, 0)])
        let plan = try TimingPlan(arrivals: [near: .init(basis: .microphone, arrivalMS: 117.35, levelDB: -43, confidence: 0.99),
                                             far: .init(basis: .microphone, arrivalMS: 510.08, confidence: 0.99, reportedMS: 352.7)])
        let saved = try plan.applying(to: room.applying(to: .init(sources: [source], outputs: outs)))
        XCTAssertEqual(saved.output(near.output)!.timing(0).delayMS, 392.73, accuracy: 0.011)
        XCTAssertEqual(saved.output(near.output)!.timing(0).trimDB, 0, "the near speaker is not turned down to meet a far one")

        // The same connection changes nothing.
        XCTAssertEqual(Inventory(outputs: first).resolvingMonitors(in: saved), saved)

        // A new connection has a new UID and reports a longer delay. The saved output still binds, and the near speaker waits longer.
        let slower = Inventory(outputs: outputs(airPlay: 397.7, connection: 66999000000001))
        XCTAssertTrue(slower.unavailable(saved).isEmpty)
        let later = slower.resolvingMonitors(in: saved)
        XCTAssertEqual(later.output(near.output)!.timing(0).delayMS, 437.73, accuracy: 0.011)
        XCTAssertEqual(later.output(far.output)!.timing(0).delayMS, 0)
        XCTAssertEqual(later.output(far.output)!.timing(0).reportedMS!, 397.7, accuracy: 0.0001)
        XCTAssertEqual(later.output(far.output)!.timing(0).arrivalMS!, 555.08, accuracy: 0.0001)
        XCTAssertEqual(slower.resolvingMonitors(in: later), later, "following settles in one step")

        // A shorter delay brings the near speaker back the other way, and the whole trip returns to the start.
        let faster = Inventory(outputs: outputs(airPlay: 307.7, connection: 67000000000002)).resolvingMonitors(in: later)
        XCTAssertEqual(faster.output(near.output)!.timing(0).delayMS, 347.73, accuracy: 0.011)
        let back = Inventory(outputs: first).resolvingMonitors(in: faster)
        XCTAssertEqual(back.output(near.output)!.timing(0).delayMS, saved.output(near.output)!.timing(0).delayMS, accuracy: 0.011)

        // A hand-set gap between the two is kept when the output moves.
        var tuned = saved
        var nudged = tuned.outputs[1].timing(0)
        nudged.delayMS = 12
        nudged.basis = .manual
        tuned.outputs[1].setTiming(nudged, at: 0)
        let moved = slower.resolvingMonitors(in: tuned)
        XCTAssertEqual(moved.output(near.output)!.timing(0).delayMS - moved.output(far.output)!.timing(0).delayMS,
                       392.73 - 12 + 45, accuracy: 0.011)
        XCTAssertEqual(moved.outputs.flatMap { $0.timings ?? [] }.map(\.delayMS).min(), 0)

        // An output that was never timed by microphone carries no reported delay and is left alone.
        var plain = saved
        var unknown = plain.outputs[1].timing(0)
        unknown.reportedMS = nil
        plain.outputs[1].setTiming(unknown, at: 0)
        XCTAssertEqual(slower.resolvingMonitors(in: plain), plain)

        // Saved timings written before this field existed still load.
        let old = try JSONDecoder().decode(SpeakerTiming.self, from: Data(#"{"delayMS":3,"trimDB":0,"basis":"microphone","arrivalMS":9}"#.utf8))
        XCTAssertNil(old.reportedMS)
        XCTAssertEqual(try JSONDecoder().decode(Field.self, from: JSONEncoder().encode(later)), later)
    }

    func testTheSystemAirPlayRouteKeepsOneIdentityAcrossConnections() {
        func route(_ uid: String, object: UInt32 = 141, name: String = "AirPlay") -> AudioDeviceSummary {
            .init(id: object, uid: uid, name: name, outputChannelCount: 2, speakerMap: .fallback(channelCount: 2),
                  sampleRate: 48000, transport: .airPlay)
        }
        let one = route("95406408-5412-44be-a673-a4bcd7e9f913-64238757218541-Audio")
        let two = route("95406408-5412-44be-a673-a4bcd7e9f913-66136076974583-Audio", object: 188)
        XCTAssertEqual(one.uid, two.uid)
        XCTAssertNotEqual(one.hardwareUID, two.hardwareUID)
        // Another Mac's route, and anything that is not this shape, stays apart.
        XCTAssertNotEqual(one.uid, route("11111111-5412-44be-a673-a4bcd7e9f913-64238757218541-Audio").uid)
        XCTAssertNil(AirPlay.systemRoute("AirPlay"))
        XCTAssertNil(AirPlay.systemRoute("95406408-5412-44be-a673-a4bcd7e9f913-Audio"))
        XCTAssertNil(AirPlay.systemRoute("95406408-5412-44be-a673-a4bcd7e9f913-12ab-Audio"))
        XCTAssertNil(AirPlay.systemRoute("95406408-5412-44be-a673-a4bcd7e9f913-123-Video"))
        // The older generic route keeps its boundary: one object, one open app.
        XCTAssertNotEqual(route("AirPlay", object: 122).uid, route("AirPlay", object: 525).uid)
    }
}
