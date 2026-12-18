import CenterFieldDSP
import Foundation

/// Two short, opposite sweeps give independent evidence for the same arrival.
/// The test signal peaks below −32 dBFS and fades in and out. A subwoofer
/// receives a longer, low-frequency pair in its working range.
struct Sweep: Sendable {
    let bass: Bool
    let first: [Float]
    let second: [Float]
    let interval: Int
    let wave: [Float]

    init(bass: Bool) {
        self.bass = bass
        let frames = bass ? 24_000 : 8_640
        let gap = bass ? 7_200 : 4_800
        let low = bass ? 34.0 : 180.0
        let high = bass ? 155.0 : 8_400.0
        func chirp(_ from: Double, _ to: Double) -> [Float] {
            let slope = log(to / from) / Double(frames)
            return (0..<frames).map { i in
                let phase = 2 * Double.pi * from * expm1(Double(i) * slope) / (slope * 48_000)
                let edge = min(1, Double(min(i, frames - 1 - i)) / Double(frames / 12))
                return Float(0.012 * (1 - cos(.pi * edge)) * sin(phase))
            }
        }
        first = chirp(low, high)
        second = chirp(high, low)
        interval = frames + gap
        wave = first + [Float](repeating: 0, count: gap) + second
    }

    static let main = Sweep(bass: false)
    static let sub = Sweep(bass: true)
}

struct ProbeFeatures: Sendable {
    let lag: Int
    let levelDB: Double
    let features: [Double]
    let clipped: Bool
    let reflections: ReflectionProfile?

    // Logistic classifier fitted to labelled two-sweep returns. To refit and
    // inspect held-out errors use SweepModelTests. Coefficients are frozen so
    // an installation never learns from a failed microphone measurement.
    static let weights: [Double] = [-6.65573517367408, 7.419452331183144, 7.36976626049637,
                                    0.5133910052101205, 3.5292130939661157, 0.5211543194506976, 3.27812953999973]
    func confidence(weights: [Double] = Self.weights) -> Double {
        let z = zip(features, weights).reduce(0) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-z))
    }

    func timing() throws -> SpeakerTiming {
        guard !clipped else { throw FieldError("The microphone clipped. Lower the speaker volume and measure again.") }
        let score = confidence()
        guard levelDB > -80, score >= 0.8 else {
            throw FieldError("The two sweeps didn’t agree. Check the channel, quiet the room and try again.")
        }
        return SpeakerTiming(basis: .microphone, arrivalMS: Double(lag) / 48, levelDB: levelDB, confidence: score)
    }
}

enum SweepAnalyzer {
    /// In a reverberant space the direct peak may contain only a small fraction
    /// of the energy. Compare the signed detail *after* that peak in the two
    /// matched filters. Differencing reduces the broad bass lobe. A noise
    /// burst on one sweep cannot supply the same sequence of wall returns.
    static func echoAgreement(_ up: [Float], _ down: [Float], lag: Int) -> Double {
        let frames = ReflectionProfile.window(after: lag)
        guard lag >= 0, frames.upperBound < min(up.count, down.count) else { return 0 }
        var aa = 0.0, ab = 0.0, bb = 0.0
        for i in frames {
            let a = Double(up[i + 1] - up[i - 1])
            let b = Double(down[i + 1] - down[i - 1])
            aa += a * a
            ab += a * b
            bb += b * b
        }
        return max(0, min(1, ab / sqrt(max(1e-18, aa * bb))))
    }

    static func analyze(_ audio: [Float], sweep: Sweep) throws -> ProbeFeatures {
        let n = audio.count - sweep.wave.count + 1
        let length = sweep.first.count
        guard n > 0, audio.count <= 8 * 48000 else { throw FieldError("Incomplete microphone capture.") }
        func correlate(_ reference: [Float], offset: Int) throws -> [Float] {
            var result = [Float](repeating: 0, count: n)
            let ok = audio.withUnsafeBufferPointer { samples in
                cf_correlate(samples.baseAddress! + offset, Int32(n + length - 1), reference, Int32(length), &result)
            }
            guard ok else { throw FieldError("Couldn’t measure speaker timing.") }
            return result
        }
        let a = try correlate(sweep.first, offset: 0)
        let b = try correlate(sweep.second, offset: sweep.interval)
        // Use the weaker signed peak. An incidental sound on one pass or a
        // reversed response on the other can't declare a strong match.
        var best: Float = 0, lag = 0
        var floor: Double = 0
        var values = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let value = a[i] * b[i] > 0 ? min(abs(a[i]), abs(b[i])) : 0
            values[i] = value
            floor += Double(value) * Double(value)
            if value > best { best = value; lag = i }
        }
        // Prefer an earlier direct arrival over a louder wall reflection.
        // A bass sweep has a broad central lobe, so use its paired maximum.
        if !sweep.bass, lag > 24 {
            let start = max(1, lag - 2_400)
            for i in start..<(lag - 18) where values[i] > 0.50 * best &&
                values[i] > values[i - 1] && values[i] >= values[i + 1] {
                lag = i
                break
            }
        }
        var peak: Float = 0
        for sample in audio {
            guard sample.isFinite else { throw FieldError("The microphone delivered invalid audio.") }
            peak = max(peak, abs(sample))
        }
        func power(_ samples: [Float], from: Int = 0) -> Double {
            var value = 0.0
            for i in from..<(from + length) { value += Double(samples[i]) * Double(samples[i]) }
            return max(1e-16, value)
        }
        let referenceA = power(sweep.first), referenceB = power(sweep.second)
        let strengthA = Double(abs(a[lag])), strengthB = Double(abs(b[lag]))
        let qa = min(1, strengthA / sqrt(referenceA * power(audio, from: lag)))
        let qb = min(1, strengthB / sqrt(referenceB * power(audio, from: lag + sweep.interval)))
        let repeatability = min(strengthA, strengthB) / max(1e-12, max(strengthA, strengthB))
        let contrast = Double(values[lag]) / max(1e-12, sqrt(floor / Double(n)))
        let level = 20 * log10(max(1e-10, (strengthA / sqrt(referenceA) + strengthB / sqrt(referenceB)) /
                                      (2 * sqrt(Double(length)))))
        let features = [1.0, min(qa, qb), (qa + qb) * 0.5, repeatability, min(1, contrast/24), sweep.bass ? 1 : 0,
                        sweep.bass ? 0 : echoAgreement(a, b, lag: lag)]
        return ProbeFeatures(lag: lag, levelDB: level, features: features, clipped: peak >= 0.995,
                             reflections: sweep.bass ? nil : ReflectionProfile.extract(a, b, lag: lag))
    }
}
