// Offline listening-room check using real impulse responses. See docs/room-checks.md.
// The BBC and RWTH responses are separate test inputs. No audio device is opened.
import Accelerate
import CryptoKit
import Foundation

private struct Response {
    let bytes: Data

    init(_ folder: URL, _ code: String, _ expected: String) throws {
        let url = folder.appendingPathComponent("BBCRD_LR_\(code)_SSR.wav")
        bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard hash == expected else { throw FieldError("Unexpected recording for \(code).") }
    }

    // The pinned 48 kHz float files share a 58-byte WAVE header with
    // a fact chunk. Each sample interleaves 360 left and right ear pairs.
    // Only the even angles are measured. Odd angles are interpolated.
    func sound(angle: Int, ear: Int) -> [Float] {
        let count = 16_384
        let column = 2 * (angle % 360) + ear
        let impulse = bytes.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            (0..<count).map { p.loadUnaligned(fromByteOffset: 58 + 4 * ($0 * 720 + column), as: Float.self) }
        }
        return Self.convolve(impulse)
    }

    static func convolve(_ impulse: [Float]) -> [Float] {
        let count = impulse.count
        let zero = [Float](repeating: 0, count: count - 1)
        let wave = Sweep.main.wave
        let padded = zero + wave + zero
        var out = [Float](repeating: 0, count: wave.count + count - 1)
        let n = vDSP_Length(out.count)
        impulse.withUnsafeBufferPointer { h in
            vDSP_conv(padded, 1, h.baseAddress! + count - 1, -1, &out, 1, n, vDSP_Length(count))
        }
        return out
    }
}

private struct Noise {
    var state: UInt64
    mutating func roll() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float(state >> 40) / 8_388_608 - 1
    }
}

private struct Results {
    var correct = 0
    var declined = 0
    var wrong = 0
    var unusable = 0
    var rejectedTiming = 0
    var missingPattern = 0
    var usableTiming = 0
    var timingMiss = 0

    mutating func analyze(_ sounds: [[Float]], order: [Int], microphone: String, room: ListeningRoom,
                          seed: Int) throws -> (RoomScan?, [Int?]) {
        var profiles = [SpeakerAddress: ReflectionProfile]()
        var readings = [SpeakerAddress: SpeakerTiming]()
        var acoustic = [Int?]()
        for i in sounds.indices {
            var noise = Noise(state: UInt64(10_007 * seed + 401 * i))
            let lag = 512 + Int(8200 * abs(noise.roll()))
            let gain = 0.24 + 0.5 * abs(noise.roll())
            let sound = sounds[i]
            var audio = [Float](repeating: 0, count: lag + sound.count)
            for frame in audio.indices {
                audio[frame] = (frame >= lag ? sound[frame - lag] * gain : 0) + noise.roll() * 0.00017
            }
            let result = try SweepAnalyzer.analyze(audio, sweep: .main)
            let address = room.speakers[order[i]].address
            if let reading = try? result.timing() {
                readings[address] = reading
                profiles[address] = result.reflections
                if result.reflections == nil { missingPattern += 1 }
                acoustic.append(result.lag - lag)
                usableTiming += 1
            } else {
                acoustic.append(nil)
                rejectedTiming += 1
            }
        }
        guard readings.count == sounds.count else { return (nil, acoustic) }
        let scan = try RoomScan(timing: .init(arrivals: readings), microphone: microphone, profiles: profiles)
        return (scan, acoustic)
    }

    mutating func compare(_ scan: RoomScan?, with reference: SpeakerReference?, room: ListeningRoom,
                          expecting order: [Int]) throws {
        guard let reference else { unusable += 1; return }
        guard let scan else { declined += 1; return }
        switch reference.compare(room: room, scan: scan) {
        case .uncertain: declined += 1
        case .matched: if room.speakers.map(\.channel) == order { correct += 1 } else { wrong += 1 }
        case .moved(let proposal):
            if try proposal.applying(to: room).speakers.map(\.channel) == order { correct += 1 }
            else { wrong += 1 }
        default: wrong += 1
        }
    }
}

