import Accelerate
import Foundation
import XCTest
@testable import CenterFieldCore

/// Rectangular rooms with direct sound, wall, ceiling and floor images through
/// second order. Repeat at the same seat with a small position error, changing
/// level, transport delay, noise, reflection gain and the channel permutation.
/// The generator never consults any of the classifier's measurements.
private struct AcousticFixture {
    typealias P = SIMD3<Double>
    let size: P
    let seat: P
    let micOffset: P
    let speakers: [P]
    let surfaces: [Double]
    let seed: UInt64

    init(seed: UInt64) {
        self.seed = seed
        var random = SweepModelTests.Noise(state: seed)
        func rand(_ a: Double, _ b: Double) -> Double { a + (b-a) * (1 + Double(random.roll())) * 0.5 }
        let x = rand(4, 8.4), y = rand(4.8, 10.2), h = rand(2.4, 3.8)
        size = P(x, y, h)
        seat = P(rand(0.38, 0.62)*x, rand(0.49, 0.68)*y, rand(0.87, 1.31))
        micOffset = P(rand(-0.012,0.012), rand(-0.012,0.012), rand(-0.008,0.008))
        speakers = [
            P(rand(0.4,1.1), rand(0.36,1.2), rand(0.7,1.45)),
            P(x-rand(0.4,1.1), rand(0.36,1.2), rand(0.7,1.45)),
            P(x/2, rand(0.2,0.8), rand(0.5,1.2)),
            P(rand(0.25,0.63), y*rand(0.72,0.89), rand(1,1.8)),
            P(x-rand(0.25,0.63), y*rand(0.72,0.89), rand(1,1.8))
        ]
        surfaces = (0..<6).map { _ in rand(0.20,0.47) }
    }

    func response(_ index: Int, repeatScan: Bool, echoes: Bool = true) throws -> ProbeFeatures {
        var random = SweepModelTests.Noise(state: seed &* 999_331 &+ UInt64(index * 891 + (repeatScan ? 21 : 1)))
        let mic = repeatScan ? seat + micOffset : seat
        let speaker = speakers[index]
        func distance(_ p: P) -> Double {
            let d = p - mic
            return sqrt(d.x*d.x + d.y*d.y + d.z*d.z)
        }
        func mirror(_ p: P, _ wall: Int) -> P {
            let i = wall / 2
            var image = p
            image[i] = wall % 2 == 0 ? -p[i] : 2 * size[i] - p[i]
            return image
        }
        let d = distance(speaker)
        let volume = 0.22 + abs(random.roll()) * 0.48
        let offset = (repeatScan ? 5750 : 530) + Int(470 * abs(random.roll()))
        let wave = Sweep.main.wave
        var samples = [Float](repeating: 0, count: offset + wave.count + 7000)
        for i in samples.indices { samples[i] = random.roll() * 0.00038 }
        func arrival(_ p: P, coefficient: Double) {
            let length = distance(p)
            let at = offset + Int((length / 343 * 48_000).rounded())
            var amp = volume * Float(d / length * coefficient) * (1 + random.roll() * 0.035)
            samples.withUnsafeMutableBufferPointer { buffer in
                let destination = buffer.baseAddress! + at
                vDSP_vsma(wave, 1, &amp, destination, 1, destination, 1, vDSP_Length(wave.count))
            }
        }
        arrival(speaker, coefficient: 1)
        if echoes {
            for wall in 0..<6 {
                let image = mirror(speaker, wall)
                arrival(image, coefficient: surfaces[wall])
                for next in 0..<6 where next / 2 > wall / 2 || (next / 2 == wall / 2 && next != wall) {
                    arrival(mirror(image, next), coefficient: surfaces[wall] * surfaces[next])
                }
            }
        }
        return try SweepAnalyzer.analyze(samples, sweep: .main)
    }
}

final class SpeakerRecognitionTests: XCTestCase {
    private let mic = InputDevice(id: 41, name: "Measure", uid: "fixture-mic", channels: 2, rate: 48000)
    private let output = Destination(name: "AVR", deviceUID: "fixture-avr", map: .init(center: 2, lfe: 3))
    private var room: ListeningRoom {
        .init(layout: .fiveOne, source: UUID(), speakers: RoomLayout.fiveOne.roles.map { .init($0, output.id, output.map[$0]!) })
    }

