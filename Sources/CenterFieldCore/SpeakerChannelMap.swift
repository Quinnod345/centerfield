import CoreAudio
import Foundation

public enum SpeakerChannelRole: String, CaseIterable, Codable, Hashable, Sendable {
    case left
    case right
    case center
    case lfe
    case leftSurround
    case rightSurround
    case rearLeft, rearRight, heightLeft, heightRight, backHeightLeft, backHeightRight, wideLeft, wideRight

    var side: SpeakerChannelRole? {
        switch self {
        case .left, .leftSurround, .rearLeft, .heightLeft, .backHeightLeft, .wideLeft: .left
        case .right, .rightSurround, .rearRight, .heightRight, .backHeightRight, .wideRight: .right
        case .center, .lfe: nil
        }
    }

    public var displayName: String {
        switch self {
        case .left:
            "Left"
        case .right:
            "Right"
        case .center:
            "Center"
        case .lfe:
            "Subwoofer"
        case .leftSurround:
            "Left surround"
        case .rightSurround:
            "Right surround"
        case .rearLeft: "Left rear"
        case .rearRight: "Right rear"
        case .heightLeft: "Left height"
        case .heightRight: "Right height"
        case .backHeightLeft: "Left rear height"
        case .backHeightRight: "Right rear height"
        case .wideLeft: "Left wide"
        case .wideRight: "Right wide"
        }
    }

    public var shortName: String {
        switch self {
        case .left: "L"
        case .right: "R"
        case .center: "C"
        case .lfe: "LFE"
        case .leftSurround: "Ls"
        case .rightSurround: "Rs"
        case .rearLeft: "Lb"
        case .rearRight: "Rb"
        case .heightLeft: "Lh"
        case .heightRight: "Rh"
        case .backHeightLeft: "Lrh"
        case .backHeightRight: "Rrh"
        case .wideLeft: "Lw"
        case .wideRight: "Rw"
        }
    }
}

public struct SpeakerChannelMap: Equatable, Hashable, Sendable, Codable {
    public var left: Int?
    public var right: Int?
    public var center: Int?
    public var lfe: Int?
    public var leftSurround: Int?
    public var rightSurround: Int?
    public var channelCount: Int
    private var otherRoles: [String: Int]?

    public subscript(role: SpeakerChannelRole) -> Int? {
        get {
            switch role {
            case .left: left
            case .right: right
            case .center: center
            case .lfe: lfe
            case .leftSurround: leftSurround
            case .rightSurround: rightSurround
            default: otherRoles?[role.rawValue]
            }
        }
        set {
            switch role {
            case .left: left = newValue
            case .right: right = newValue
            case .center: center = newValue
            case .lfe: lfe = newValue
            case .leftSurround: leftSurround = newValue
            case .rightSurround: rightSurround = newValue
            default:
                if otherRoles == nil, newValue != nil { otherRoles = [:] }
                otherRoles?[role.rawValue] = newValue
                if otherRoles?.isEmpty == true { otherRoles = nil }
            }
        }
    }

    public static func unassigned(_ channels: Int) -> Self {
        .init(left: nil, right: nil, center: nil, lfe: nil,
              leftSurround: nil, rightSurround: nil, channelCount: channels)
    }

    public var roles: [SpeakerChannelRole] {
        SpeakerChannelRole.allCases.filter { self[$0] != nil }
    }

    public var isComplete: Bool {
        Set(roles.compactMap { self[$0] }) == Set(0..<max(0, channelCount)) && roles.count == channelCount
    }

    public init(
        left: Int? = 0,
        right: Int? = 1,
        center: Int? = 3,
        lfe: Int? = 2,
        leftSurround: Int? = 4,
        rightSurround: Int? = 5,
        channelCount: Int = 6
    ) {
        self.left = left
        self.right = right
        self.center = center
        self.lfe = lfe
        self.leftSurround = leftSurround
        self.rightSurround = rightSurround
        self.channelCount = channelCount
    }

    public var hasHardwareCenterChannel: Bool {
        center != nil
    }

    /// Built-in stereo devices sometimes publish only discrete or unknown labels.
    /// Keep explicit reversed pairs and fill the missing side of a stereo pair.
    public var resolvingUnlabelledChannels: Self {
        if roles.isEmpty {
            return .fallback(channelCount: channelCount)
        }
        guard channelCount == 2, roles.allSatisfy({ $0 == .left || $0 == .right }) else { return self }
        let l = left == 1 || right == 0 ? 1 : 0
        return .init(left: l, right: 1 - l, center: nil, lfe: nil, leftSurround: nil,
                     rightSurround: nil, channelCount: 2)
    }

    public func role(for channelIndex: Int) -> SpeakerChannelRole? {
        if let left, left == channelIndex { return .left }
        if let right, right == channelIndex { return .right }
        if let center, center == channelIndex { return .center }
        if let lfe, lfe == channelIndex { return .lfe }
        if let leftSurround, leftSurround == channelIndex { return .leftSurround }
        if let rightSurround, rightSurround == channelIndex { return .rightSurround }
        guard let otherRoles else { return nil }
        return SpeakerChannelRole.allCases.first { otherRoles[$0.rawValue] == channelIndex }
    }

    public func displayName(for channelIndex: Int) -> String {
        role(for: channelIndex)?.displayName ?? "Channel \(channelIndex + 1)"
    }

    public static func fallback(channelCount: Int) -> SpeakerChannelMap {
        if channelCount >= 6 {
            var map = SpeakerChannelMap(channelCount: channelCount)
            if channelCount >= 8 { map[.rearLeft] = 6; map[.rearRight] = 7 }
            return map
        }
        if channelCount >= 3 {
            return SpeakerChannelMap(
                left: 0,
                right: channelCount > 1 ? 1 : nil,
                center: 2,
                lfe: nil,
                leftSurround: channelCount > 3 ? 3 : nil,
                rightSurround: channelCount > 4 ? 4 : nil,
                channelCount: channelCount
            )
        }
        return SpeakerChannelMap(
            left: channelCount > 0 ? 0 : nil,
            right: channelCount > 1 ? 1 : nil,
            center: nil,
            lfe: nil,
            leftSurround: nil,
            rightSurround: nil,
            channelCount: channelCount
        )
    }
}
