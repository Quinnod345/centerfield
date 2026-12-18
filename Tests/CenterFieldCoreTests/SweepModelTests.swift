import XCTest
@testable import CenterFieldCore

final class SweepModelTests: XCTestCase {
    enum Scene: Int, CaseIterable {
        case clear, inverted, noise, wall, filtered, fading, silence, conversation, music, oneSweep, disagree, distant
        var usable: Bool { rawValue <= Self.fading.rawValue }
    }

    struct Noise {
        var state: UInt64
        mutating func roll() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: state >> 32)) / 2147483648
        }
    }

    func example(_ scene: Scene, bass: Bool, seed: Int, long: Bool = false) throws -> (ProbeFeatures, Int) {
        let signal = bass ? Sweep.sub : .main
        let lag = long ? 100_003 + seed % 11_000 : 880 + seed % 8_290
        var random = Noise(state: UInt64(seed))
        var recording = [Float](repeating: 0, count: signal.wave.count + lag + 9_015)
        let gain: Float = scene == .distant ? 0.0001 : (scene == .inverted ? -1 : 1) * (0.13 + 0.72 * abs(random.roll()))
        let level: Float = scene == .noise ? 0.018 : scene == .conversation ? 0.06 : 0.0002
        for i in recording.indices {
            recording[i] = scene == .silence ? 0 : random.roll() * level
            if scene == .music {
                let f = Double(i) / 48000
                recording[i] += Float(0.02 * sin(2 * .pi * f * 93) + 0.01 * sin(2 * .pi * f * 590))
            }
        }
        if ![.silence, .conversation, .music].contains(scene) {
            var last: Float = 0
            let reflection = 520 + seed % 890
            for i in signal.wave.indices {
                let second = i >= signal.interval
                if second && scene == .oneSweep { continue }
                let shift = scene == .disagree && second ? 4231 : 0
                var value = signal.wave[i] * gain
                if scene == .filtered { last += (value - last) * 0.5; value = last }
                if scene == .fading && second { value *= 0.60 }
                recording[i + lag + shift] += value
                if scene == .wall {
                    recording[i + lag + reflection] += (bass ? 0.22 : 1.35) * value
                    recording[i + lag + reflection + 503] -= value * 0.18
                }
            }
        }
        return (try SweepAnalyzer.analyze(recording, sweep: signal), lag)
    }

    /// Fit only on these seeds. This is independent of the acceptance check.
    /// Run with CENTERFIELD_REFIT=1 to print the replacement parameters.
    func testTrainingCorpus() throws {
        guard ProcessInfo.processInfo.environment["CENTERFIELD_REFIT"] == "1" else {
            XCTAssertEqual(ProbeFeatures.weights.count, 7)
            XCTAssertTrue(ProbeFeatures.weights.contains(where: { $0 != 0 }))
            return
        }
        var samples = [(ProbeFeatures, Double)]()
        for seed in 1...6 {
            for bass in [true, false] {
                for scene in Scene.allCases {
                    let (features, _) = try example(scene, bass: bass, seed: seed * 801 + scene.rawValue * 147)
                    samples.append((features, scene.usable && features.levelDB > -80 ? 1 : 0))
                }
            }
        }
        var weights = [Double](repeating: 0, count: ProbeFeatures.weights.count)
        func fit(_ indices: Range<Int>) {
            for _ in 0..<2400 {
                var gradient = [Double](repeating: 0, count: weights.count)
                for (item, label) in samples {
                    let residual = label - item.confidence(weights: weights)
                    for j in indices { gradient[j] += residual * item.features[j] }
                }
                for j in indices {
                    weights[j] += 1.6 * (gradient[j] / Double(samples.count) - (j == 0 ? 0 : weights[j] * 0.00015))
                }
            }
        }
        // Fit direct-sound confidence first, then learn how much repeatable
        // echo detail adds. Without that evidence the existing response, in
        // particular the entire bass pass, is left intact.
        fit(0..<6)
        for seed in 1...10 {
            for room in EchoScene.allCases {
                let (features, _) = try echoes(room, seed: seed * 1399 + room.rawValue * 479)
                samples.append((features, room.usable ? 1 : 0))
            }
        }
        fit(6..<7)
        let errors = samples.filter { ($0.0.confidence(weights: weights) >= 0.8) != ($0.1 == 1) }.count
        XCTAssertEqual(errors, 0)
        for (fitted, installed) in zip(weights, ProbeFeatures.weights) {
            XCTAssertEqual(fitted, installed, accuracy: 0.001)
        }
        print("Training samples \(samples.count), mismatches \(errors), weights \(weights)")
        for (features, label) in samples where (features.confidence(weights: weights) >= 0.8) != (label == 1) {
            print("Train miss",label,features.features,features.confidence(weights: weights))
        }
    }

    func testHeldOutSweepIdentificationAndRejection() throws {
        var usable = 0, hits = 0, rejected = 0, invalid = 0, worst = 0
        for seed in 81..<89 {
            for bass in [true, false] {
                for scene in Scene.allCases {
                    let (features, expected) = try example(scene, bass: bass, seed: seed * 1079 + scene.rawValue * 31,
                                                           long: seed == 85)
                    let prediction = try? features.timing()
                    if scene.usable {
                        usable += 1
                        let error = abs(features.lag - expected)
                        if prediction != nil && error <= 96 {
                            hits += 1
                            worst = max(worst, error)
                        } else { print("Miss", scene, bass, seed, error, features.confidence(), features.levelDB) }
                    } else {
                        invalid += 1
                        if prediction == nil { rejected += 1 }
                        else { print("False positive", scene, bass, seed, features.confidence()) }
                    }
                }
            }
        }
        print("Held-out sweeps within 2 ms \(hits)/\(usable), rejected \(rejected)/\(invalid), worst accepted \(worst) frames")
        XCTAssertGreaterThanOrEqual(Double(hits)/Double(usable), 0.95)
        XCTAssertEqual(invalid, rejected)
    }

    func testUnsafeAndTruncatedSamplesAreRejected() throws {
        let signal = Sweep.main
        var data = signal.wave + [Float](repeating: 0, count: 12_000)
        data[100] = -1
        XCTAssertThrowsError(try SweepAnalyzer.analyze(data, sweep: signal).timing())
        data[100] = .nan
        XCTAssertThrowsError(try SweepAnalyzer.analyze(data, sweep: signal))
        XCTAssertThrowsError(try SweepAnalyzer.analyze([0], sweep: signal))
    }
}