    private func scan(_ fixture: AcousticFixture, order: [Int], again: Bool, room: ListeningRoom) throws -> RoomScan {
        var profiles = [SpeakerAddress: ReflectionProfile]()
        var readings = [SpeakerAddress: SpeakerTiming]()
        let eligible = room.speakers.filter { $0.role != .lfe }
        for (i, channel) in order.enumerated() {
            let result = try fixture.response(i, repeatScan: again)
            let address = eligible[channel].address
            profiles[address] = result.reflections
            readings[address] = try result.timing()
        }
        let sub = SpeakerAddress(output.id, 3)
        readings[sub] = .init(basis: .microphone, arrivalMS: 98, levelDB: -51, confidence: 0.98)
        return try .init(timing: TimingPlan(arrivals: readings, subwoofers: [sub]),
                         microphone: RoomScan.identifier(mic, channel: 0), profiles: profiles)
    }

    private func benchmark(start: UInt64, count: Int) throws {
        let room = room
        let natural = Array(0..<5)
        let speakers = room.speakers.filter { $0.role != .lfe }
        var accepted = 0, incorrect = 0, declined = 0, wrongRoom = 0, beyondBaseline = 0
        var prior: SpeakerReference?
        for i in 0..<count {
            let fixture = AcousticFixture(seed: start + UInt64(i * 3217))
            let first = try scan(fixture, order: natural, again: false, room: room)
            let shift = i % 4 + 1
            let order = natural.map { ($0 + shift) % 5 }
            let repeatVisit = try scan(fixture, order: order, again: true, room: room)
            if ProcessInfo.processInfo.environment["CENTERFIELD_REFLECTION_DIAGNOSTICS"] == "1" {
                let prior = speakers.map { first.profiles[$0.address] }
                let live = order.map { repeatVisit.profiles[speakers[$0].address] }
                var selfScores = [Double](), crosses = [Double](), repeated = [Double]()
                for i in natural {
                    if let a = prior[i] {
                        if let b = live[i] { repeated.append(a.similarity(to: b)) }
                        for j in natural where i != j {
                            if let b = prior[j] { selfScores.append(a.similarity(to: b)) }
                            if let b = live[j] { crosses.append(a.similarity(to: b)) }
                        }
                    }
                }
                print("Probe \(i) features: \(first.profiles.count), \(repeatVisit.profiles.count), closest pair \(selfScores.max() ?? 0), worst repeat \(repeated.min() ?? 0), closest impostor \(crosses.max() ?? 0)")
            }
            if let prior, prior.compare(room: room, scan: repeatVisit) != .uncertain { wrongRoom += 1 }
            guard let saved = SpeakerReference(room: room, scan: first) else {
                declined += 5
                beyondBaseline += 1
                continue
            }
            prior = saved
            switch saved.compare(room: room, scan: repeatVisit) {
            case .uncertain: declined += 5
            case let .moved(proposal):
                let repaired = try proposal.applying(to: room)
                for k in natural {
                    if repaired.speakers.contains(where: { $0.address == speakers[order[k]].address && $0.role == speakers[k].role }) {
                        accepted += 1
                    } else { incorrect += 1 }
                }
                XCTAssertEqual(repaired.speakers.first { $0.role == .lfe }?.channel, 3)
            default: incorrect += 5
            }
        }
        print("Position benchmark seed \(start): \(accepted)/\(count * 5) correct, \(declined) declined, \(incorrect) wrong, \(wrongRoom) unrelated matches, \(beyondBaseline) unusable baselines")
        XCTAssertEqual(incorrect + wrongRoom, 0)
        XCTAssertGreaterThanOrEqual(accepted * 10, 9 * count * 5)
    }

    func testDevelopmentRooms() throws { try benchmark(start: 512, count: 20) }

    func testFirstEvaluationRegression() throws { try benchmark(start: 825317, count: 20) }

    func testHeldOutRooms() throws { try benchmark(start: 178208377, count: 100) }

    func testUninformativeCaptureHasNoLocation() throws {
        let sample = try AcousticFixture(seed: 273).response(0, repeatScan: true, echoes: false)
        XCTAssertNil(sample.reflections)
        XCTAssertNotNil(try sample.timing().arrivalMS)
        let silence = [Float](repeating: 0, count: 2050)
        XCTAssertNil(ReflectionProfile.extract(silence, silence, lag: 0))
        XCTAssertNil(ReflectionProfile.extract([1], [1], lag: 0))
    }

