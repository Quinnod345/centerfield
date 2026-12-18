import Foundation

/// A listener-selected replacement, staged in Listening Room. Reconnecting
/// never pairs devices by display name or consumes an occupied output.
public struct OutputRecovery: Equatable, Sendable {
    public let output: UUID
    public let device: AudioDeviceSummary
    public let followsLabels: Bool
    private let savedUID: String
    private let map: SpeakerChannelMap
    private let mapping: SpeakerPermutation

    public init?(_ old: Destination, replacement: AudioDeviceSummary) {
        guard !old.isVirtual, !replacement.uid.isEmpty, old.uid != replacement.uid || old.channels != replacement.outputChannelCount,
              old.channels <= replacement.outputChannelCount, replacement.outputChannelCount <= 32 else { return nil }
        let next = replacement.speakerMap.resolvingUnlabelledChannels
        guard next.channelCount == replacement.outputChannelCount else { return nil }
        if old.labelled == true && replacement.labelled && old.map.isComplete && next.isComplete {
            guard let move = SpeakerPermutation(from: old.map, to: next, allowAdditional: true) else { return nil }
            mapping = move
            followsLabels = true
        } else {
            guard old.channels == replacement.outputChannelCount,
                  let move = SpeakerPermutation(indices: Array(0..<old.channels)) else { return nil }
            mapping = move
            followsLabels = false
        }
        output = old.id
        savedUID = old.uid
        map = old.map
        device = replacement
    }

    public func replacing(_ old: Destination) throws -> Destination {
        guard old.id == output, old.uid == savedUID, old.map == map else {
            throw FieldError("The original output changed. Reload the room.")
        }
        var next = old
        next.deviceUID = device.uid
        next.name = device.name
        next.map = device.speakerMap.resolvingUnlabelledChannels
        next.labelled = device.labelled
        next.settings = mapping.settings(old.settings)
        next.timings = mapping.timings(old.timings)
        return next
    }

    public func moveSpeakers(in room: inout ListeningRoom) {
        for i in room.speakers.indices where room.speakers[i].output == output {
            room.speakers[i].channel = mapping.speaker(room.speakers[i].channel)
        }
    }

    public func apply(to field: inout Field, inventory: Inventory) throws {
        guard let index = field.outputs.firstIndex(where: { $0.id == output }),
              inventory.device(for: field.outputs[index]) == nil, device.isCurrent(in: inventory.outputs),
              !field.outputs.contains(where: { $0.uid == device.uid && $0.id != output }) else {
            throw FieldError("A device changed before reconnection. Reload the room and choose the output again.")
        }
        field.outputs[index] = try replacing(field.outputs[index])
        field.movePathDestinations(output: output, by: mapping)
        if var room = field.room {
            moveSpeakers(in: &room)
            field.room = room
        }
    }
}
