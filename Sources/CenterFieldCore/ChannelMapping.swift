import Foundation

public struct ChannelConnection: Codable, Hashable, Sendable {
    public let sourceChannel: Int
    public let destinationChannel: Int

    public init(sourceChannel: Int, destinationChannel: Int) {
        self.sourceChannel = sourceChannel
        self.destinationChannel = destinationChannel
    }
}

/// Channel-group mapping policy used by quick routing actions.
public enum ChannelAutoMapping {
    /// Produces raw channel connections in stable input order.
    /// The additive send adapter removes duplicate and identity connections.
    public static func sourceMappings(
        sourceChannels: [Int],
        destinationChannels: [Int]
    ) -> [ChannelConnection] {
        guard let source = sourceChannels.first,
              let firstDestination = destinationChannels.first else { return [] }

        let secondDestination = destinationChannels.count == 1
            ? firstDestination : destinationChannels[1]

        if sourceChannels.count == 1 {
            return [
                ChannelConnection(sourceChannel: source, destinationChannel: firstDestination),
                ChannelConnection(sourceChannel: source, destinationChannel: secondDestination)
            ]
        }

        if destinationChannels.count < 3 {
            return [
                ChannelConnection(sourceChannel: source, destinationChannel: firstDestination),
                ChannelConnection(sourceChannel: sourceChannels[1], destinationChannel: secondDestination)
            ]
        }

        return destinationChannels.compactMap { destination in
            guard sourceChannels.indices.contains(destination) else { return nil }
            return ChannelConnection(
                sourceChannel: sourceChannels[destination],
                destinationChannel: destination
            )
        }
    }
}

public enum ChannelRoutingError: Error, LocalizedError {
    case invalidChannel
    case capacityExceeded

    public var errorDescription: String? {
        switch self {
        case .invalidChannel:
            "This route does not fit the output device's channels."
        case .capacityExceeded:
            "There are not enough free route slots for this group. Existing routes were kept."
        }
    }
}

extension ChannelSendSet {
    /// Applies a channel mapping to CenterField's additive sends atomically.
    /// Existing routes retain their identity, gain, filter, and enabled state.
    /// Duplicate or identity connections must not double the original signal.
    public func adding(
        connections: [ChannelConnection],
        channelCount: Int,
        gainDecibels: Float = -18,
        highPassHz: Float = 0
    ) throws -> ChannelSendSet {
        var next = sends
        var existing = Set(sends.map {
            ChannelConnection(sourceChannel: $0.sourceChannel, destinationChannel: $0.destinationChannel)
        })

        for connection in connections {
            guard connection.sourceChannel >= 0,
                  connection.sourceChannel < channelCount,
                  connection.destinationChannel >= 0,
                  connection.destinationChannel < channelCount else {
                throw ChannelRoutingError.invalidChannel
            }
            guard connection.sourceChannel != connection.destinationChannel,
                  existing.insert(connection).inserted else { continue }
            guard next.count < Self.maxSendCount else {
                throw ChannelRoutingError.capacityExceeded
            }
            next.append(ChannelSend(
                sourceChannel: connection.sourceChannel,
                destinationChannel: connection.destinationChannel,
                gainDecibels: gainDecibels,
                highPassHz: highPassHz
            ))
        }
        return ChannelSendSet(sends: next)
    }
}