    func testCoherentReflectionsSurviveDenseBackgroundButUnrelatedNoiseDoesNot() throws {
        var up = [Float](repeating: 0, count: 2200)
        var down = up
        up[0] = 1
        down[0] = 1
        // A low-level return in every interval and several stronger early
        // reflections. The two sweeps agree despite a small level difference.
        for i in 0..<120 {
            let frame = 42 + 16 * i
            up[frame] = i.isMultiple(of: 11) ? 0.084 : 0.032
            down[frame] = up[frame] * 0.97
        }
        let profile = try XCTUnwrap(ReflectionProfile.extract(up, down, lag: 0))
        XCTAssertTrue(profile.valid)
        // Now just a few coincident peaks in otherwise unrelated returns.
        // The disagreement between the sweeps exceeds the useful signal.
        for i in 0..<120 where !i.isMultiple(of: 11) {
            down[42 + 16 * i] = -0.032
        }
        XCTAssertNil(ReflectionProfile.extract(up, down, lag: 0))
    }

    func testMicRecoveryFollowsTheSameLabelAndRejectsAmbiguousInputs() throws {
        let room = room
        let first = try self.scan(.init(seed: 512), order: Array(0..<5), again: false, room: room)
        func pair(_ id: UInt32, _ uid: String, reversed: Bool = false) -> InputDevice {
            var map = SpeakerChannelMap.unassigned(2)
            map.left = reversed ? 1 : 0
            map.right = reversed ? 0 : 1
            return .init(id: id, name: "Identical name", uid: uid, channels: 2, rate: id == 1 ? 48000 : 44100,
                         speakerMap: map)
        }
        let original = pair(1, "saved")
        let changed = pair(7, "saved", reversed: true)
        let other = pair(1, "other")
        func scan(_ device: InputDevice, _ channel: Int) -> RoomScan {
            .init(timing: first.timing, microphone: RoomScan.identifier(device, channel: channel), profiles: first.profiles)
        }
        let reference = try XCTUnwrap(SpeakerReference(room: room, scan: scan(original, 1)))
        let selected = try XCTUnwrap(RoomMicrophone(original, channel: 1))
        let inputs = Inventory(inputs: [other, changed])
        let recovered = try XCTUnwrap(reference.originalMicrophone(in: inputs))
        XCTAssertEqual(recovered.input, changed)
        XCTAssertEqual(recovered.channel, 0)
        XCTAssertEqual(selected.resolved(in: inputs), recovered)
        XCTAssertEqual(reference.compare(room: room, scan: scan(changed, 0)), .matched)
        XCTAssertEqual(reference.compare(room: room, scan: scan(changed, 1)), .otherMicrophone)
        for inventory in [Inventory(inputs: [other]), Inventory(inputs: [changed, original]), Inventory()] {
            XCTAssertNil(reference.originalMicrophone(in: inventory))
            XCTAssertNil(selected.resolved(in: inventory))
        }
        let unlabelled = InputDevice(id: 7, name: "Identical name", uid: "saved", channels: 2, rate: 44100)
        XCTAssertNil(reference.originalMicrophone(in: .init(inputs: [unlabelled])))
        let raw = try XCTUnwrap(RoomMicrophone(unlabelled, channel: 1))
        XCTAssertNil(raw.resolved(in: .init(inputs: [changed])))
        XCTAssertEqual(raw.resolved(in: .init(inputs: [unlabelled])), raw)
        XCTAssertNil(RoomMicrophone(unlabelled, channel: 2))
    }

