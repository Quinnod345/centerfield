import CenterFieldDSP
import XCTest
@testable import CenterFieldCore

extension SweepModelTests {
    enum EchoScene: Int, CaseIterable {
        case short, bright, hall, diffuse, quiet
        case half, shifted, reversed, pureTone, twoNotes, distant

        var usable: Bool { rawValue <= Self.quiet.rawValue }
    }

    /// Noise, distance, tail density and overall level change per example.
    /// There are no measured audio files or room identifiers in the training set.
    func echoes(_ scene: EchoScene, seed: Int) throws -> (ProbeFeatures, Int) {
        let signal = Sweep.main
        var random = Noise(state: UInt64(seed))
        let lag = 512 + seed % 7_010
        let delay = scene == .shifted ? 2_317 : 0
        var source = signal.first + [Float](repeating: 0, count: signal.interval - signal.first.count + delay)
        let polarity: Float = scene == .half ? 0 : scene == .reversed ? -1 : 1
        source += signal.second.map { $0 * polarity }

        // Unit direct path followed by a diffuse tail with known total energy.
        let decay = 2_700 + 3_500 * abs(Double(random.roll()))
        let energy = [0.8, 1.4, 2.2, 3.5, 2.7][scene.usable ? scene.rawValue : seed % 5]
        let gain = energy * sqrt(6 / decay)
        var response = [Float](repeating: 0, count: 14_400)
        response[0] = 1
        for i in (68 + seed % 160)..<response.count {
            response[i] = Float(gain * exp(-Double(i) / decay)) * random.roll()
        }
        let pad = [Float](repeating: 0, count: response.count - 1)
        let input = pad + source + pad
        var sound = [Float](repeating: 0, count: response.count + source.count - 1)
        guard cf_correlate(input, Int32(input.count), Array(response.reversed()), Int32(response.count), &sound)
        else { throw FieldError("Couldn’t convolve the generated room.") }

        let peak: Float = scene == .distant ? 0.00001 : scene == .quiet ? 0.003 : 0.008 + 0.009 * abs(random.roll())
        let scale = peak / sound.lazy.map(abs).max()!
        var recording = [Float](repeating: 0, count: sound.count + lag)
        let frequency = 220.0 + Double(seed % 5_000)
        for i in recording.indices {
            var sample = 0.00015 * random.roll()
            if scene == .pureTone || scene == .twoNotes {
                let phase = 2 * Double.pi * frequency * Double(i) / 48_000
                sample += Float(0.03 * sin(phase))
                if scene == .twoNotes { sample += Float(0.02 * cos(phase * 1.38)) }
            } else if i >= lag {
                sample += sound[i - lag] * scale
            }
            recording[i] = sample
        }
        return (try SweepAnalyzer.analyze(recording, sweep: signal), lag)
    }

    func testUnseenReverberationAndContradictorySignals() throws {
        var hits = 0, acceptedBad = 0, worst = 0
        for seed in 41...52 {
            for scene in EchoScene.allCases {
                let (features, lag) = try echoes(scene, seed: seed * 3_151 + scene.rawValue * 241)
                let accepted = (try? features.timing()) != nil
                if scene.usable, accepted {
                    let error = abs(features.lag - lag)
                    if error <= 96 { hits += 1 }
                    worst = max(worst, error)
                } else if !scene.usable, accepted { acceptedBad += 1 }
                if scene.usable != accepted {
                    print("Echo mismatch", scene, seed, features.confidence(), features.features)
                }
            }
        }
        print("Reverberant hits \(hits)/60, worst accepted \(worst) frames, false positives \(acceptedBad)/72")
        XCTAssertGreaterThanOrEqual(hits, 57)
        XCTAssertLessThanOrEqual(worst, 96)
        XCTAssertEqual(acceptedBad, 0)
    }
}
