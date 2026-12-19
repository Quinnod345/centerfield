import CenterFieldDSP
import Foundation

/// Two short, opposite sweeps give independent evidence for the same arrival.
/// The test signal peaks below −32 dBFS and fades in and out. A subwoofer
/// receives a longer, low-frequency pair in its working range. A speaker that
/// comes back too faint to trust can be swept again louder, up to `loudest`.
struct Sweep: Sendable {
    /// The most a sweep is raised above its usual level. It then peaks below −8 dBFS.
    static let loudest = 24.0
    let bass: Bool
    let boostDB: Double
    let first: [Float]
    let second: [Float]
    let interval: Int
    let wave: [Float]

    init(bass: Bool, boostDB: Double = 0) {
        self.bass = bass
        self.boostDB = max(0, min(Self.loudest, boostDB))
        let peak = 0.012 * pow(10, self.boostDB / 20)
        let frames = bass ? 24_000 : 8_640
        let gap = bass ? 7_200 : 4_800
        let low = bass ? 34.0 : 180.0
        let high = bass ? 155.0 : 8_400.0
        func chirp(_ from: Double, _ to: Double) -> [Float] {
            let slope = log(to / from) / Double(frames)
            return (0..<frames).map { i in
                let phase = 2 * Double.pi * from * expm1(Double(i) * slope) / (slope * 48_000)
                let edge = min(1, Double(min(i, frames - 1 - i)) / Double(frames / 12))
                return Float(peak * (1 - cos(.pi * edge)) * sin(phase))
            }
        }
        first = chirp(low, high)
        second = chirp(high, low)
        interval = frames + gap
        wave = first + [Float](repeating: 0, count: gap) + second
    }

    static let main = Sweep(bass: false)
    static let sub = Sweep(bass: true)

    /// How many times a faint speaker is swept again.
    static let repeats = 8
    /// A reading at this level is usually clear with one sweep pair.
    static let clearDB = -50.0

    /// How much louder to sweep a speaker that read `levelDB` at the usual
    /// level. A reading that was only noise reads at least as loud as the
    /// speaker under it, so this never raises a sweep more than it needs.
    static func boost(for levelDB: Double) -> Double {
        max(0, min(loudest, clearDB - levelDB))
    }
}

struct ProbeFeatures: Sendable {
    /// One place in a pair's matched filters where both sweeps agree.
    struct Arrival: Sendable, Equatable {
        let lag: Int
        let strength: Float
    }

    let lag: Int
    let levelDB: Double
    let features: [Double]
    let clipped: Bool
    let reflections: ReflectionProfile?
    /// The strongest arrivals this pair heard, strongest first. From another
    /// room a speaker arrives by several paths of similar strength, and noise
    /// decides which one a single pair calls the arrival.
    var arrivals: [Arrival] = []
    static let arrivalLimit = 6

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

/// A speaker in another room can be too faint for one sweep pair to prove.
/// It is swept several times instead, and each pair is timed on its own.
/// Noise lands somewhere new every time. A speaker lands in the same place.
/// The arrival is trusted when enough pairs hear one within the same two
/// milliseconds.
///
/// Through a doorway the sound comes by several paths a few milliseconds
/// apart, none much stronger than the rest, so each pair offers its
/// strongest few arrivals and not only its first choice. The arrival kept is
/// the one the pairs heard most strongly between them.
enum SweepConsensus {
    /// How far apart two readings of one arrival may be, in frames.
    static let tolerance = 96

    static func quorum(of rounds: Int) -> Int { max(4, rounds / 2) }

    /// `searched` is how many arrivals each pair could have chosen from.
    /// The reading carries no level. A speaker this faint is usually in
    /// another room, and the speakers beside the listener are not turned down
    /// to meet it.
    static func timing(_ rounds: [ProbeFeatures], searched: Int) throws -> SpeakerTiming {
        guard !rounds.contains(where: \.clipped) else {
            throw FieldError("The microphone clipped. Lower the speaker volume and measure again.")
        }
        // Every arrival every pair heard, each pair's strongest scaled to one.
        var votes = [(lag: Int, weight: Double, round: Int)]()
        var offered = 1
        for (round, reading) in rounds.enumerated() where reading.levelDB > -80 {
            let arrivals = reading.arrivals.isEmpty ? [.init(lag: reading.lag, strength: 1)] : reading.arrivals
            let top = Double(arrivals.map(\.strength).max() ?? 1)
            offered = max(offered, arrivals.count)
            for arrival in arrivals where top > 0 {
                votes.append((arrival.lag, Double(arrival.strength) / top, round))
            }
        }
        votes.sort { $0.lag < $1.lag }
        // The window of one tolerance that the most pairs hear, counting each
        // pair once. Between windows heard by as many, the stronger wins.
        var best = (pairs: 0, weight: 0.0, lags: [Int]())
        for start in votes.indices {
            var heard = [Int: (lag: Int, weight: Double)]()
            for vote in votes[start...] {
                guard vote.lag - votes[start].lag <= tolerance else { break }
                if vote.weight > (heard[vote.round]?.weight ?? 0) { heard[vote.round] = (vote.lag, vote.weight) }
            }
            let weight = heard.values.reduce(0) { $0 + $1.weight }
            if heard.count > best.pairs || (heard.count == best.pairs && weight > best.weight) {
                best = (heard.count, weight, heard.values.map(\.lag).sorted())
            }
        }
        guard best.pairs >= quorum(of: rounds.count) else {
            throw FieldError("The sweeps didn’t agree. Check the channel, turn the speaker up or quiet the room, and try again.")
        }
        // Odds that this many unrelated pairs offer an arrival this close together.
        let near = min(1, Double(offered * (tolerance + 1)) / Double(max(1, searched)))
        var ways = 1.0
        for i in 1 ..< best.pairs { ways *= Double(rounds.count - i) / Double(i) }
        let chance = min(1, Double(rounds.count) * ways * pow(near, Double(best.pairs - 1)))
        return SpeakerTiming(basis: .microphone, arrivalMS: Double(best.lags[best.lags.count / 2]) / 48,
                             confidence: min(0.99, 1 - chance))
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
        // The strongest places both sweeps agree, at least a millisecond apart.
        var summits = [ProbeFeatures.Arrival]()
        if n > 2 {
            for i in 1 ..< n - 1 where values[i] >= 0.4 * best && values[i] > values[i - 1] && values[i] >= values[i + 1] {
                summits.append(.init(lag: i, strength: values[i]))
            }
        }
        summits.sort { $0.strength > $1.strength }
        var arrivals = [ProbeFeatures.Arrival]()
        for summit in summits where arrivals.count < ProbeFeatures.arrivalLimit {
            if !arrivals.contains(where: { abs($0.lag - summit.lag) < 48 }) { arrivals.append(summit) }
        }
        // The arrival this pair chose is always one it offers.
        if !arrivals.contains(where: { abs($0.lag - lag) < 48 }) {
            if arrivals.count == ProbeFeatures.arrivalLimit { arrivals.removeLast() }
            arrivals.append(.init(lag: lag, strength: values[lag]))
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
                             reflections: sweep.bass ? nil : ReflectionProfile.extract(a, b, lag: lag),
                             arrivals: arrivals)
    }
}
