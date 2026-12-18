import Foundation

/// The editor always carries stable graph identities. A channel editor also
/// records its hardware role so a reconnect can't edit a different speaker.
public enum EQTarget: Hashable, Identifiable, Sendable {
    case source(UUID)
    case inputChannel(UUID, Int, SpeakerChannelRole?)
    case path(UUID)
    case output(UUID)
    case send(UUID, UUID)
    case speaker(UUID, Int, SpeakerChannelRole?)

    public var id: Self { self }
    public var endpoint: UUID {
        switch self {
        case .source(let id), .inputChannel(let id, _, _), .path(let id), .output(let id), .send(let id, _), .speaker(let id, _, _): id
        }
    }

    public static func channel(_ source: FieldSource, _ index: Int) -> EQTarget {
        .inputChannel(source.id, index, source.speakerMap?.role(for: index))
    }

    public func index(in source: FieldSource) -> Int? {
        guard case .inputChannel(let id, let n, let role) = self, id == source.id else { return nil }
        if let role { return source.speakerMap?[role] }
        return (0..<source.channels).contains(n) ? n : nil
    }

    public static func channel(_ output: Destination, _ index: Int) -> EQTarget {
        .speaker(output.id, index, output.map.role(for: index))
    }

    public func index(in output: Destination) -> Int? {
        guard case .speaker(let id, let n, let role) = self, id == output.id else { return nil }
        if let role { return output.map[role] }
        return (0..<output.channels).contains(n) ? n : nil
    }

    public func equalizer(in field: Field) -> Equalizer? {
        switch self {
        case .source(let id):
            return field.source(id).map { $0.equalizer ?? .flat }
        case .inputChannel(let id, _, _):
            guard let source = field.source(id), let channel = index(in: source) else { return nil }
            return source.channelEQ?[channel] ?? .flat
        case .path(let id):
            return field.path(id).map { $0.equalizer ?? .flat }
        case .output(let id):
            return field.output(id).map { $0.settings.equalizer ?? .flat }
        case .send(let id, let uuid):
            return field.output(id)?.settings.channelSends.sends.first { $0.id == uuid }.map { $0.equalizer ?? .flat }
        case .speaker(let id, _, _):
            guard let out = field.output(id), let i = index(in: out) else { return nil }
            return out.settings.channelControls.control(for: i)?.equalizer ?? .flat
        }
    }

    public func write(_ eq: Equalizer, to field: inout Field) {
        guard eq.valid else { return }
        let saved = eq.stored
        switch self {
        case .source(let id):
            if let i = field.sources.firstIndex(where: { $0.id == id }) { field.sources[i].equalizer = saved }
        case .inputChannel(let id, _, _):
            guard let i = field.sources.firstIndex(where: { $0.id == id }),
                  let n = index(in: field.sources[i]) else { return }
            var channels = field.sources[i].channelEQ ?? [:]
            channels[n] = saved
            field.sources[i].channelEQ = channels.isEmpty ? nil : channels
        case .path(let id):
            if let i = field.paths.firstIndex(where: { $0.id == id }) { field.paths[i].equalizer = saved }
        case .output(let id):
            if let i = field.outputs.firstIndex(where: { $0.id == id }) { field.outputs[i].settings.equalizer = saved }
        case .send(let id, let uuid):
            guard let i = field.outputs.firstIndex(where: { $0.id == id }),
                  let j = field.outputs[i].settings.channelSends.sends.firstIndex(where: { $0.id == uuid }) else { return }
            field.outputs[i].settings.channelSends.sends[j].equalizer = saved
        case .speaker(let id, _, _):
            guard let i = field.outputs.firstIndex(where: { $0.id == id }),
                  let n = index(in: field.outputs[i]),
                  let j = field.outputs[i].settings.channelControls.controls.firstIndex(where: { $0.channelIndex == n }) else { return }
            field.outputs[i].settings.channelControls.controls[j].equalizer = saved
        }
    }
}