    func testNoIdentificationAcrossMicrophonesOrAmbiguousChannels() throws {
        let room = room
        let launch = try scan(.init(seed: 512), order: Array(0..<5), again: false, room: room)
        let reference = try XCTUnwrap(SpeakerReference(room: room, scan: launch))
        let moved = RoomScan(timing: launch.timing, microphone: RoomScan.identifier(mic, channel: 1), profiles: launch.profiles)
        XCTAssertEqual(reference.compare(room: room, scan: moved), .otherMicrophone)
        var smaller = room
        smaller.speakers.removeLast()
        XCTAssertEqual(reference.compare(room: smaller, scan: launch), .changedLayout)
        var profiles = launch.profiles
        profiles[.init(output.id, 0)] = profiles[.init(output.id, 1)]
        let copy = RoomScan(timing: launch.timing, microphone: launch.microphone, profiles: profiles)
        XCTAssertNil(SpeakerReference(room: room, scan: copy))
        XCTAssertEqual(reference.compare(room: room, scan: copy), .uncertain)
        profiles.removeValue(forKey: .init(output.id, 0))
        let silent = RoomScan(timing: launch.timing, microphone: launch.microphone, profiles: profiles)
        XCTAssertEqual(reference.compare(room: room, scan: silent), .uncertain)
        XCTAssertNil(SpeakerReference(room: room, scan: silent))
        let encoded = try JSONEncoder().encode(reference)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(mic.uid))
        XCTAssertLessThan(encoded.count, 1800)
        XCTAssertEqual(try JSONDecoder().decode(SpeakerReference.self, from: encoded), reference)
    }

    func testAllFiveSpeakerPermutationsWithSubHeldFixed() throws {
        var room = room
        let fixture = AcousticFixture(seed: 512)
        let original = try scan(fixture, order: Array(0..<5), again: false, room: room)
        let repeated = try scan(fixture, order: Array(0..<5), again: true, room: room)
        let reference = try XCTUnwrap(SpeakerReference(room: room, scan: original))
        room.useReference(reference)
        let speakers = room.speakers.filter { $0.role != .lfe }
        let source = FieldSource(id: room.source, name: "Music", kind: .system)
        var box = output
        box.settings.channelSends.sends = [.init(sourceChannel: 0, destinationChannel: 5, gainDecibels: -8, highPassHz: 115)]
        let signal = Equalizer([.init(.bell, 205, -5)])
        box.settings.channelControls.controls[1].equalizer = signal
        box.settings.channelControls.controls[2].gainDecibels = -5.5
        box.settings.channelControls.controls[3].gainDecibels = -7.5
        var saved = Field(sources: [source], outputs: [box])
        saved.connect(source.id, to: box.id)
        saved.paths[0].mapping = [.init(sourceChannel: 0, destinationChannel: 4)]
        saved = try room.applying(to: saved)
        var count = 0
        func verify(_ order: [Int]) throws {
            var profiles = [SpeakerAddress: ReflectionProfile]()
            for index in order.indices {
                profiles[speakers[order[index]].address] = repeated.profiles[speakers[index].address]
            }
            let scan = RoomScan(timing: repeated.timing, microphone: repeated.microphone, profiles: profiles)
            var corrected = saved
            let result = reference.compare(room: room, scan: scan)
            if case let .moved(repair) = result {
                XCTAssertFalse(repair.moves.contains { $0.role == .lfe || $0.from.channel == 3 || $0.to.channel == 3 })
                try repair.moveControls(in: &corrected)
                corrected = try repair.applying(to: room).applying(to: corrected)
            } else { XCTAssertEqual(result, .matched) }
            let channels = order.map { speakers[$0].channel }
            let settings = corrected.outputs[0].settings
            XCTAssertEqual(corrected.outputs[0].map, saved.outputs[0].map)
            XCTAssertEqual(corrected.room?.speakers.filter { $0.role != .lfe }.map(\.channel), channels)
            XCTAssertEqual(settings.channelSends.sends[0].sourceChannel, channels[0])
            XCTAssertEqual(settings.channelSends.sends[0].destinationChannel, channels[4])
            XCTAssertEqual(settings.channelControls.control(for: channels[1])?.equalizer, signal)
            XCTAssertEqual(settings.channelControls.control(for: channels[2])?.gainDecibels, -5.5)
            XCTAssertEqual(settings.channelControls.control(for: 3)?.gainDecibels, -7.5)
            XCTAssertEqual(corrected.paths[0].mapping?.first?.destinationChannel, channels[3])
            XCTAssertEqual(reference.compare(room: try XCTUnwrap(corrected.room), scan: scan), .matched)
            try corrected.validate()
            count += 1
        }
        func enumerate(_ given: [Int], _ remaining: [Int]) throws {
            if remaining.isEmpty { try verify(given); return }
            for index in remaining { try enumerate(given + [index], remaining.filter { $0 != index }) }
        }
        try enumerate([], Array(0..<5))
        XCTAssertEqual(count, 120)
    }
}
