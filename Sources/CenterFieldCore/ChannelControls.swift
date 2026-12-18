import Foundation

public struct ChannelControl: Equatable, Identifiable, Sendable, Codable {
    public private(set) var channelIndex: Int
    public var gainDecibels: Float
    public var isMuted: Bool
    public var isSoloed: Bool
    public var equalizer: Equalizer?

    public var id: Int { channelIndex }

    public init(
        channelIndex: Int,
        gainDecibels: Float = 0,
        isMuted: Bool = false,
        isSoloed: Bool = false
    ) {
        self.channelIndex = max(0, channelIndex)
        self.gainDecibels = gainDecibels.clamped(to: ChannelControlSet.gainRange)
        self.isMuted = isMuted
        self.isSoloed = isSoloed
    }

    func moved(to index: Int) -> Self {
        var result = self
        result.channelIndex = max(0, index)
        result.gainDecibels = gainDecibels.clamped(to: ChannelControlSet.gainRange)
        return result
    }

    public var linearGain: Float {
        guard !isMuted else { return 0 }
        guard gainDecibels > ChannelControlSet.gainRange.lowerBound else { return 0 }
        return Float(pow(10, Double(gainDecibels / 20)))
    }

    public var isNeutral: Bool {
        gainDecibels == 0 && !isMuted && !isSoloed && equalizer == nil
    }
}

public struct ChannelControlSet: Equatable, Sendable, Codable {
    public static let gainRange: ClosedRange<Float> = -60...12

    public var controls: [ChannelControl]

    public init(channelCount: Int = 0) {
        controls = (0..<max(0, channelCount)).map { ChannelControl(channelIndex: $0) }
    }

    public init(controls: [ChannelControl]) {
        self.controls = controls
            .map { $0.moved(to: $0.channelIndex) }
            .sorted { $0.channelIndex < $1.channelIndex }
    }

    public var hasSolo: Bool {
        controls.contains { $0.isSoloed }
    }

    public func control(for channelIndex: Int) -> ChannelControl? {
        controls.first { $0.channelIndex == channelIndex }
    }

    public func aligned(channelCount: Int) -> ChannelControlSet {
        let count = max(0, channelCount)
        guard count > 0 else { return ChannelControlSet() }

        var existing: [Int: ChannelControl] = [:]
        for control in controls {
            existing[control.channelIndex] = control
        }

        return ChannelControlSet(
            controls: (0..<count).map { existing[$0] ?? ChannelControl(channelIndex: $0) }
        )
    }

    public mutating func align(channelCount: Int) {
        self = aligned(channelCount: channelCount)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
