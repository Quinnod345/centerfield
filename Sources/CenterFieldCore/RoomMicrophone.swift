import Foundation

/// Only a short digest is written to a room. A live channel can follow an
/// unambiguous device label across HAL reordering without storing the mic name.
public struct RoomMicrophone: Equatable, Sendable {
    public let input: InputDevice
    public let channel: Int

    public init?(_ input: InputDevice, channel: Int) {
        guard !input.uid.isEmpty, (0..<input.channels).contains(channel) else { return nil }
        self.input = input
        self.channel = channel
    }

    public func resolved(in inventory: Inventory) -> Self? {
        guard let current = inventory.input(withUID: input.uid) else { return nil }
        if input == current { return self }
        return Self.find(RoomScan.identifier(input, channel: channel), on: current)
    }

    static func find(_ digest: String, on input: InputDevice) -> Self? {
        guard (1...32).contains(input.channels) else { return nil }
        let matches = (0..<input.channels).filter { RoomScan.identifier(input, channel: $0) == digest }
        guard matches.count == 1 else { return nil }
        return Self(input, channel: matches[0])
    }
}

extension Inventory {
    public var measurementInputs: [InputDevice] {
        let groups = Dictionary(grouping: inputs, by: \.uid)
        return inputs.filter { !$0.uid.isEmpty && groups[$0.uid]?.count == 1 && (1...32).contains($0.channels) }
    }
}