@main private enum MeasuredRoomCheck {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--air" {
            try aachen(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--height" {
            let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            print("Independent height array with overhead center")
            let success = try measure([
                Response(folder, "U+030", "bac4604645b4d0315765700568fabfb2df4344e64c8b8de9f1d849fc3b8ad45f"),
                Response(folder, "U-030", "87256943955cec8f5774e7b87f1485c10d69fe9462f0289a7aeeb3eca2ec5b91"),
                Response(folder, "T+000", "2c8e4918b9e677f10d02e4e586d439303ef09f91388502c90145dc1923ed1245"),
                Response(folder, "U+110", "f0f0d4f00a4bccecb91074bd3bb83b5091472e62ca8cd174e5eacf4592fb23bf"),
                Response(folder, "U-110", "e44aed5dbf1cc04e6d5cc76be22dc529b718782a08020d79878314a380b50fee")
            ], initial: 22, firstSeed: 718_253)
            guard success else { throw FieldError("Review height array results.") }
            return
        }
        guard CommandLine.arguments.count == 2 else { throw FieldError("Pass the directory with the BBC SSR files.") }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        print("Five full-range positions at ear height")
        let primary = try measure([
            Response(folder, "M+030", "f7cd68a8c78a2f1c27ec7924abe9b7333087bbd4b6b56534339027c30ddb9a13"),
            Response(folder, "M-030", "97170f23f9728124edde1dd2e50ef05843add64dc726fd55ffa094593a80a53b"),
            Response(folder, "M+000", "255c39572f9016202b6f53338189865dfd2636ffc3a9218afed46d5ec71a5060"),
            Response(folder, "M+110", "b241ef1c948d05a2293e4431c0049b5bc8b7a3976a2af44b03032993a7e7f762"),
            Response(folder, "M-110", "fe586cdd3a4e6b81769ecec03d6e993d16290d614ad0d0ebe081666c0c6fc256")
        ], initial: 0, firstSeed: 10_000)
        print("Separate array with a raised center")
        let second = try measure([
            Response(folder, "M+045", "58285c3108de8f9dc01c0157d814c9a0c79f0e01617cb434b8ae4560b45a9934"),
            Response(folder, "M-045", "0107f5bdf9837bcf060dd5ac871497b5e5cb285dfc3a359fd43b382b6bd887b4"),
            Response(folder, "U+000", "ed1a905d379199bb755e63aca658bb2a741db37af39fb561a9b225167fadc872"),
            Response(folder, "M+135", "072ddc9f5d9d0ba409791523a81991954ed2dab5d1c3632295e834e78bab7876"),
            Response(folder, "M-135", "56c828a97f2679c73a9dfcca9ef2e2fd7f0993534e0ecac30f4fb0b4c207387f")
        ], initial: 14, firstSeed: 318_341)
        guard primary && second else { throw FieldError("Review measured-room results.") }
    }

    static func aachen(_ folder: URL) throws {
        struct Trial {
            var space: String
            var sounds: [[Float]]
        }
        let lines = try String(contentsOf: folder.appendingPathComponent("trials.txt"), encoding: .utf8)
        var cache = [Int: [Float]]()
        let trials = try lines.split(separator: "\n").map { row in
            let fields = row.split(separator: " ")
            guard fields.count == 4 else { throw FieldError("Invalid AIR case.") }
            let sounds = try fields.dropFirst().map { index -> [Float] in
                guard let i = Int(index) else { throw FieldError("Invalid AIR index.") }
                if let sound = cache[i] { return sound }
                let data = try Data(contentsOf: folder.appendingPathComponent("\(i).f32"))
                let signal = Response.convolve(data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
                // Normalize unrelated recording gains before varying each playback level.
                guard let peak = signal.lazy.map(abs).max(), peak > 0 else { throw FieldError("Silent AIR response.") }
                let sound = signal.map { ($0 / peak) * 0.02 }
                cache[i] = sound
                return sound
            }
            return Trial(space: String(fields[0]), sounds: sounds)
        }
        guard trials.count == 72, cache.count == 160 else { throw FieldError("Incomplete AIR cases.") }

        let out = UUID()
        let room = ListeningRoom(layout: .threeZero, source: UUID(), speakers:
            RoomLayout.threeZero.roles.enumerated().map { RoomSpeaker($1, out, $0) })
        let mic = RoomScan.identifier(InputDevice(id: 1, name: "AIR", uid: "air", channels: 1, rate: 48_000), channel: 0)
        var first = Results(), total = Results(), copy = Results(), other = Results()
        var perRoom = [String: (correct: Int, total: Int)]()
        let order = [0, 1, 2], swap = [1, 2, 0]
        for (i, trial) in trials.enumerated() {
            let seed = 450_000 + i * 10
            let (initial, times) = try first.analyze(trial.sounds, order: order, microphone: mic, room: room, seed: seed)
            let reference = initial.flatMap { SpeakerReference(room: room, scan: $0) }
            let (again, repeated) = try total.analyze(trial.sounds, order: swap, microphone: mic, room: room, seed: seed + 1)
            let prior = total.correct
            try total.compare(again, with: reference, room: room, expecting: swap)
            perRoom[trial.space, default: (0, 0)].correct += total.correct - prior
            perRoom[trial.space]!.total += 1
            for (a, b) in zip(times, repeated) {
                guard let a, let b, abs(a - b) <= 96 else { total.timingMiss += 1; continue }
            }
            var duplicate = trial.sounds
            duplicate[0] = duplicate[1]
            let (bad, _) = try copy.analyze(duplicate, order: order, microphone: mic, room: room, seed: seed + 2)
            try copy.compare(bad, with: reference, room: room, expecting: [])
            var j = (i + trials.count / 2) % trials.count
            while trials[j].space == trial.space { j = (j + 1) % trials.count }
            let (different, _) = try other.analyze(trials[j].sounds, order: order, microphone: mic, room: room, seed: seed + 3)
            try other.compare(different, with: reference, room: room, expecting: [])
        }
        for (space, count) in perRoom.sorted(by: { $0.key < $1.key }) {
            print("AIR \(space) · \(count.correct)/\(count.total) correct")
        }
        print("AIR rotations · \(total.correct)/72 correct, \(total.wrong) wrong, \(total.declined) declined, \(total.unusable) no baseline")
        print("Timing repeats within 2 ms · \(216 - total.timingMiss)/216")
        print("Bad proposals accepted · duplicate \(copy.wrong), other room \(other.wrong), \(copy.unusable) without baseline")
        guard total.correct >= 65, total.wrong + copy.wrong + other.wrong == 0, total.timingMiss <= 10 else {
            throw FieldError("Review Aachen room results.")
        }
    }

    static func measure(_ responses: [Response], initial: Int, firstSeed: Int) throws -> Bool {
        let out = UUID()
        let room = ListeningRoom(layout: .fiveZero, source: UUID(), speakers:
            RoomLayout.fiveZero.roles.enumerated().map { RoomSpeaker($1, out, $0) })
        let natural = Array(0..<5)
        let swap = [1,0,2,4,3]
        let offsets = [0, 2, 4, 10, 90]
        let input = InputDevice(id: 1, name: "BBC", uid: "bbc-ku100", channels: 2, rate: 48_000)
        var results = Dictionary(uniqueKeysWithValues: offsets.map { ($0, Results()) })
        var baseline = Results(), copy = Results()
        for ear in 0..<2 {
            let mic = RoomScan.identifier(input, channel: ear)
            for angle in stride(from: initial, to: 360, by: 30) {
                let seed = firstSeed + 5_000 * ear + 10 * angle
                let sounds = responses.map { $0.sound(angle: angle, ear: ear) }
                let (first, acoustic) = try baseline.analyze(sounds, order: natural, microphone: mic, room: room, seed: seed)
                let reference = first.flatMap { SpeakerReference(room: room, scan: $0) }
                for (index, offset) in offsets.enumerated() {
                    let current = offset == 0 ? sounds : responses.map { $0.sound(angle: angle + offset, ear: ear) }
                    let (scan, timing) = try results[offset]!.analyze(current, order: swap, microphone: mic, room: room,
                                                                    seed: seed + index + 1)
                    try results[offset]!.compare(scan, with: reference, room: room, expecting: swap)
                    for (a, b) in zip(acoustic, timing) {
                        if let a, let b, abs(a - b) > 96 { results[offset]!.timingMiss += 1 }
                    }
                }
                var duplicate = sounds
                duplicate[0] = sounds[1]
                let (bad, _) = try copy.analyze(duplicate, order: natural, microphone: mic, room: room, seed: seed + 6)
                try copy.compare(bad, with: reference, room: room, expecting: [])
            }
        }
        print("Baseline timing: \(baseline.usableTiming)/120, missing profiles: \(baseline.missingPattern)")
        for offset in offsets {
            let r = results[offset]!
            print("\(offset) degrees · \(r.correct)/24 complete maps, \(r.wrong) wrong, \(r.declined) declined, \(r.unusable) no baseline. Timing \(r.usableTiming)/120, \(r.timingMiss) differences over 2 ms, \(r.missingPattern) missing profiles.")
        }
        print("Duplicate speaker challenge: \(copy.wrong) accepted, \(copy.declined) declined, \(copy.unusable) no baseline.")
        return results.values.allSatisfy { $0.wrong == 0 } && copy.wrong == 0 &&
            results[0]!.correct >= 22 && results[0]!.timingMiss == 0 && results[2]!.correct >= 20
    }
}
