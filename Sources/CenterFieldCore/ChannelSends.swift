import Foundation

public struct ChannelSend: Equatable, Identifiable, Sendable, Codable {
    public let id: UUID
    public var sourceChannel: Int
    public var destinationChannel: Int
    public var gainDecibels: Float
    public var isEnabled: Bool
    /// Optional high-pass (crossover) applied to this send's signal before it is
    /// mixed into the destination, in Hz. 0 = full range. Use it to keep deep
    /// bass out of a duplicated signal so an AVR's bass management does not
    /// re-extract (and double) that bass to the subwoofer.
    public var highPassHz: Float
    public var equalizer: Equalizer?

    public init(
        id: UUID = UUID(),
        sourceChannel: Int,
        destinationChannel: Int,
        gainDecibels: Float = -18,
        isEnabled: Bool = true,
        highPassHz: Float = 0
    ) {
        self.id = id
        self.sourceChannel = max(0, sourceChannel)
        self.destinationChannel = max(0, destinationChannel)
        self.gainDecibels = gainDecibels.clamped(to: ChannelSendSet.gainRange)
        self.isEnabled = isEnabled
        self.highPassHz = highPassHz.clamped(to: ChannelSendSet.highPassRange)
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceChannel, destinationChannel, gainDecibels, isEnabled, highPassHz, equalizer
    }

    // Custom decode so scenes saved before `highPassHz` existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        equalizer = try container.decodeIfPresent(Equalizer.self, forKey: .equalizer)
        id = try container.decode(UUID.self, forKey: .id)
        sourceChannel = max(0, try container.decode(Int.self, forKey: .sourceChannel))
        destinationChannel = max(0, try container.decode(Int.self, forKey: .destinationChannel))
        gainDecibels = (try container.decode(Float.self, forKey: .gainDecibels)).clamped(to: ChannelSendSet.gainRange)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        highPassHz = (try container.decodeIfPresent(Float.self, forKey: .highPassHz) ?? 0).clamped(to: ChannelSendSet.highPassRange)
    }

    public var linearGain: Float {
        guard isEnabled else { return 0 }
        guard sourceChannel != destinationChannel else { return 0 }
        guard gainDecibels > ChannelSendSet.gainRange.lowerBound else { return 0 }
        return Float(pow(10, Double(gainDecibels / 20)))
    }
}

public struct ChannelSendSet: Equatable, Sendable, Codable {
    public static let gainRange: ClosedRange<Float> = -60...12
    /// Crossover range for a send's high-pass, spanning common AVR crossover
    /// points (0 = full range, up to 250 Hz).
    public static let highPassRange: ClosedRange<Float> = 0...250
    public static let maxSendCount = 48

    public var sends: [ChannelSend]

    public init(sends: [ChannelSend] = []) {
        self.sends = Array(sends.prefix(Self.maxSendCount))
    }

    public func aligned(channelCount: Int) -> ChannelSendSet {
        let count = max(0, channelCount)
        guard count > 0 else { return ChannelSendSet() }

        return ChannelSendSet(
            sends: sends.filter { send in
                send.sourceChannel >= 0
                    && send.sourceChannel < count
                    && send.destinationChannel >= 0
                    && send.destinationChannel < count
                    && send.sourceChannel != send.destinationChannel
            }
        )
    }

    public mutating func append(_ send: ChannelSend, channelCount: Int) {
        var next = sends
        next.append(send)
        self = ChannelSendSet(sends: next).aligned(channelCount: channelCount)
    }

    public mutating func remove(id: UUID) {
        sends.removeAll { $0.id == id }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
