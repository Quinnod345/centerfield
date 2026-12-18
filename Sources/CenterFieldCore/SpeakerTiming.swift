import Foundation

public struct SpeakerTiming: Equatable, Codable, Sendable {
    public static let maximumMS: Double = 5_000
    public enum Basis: String, Codable, Sendable {
        case manual, device, microphone
    }
    public var delayMS: Double
    public var trimDB: Double
    public var basis: Basis
    public var arrivalMS: Double?
    public var levelDB: Double?
    public var confidence: Double?

    public init(delayMS: Double = 0, trimDB: Double = 0, basis: Basis = .manual, arrivalMS: Double? = nil,
                levelDB: Double? = nil, confidence: Double? = nil) {
        self.delayMS = delayMS
        self.trimDB = trimDB
        self.basis = basis
        self.arrivalMS = arrivalMS
        self.levelDB = levelDB
        self.confidence = confidence
    }

    var valid: Bool {
        (0...Self.maximumMS).contains(delayMS) && (-24...12).contains(trimDB) &&
        arrivalMS?.isFinite != false && levelDB?.isFinite != false && confidence.map { (0...1).contains($0) } != false
    }
    var frames: Int { Int((delayMS * 48).rounded()) }
    var linearGain: Float { Float(pow(10, trimDB / 20)) }
}

extension Destination {
    public func timing(_ channel: Int) -> SpeakerTiming {
        if let timings, timings.indices.contains(channel) { return timings[channel] }
        return .init()
    }

    public mutating func setTiming(_ timing: SpeakerTiming, at channel: Int) {
        guard (0..<channels).contains(channel), timing.valid else { return }
        if timings?.count != channels { timings = Array(repeating: .init(), count: channels) }
        timings?[channel] = timing
        if timings?.allSatisfy({ $0 == SpeakerTiming() }) == true { timings = nil }
    }
}

public struct SpeakerAddress: Hashable, Codable, Sendable {
    public let output: UUID
    public var channel: Int
    public init(_ output: UUID, _ channel: Int) {
        self.output = output
        self.channel = channel
    }
}

public struct TimingPlan: Equatable, Sendable {
    public let corrections: [SpeakerAddress: SpeakerTiming]
    public var maxDelay: Double { corrections.values.map(\.delayMS).max() ?? 0 }

    /// Never advance audio or boost a noisy reading. Delay earlier arrivals,
    /// attenuate to the quietest full-range channel, and leave LFE level alone.
    public init(arrivals: [SpeakerAddress: SpeakerTiming], subwoofers: Set<SpeakerAddress> = []) throws {
        guard !arrivals.isEmpty, arrivals.values.allSatisfy({ $0.arrivalMS?.isFinite == true && $0.valid }),
              let last = arrivals.values.compactMap(\.arrivalMS).max() else {
            throw FieldError("Measure each speaker before syncing the room.")
        }
        let target = arrivals.filter { !subwoofers.contains($0.key) }.compactMap(\.value.levelDB).min()
        var result = arrivals
        for (address, sample) in arrivals {
            var adjustment = sample
            adjustment.delayMS = ((last - sample.arrivalMS!) * 48).rounded() / 48
            guard adjustment.delayMS <= SpeakerTiming.maximumMS else {
                throw FieldError("The speakers are more than five seconds apart. Check the slowest device and measure again.")
            }
            if let level = sample.levelDB, let target, !subwoofers.contains(address) {
                adjustment.trimDB = max(-12, min(0, target - level))
            }
            result[address] = adjustment
        }
        corrections = result
    }

    public static func estimated(for room: ListeningRoom, in field: Field, inventory: Inventory) throws -> Self {
        var reports = [SpeakerAddress: SpeakerTiming]()
        for speaker in room.speakers {
            guard let output = field.output(speaker.output),
                  let device = inventory.device(for: output),
                  let ms = device.latencyMS, ms.isFinite, ms >= 0,
                  !device.isAirPlay || ms >= 100 else {
                throw FieldError("No reliable delay for \(field.name(speaker.output)). Use the microphone or set timing by hand.")
            }
            var timing = SpeakerTiming(basis: .device, arrivalMS: ms)
            timing.trimDB = output.timing(speaker.channel).trimDB
            reports[speaker.address] = timing
        }
        return try Self(arrivals: reports)
    }

    public func applying(to field: Field) throws -> Field {
        var next = field
        for (address, timing) in corrections {
            guard let i = next.outputs.firstIndex(where: { $0.id == address.output }),
                  (0..<next.outputs[i].channels).contains(address.channel) else {
                throw FieldError("The room changed during calibration. Check the speakers and try again.")
            }
            next.outputs[i].setTiming(timing, at: address.channel)
        }
        try next.validate()
        return next
    }
}
