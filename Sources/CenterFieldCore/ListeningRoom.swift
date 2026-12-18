import Foundation

public enum RoomLayout: String, CaseIterable, Codable, Sendable, Identifiable {
    case stereo, stereoSub, threeZero, threeOne, quad, fiveZero, fiveOne, sevenZero, sevenOne
    case fiveOneTwo, fiveOneFour, sevenOneTwo, sevenOneFour, everywhere
    public var id: Self { self }
    public var title: String {
        switch self {
        case .stereo: "Stereo"
        case .stereoSub: "2.1"
        case .threeZero: "3.0"
        case .threeOne: "3.1"
        case .quad: "Quad"
        case .fiveZero: "5.0"
        case .fiveOne: "5.1"
        case .sevenZero: "7.0"
        case .sevenOne: "7.1"
        case .fiveOneTwo: "5.1.2"
        case .fiveOneFour: "5.1.4"
        case .sevenOneTwo: "7.1.2"
        case .sevenOneFour: "7.1.4"
        case .everywhere: "Everywhere"
        }
    }

    public var roles: [SpeakerChannelRole] {
        let stereo: [SpeakerChannelRole] = [.left, .right]
        let surround: [SpeakerChannelRole] = stereo + [.center, .lfe, .leftSurround, .rightSurround]
        switch self {
        case .stereo, .everywhere: return stereo
        case .stereoSub: return stereo + [.lfe]
        case .threeZero: return stereo + [.center]
        case .threeOne: return stereo + [.center, .lfe]
        case .quad: return stereo + [.leftSurround, .rightSurround]
        case .fiveZero: return stereo + [.center, .leftSurround, .rightSurround]
        case .fiveOne: return surround
        case .sevenZero: return RoomLayout.fiveZero.roles + [.rearLeft, .rearRight]
        case .sevenOne: return surround + [.rearLeft, .rearRight]
        case .fiveOneTwo: return surround + [.heightLeft, .heightRight]
        case .fiveOneFour: return surround + [.heightLeft, .heightRight, .backHeightLeft, .backHeightRight]
        case .sevenOneTwo: return surround + [.rearLeft, .rearRight, .heightLeft, .heightRight]
        case .sevenOneFour: return surround + [.rearLeft, .rearRight, .heightLeft, .heightRight, .backHeightLeft, .backHeightRight]
        }
    }
}

public struct RoomSpeaker: Identifiable, Equatable, Codable, Sendable {
    public var role: SpeakerChannelRole
    public var address: SpeakerAddress
    public var id: SpeakerAddress { address }
    public var output: UUID { address.output }
    public var channel: Int {
        get { address.channel }
        set { address.channel = newValue }
    }

    public init(_ role: SpeakerChannelRole, _ output: UUID, _ channel: Int) {
        self.role = role
        self.address = .init(output, channel)
    }
}

public struct ListeningRoom: Equatable, Codable, Sendable {
    public var layout: RoomLayout
    public var source: UUID
    public private(set) var additionalSources: [UUID]?
    public var sources: [UUID] { [source] + (additionalSources ?? []) }
    public var speakers: [RoomSpeaker]
    public var expandStereo: Bool
    public var crossoverHz: Float
    public private(set) var speakerReference: SpeakerReference?

    public mutating func useReference(_ value: SpeakerReference?) {
        speakerReference = value?.fits(self) == true ? value : nil
    }
    // Keep pre-existing paths intact. A room temporarily owns their matrix,
    // leaving the user's original map available when they leave the room.
    var createdPaths = [UUID]()

    public init(layout: RoomLayout, source: UUID, speakers: [RoomSpeaker] = [],
                expandStereo: Bool = true, crossoverHz: Float = 80) {
        self.layout = layout
        self.source = source
        self.speakers = speakers
        self.expandStereo = expandStereo
        self.crossoverHz = crossoverHz
    }

    public var emptyRoles: [SpeakerChannelRole] {
        layout.roles.filter { role in !speakers.contains { $0.role == role } }
    }
    public var outputIDs: Set<UUID> { Set(speakers.map(\.output)) }

    public mutating func useSources(_ ids: [UUID]) {
        guard let first = ids.first else { return }
        source = first
        var seen: Set<UUID> = [first]
        let extra = ids.dropFirst().filter { seen.insert($0).inserted }
        additionalSources = extra.isEmpty ? nil : extra
    }

    public func controls(_ path: SignalPath) -> Bool {
        sources.contains(path.from) && speakers.contains { $0.output == path.to }
    }

    public mutating func assign(_ role: SpeakerChannelRole, to address: SpeakerAddress) {
        guard layout.roles.contains(role) else { return }
        let existing = speakers.firstIndex { $0.role == role && (layout != .everywhere || $0.output == address.output) }
        let occupied = speakers.firstIndex { $0.address == address }
        switch (existing, occupied) {
        case (.some(let a), .some(let b)):
            let old = speakers[a].address
            speakers[a].address = address
            speakers[b].address = old
        case (.some(let index), nil): speakers[index].address = address
        case (nil, .some(let index)): speakers[index].role = role
        case (nil, nil): speakers.append(.init(role, address.output, address.channel))
        }
    }

    public func applying(to field: Field) throws -> Field {
        var next = field
        var proposed = self
        proposed.createdPaths = []
        if let previous = next.room {
            next.paths.removeAll { previous.createdPaths.contains($0.id) && !controls($0) }
            proposed.createdPaths = next.paths.filter { previous.createdPaths.contains($0.id) && controls($0) }.map(\.id)
        }
        for from in sources {
            for monitor in next.monitors where outputIDs.contains(monitor.id) {
                if next.paths.contains(where: { $0.from == from && $0.to == monitor.id }) { continue }
                // Reapplying a trim must not reconnect one app that was
                // deliberately unpatched from this speaker on the desk.
                if let previous = field.room, previous.sources.contains(from), previous.outputIDs.contains(monitor.id),
                   Set(previous.sources) == Set(sources) && previous.outputIDs == outputIDs { continue }
                let level: Float = next.containsInputDevice(from) ? -24 : 0
                guard let id = next.connect(from, to: monitor.id, gainDB: level) else {
                    throw FieldError("Can’t send \(next.name(from)) to \(monitor.name). Check the channel limit or a feedback loop.")
                }
                proposed.createdPaths.append(id)
            }
        }
        proposed.useReference(proposed.speakerReference)
        next.room = proposed
        try next.validate()
        return next
    }

    func validate(in field: Field) throws {
        guard speakerReference?.fits(self) != false else {
            throw FieldError("The saved speaker reference no longer matches this room.")
        }
        guard !speakers.isEmpty, Set(sources).count == sources.count,
              sources.allSatisfy({ id in
                  (field.source(id) != nil || field.output(id)?.isVirtual == true) &&
                  field.paths.contains { $0.from == id && controls($0) }
              }),
              (40...200).contains(crossoverHz), Set(speakers.map(\.address)).count == speakers.count else {
            throw FieldError("Choose a source and assign a separate channel to each speaker.")
        }
        let groups = layout == .everywhere ? Array(Dictionary(grouping: speakers, by: \.output).values) : [speakers]
        guard groups.allSatisfy({ Set($0.map(\.role)).count == $0.count }) else {
            throw FieldError("A speaker position can only be assigned once.")
        }
        for speaker in speakers {
            guard layout.roles.contains(speaker.role),
                  let out = field.output(speaker.output), !out.isVirtual,
                  (0..<out.channels).contains(speaker.channel),
                  field.paths.contains(where: { $0.to == out.id && controls($0) }) else {
                throw FieldError("A room speaker is no longer connected. Check the room layout.")
            }
        }
        guard createdPaths.allSatisfy({ field.path($0).map(controls) == true }) else {
            throw FieldError("The room’s source changed. Check its paths before applying.")
        }
    }
}

/// ChannelAssignment keeps the editable cable matrix binary. Room weights and
/// bass management are calculated from the current role layout on each commit.
public struct ChannelAssignment: Equatable, Sendable {
    public let connection: ChannelConnection
    public let scale: Float
    public let lowPass: Float
    public init(_ source: Int, _ dest: Int, scale: Float = 1, lowPass: Float = 0) {
        connection = .init(sourceChannel: source, destinationChannel: dest)
        self.scale = scale
        self.lowPass = lowPass
    }
}

extension Field {
    /// Keep the original driver map as evidence for reconnects. Controls,
    /// channel names and processors use the positions confirmed in the room.
    /// An overhead pair is still a stereo device, but it isn't a front pair.
    public func speakerLayout(_ output: Destination) -> SpeakerChannelMap {
        var map = output.map.resolvingUnlabelledChannels
        guard let room else { return map }
        let speakers = room.speakers.filter { $0.output == output.id }
        for item in speakers {
            if let old = map.role(for: item.channel), old != item.role { map[old] = nil }
        }
        for item in speakers { map[item.role] = item.channel }
        return map
    }

    public mutating func removeRoom() {
        if let room { paths.removeAll { room.createdPaths.contains($0.id) } }
        room = nil
    }

    public func channelMix(for path: SignalPath) -> [ChannelAssignment] {
        guard let target = output(path.to) else { return [] }
        let n = channelCount(path.from)
        let layout = source(path.from)?.speakerMap?.resolvingUnlabelledChannels ?? output(path.from)?.map ?? .fallback(channelCount: n)
        let hardware = target.map.resolvingUnlabelledChannels
        let mapped = speakerLayout(target)
        let map = Set(hardware.roles) == Set(mapped.roles) ? mapped : hardware
        if let room, room.controls(path) {
            return room.assignments(to: path.to, layout: layout)
        }
        if path.mapping == nil {
            if n > 1, let move = SpeakerPermutation(from: layout, to: map, allowAdditional: true) {
                return move.indices.enumerated().map { ChannelAssignment($0.offset, $0.element) }
            }
            // An isolated low-frequency channel must never be mistaken for
            // channel one of a stereo pair. Derived bass belongs to the room.
            if target.channels == 1 && map.lfe == 0 || n == 1 && layout.lfe == 0 {
                if let bass = layout.lfe, let sub = map.lfe { return [.init(bass, sub)] }
                return []
            }
            if map.channelCount == 2, map.left == nil || map.right == nil {
                var split = [ChannelAssignment]()
                for role in map.roles {
                    guard let channel = map[role] else { continue }
                    if let discrete = layout[role] { split.append(.init(discrete, channel)) }
                    else if role == .center {
                        let sides = [layout.left, layout.right].compactMap { $0 }
                        for index in sides { split.append(.init(index, channel, scale: sides.count == 2 ? 0.5 : 1)) }
                    } else if let side = role.side, let index = layout[side] {
                        split.append(.init(index, channel))
                    }
                }
                return split
            }
            if layout.isComplete && map.isComplete && (n > 2 || layout.lfe != nil) {
                // Direct cables keep unity on the common roles. In particular,
                // a stereo Mac input must not acquire a second dialogue feed.
                if target.channels > 1, layout.left != nil, layout.right != nil, map.left != nil, map.right != nil {
                    return map.roles.compactMap { role in
                        guard let source = layout[role], let destination = map[role] else { return nil }
                        return .init(source, destination)
                    }
                }
                // An isolated center or a mono destination needs a fold.
                let speakers = map.roles.compactMap { role in map[role].map { RoomSpeaker(role, path.to, $0) } }
                let group = ListeningRoom(layout: target.channels == 1 ? .everywhere : .stereo,
                                          source: path.from, speakers: speakers, expandStereo: false)
                return group.assignments(to: path.to, layout: layout)
            }
        }
        let links = path.assignments(channels: n, output: map)
        let fold = path.mapping == nil && target.channels == 1 && links.count > 1
        return links.map { ChannelAssignment($0.sourceChannel, $0.destinationChannel, scale: fold ? 0.5 : 1) }
    }
}

extension ListeningRoom {
    fileprivate func assignments(to output: UUID, layout input: SpeakerChannelMap) -> [ChannelAssignment] {
        let roles = Set(speakers.map(\.role))
        let stereo = input.channelCount <= 2 && input.lfe == nil &&
            (input.channelCount == 1 || input.left != nil && input.right != nil)
        let left = input.left ?? 0
        let right = input.right ?? min(1, input.channelCount - 1)
        // Fold only missing positions, independently on the two sides.
        // A mono sink gets half of each full stereo fold, including dialogue.
        // The separate LFE track is deliberately kept off full-range sinks.
        func front(_ isLeft: Bool) -> [(Int, Float)] {
            if stereo && input.channelCount == 1 { return [(0, 1)] }
            let contributions: [(SpeakerChannelRole, Float)] = [
                (.center, 0.7071),
                (isLeft ? .leftSurround : .rightSurround, 0.7071),
                (isLeft ? .rearLeft : .rearRight, 0.5),
                (isLeft ? .wideLeft : .wideRight, 0.7071),
                (isLeft ? .heightLeft : .heightRight, 0.5),
                (isLeft ? .backHeightLeft : .backHeightRight, 0.5)
            ]
            let folded: [(Int, Float)] = contributions.compactMap { role, gain in
                guard !roles.contains(role), let channel = input[role] else { return nil }
                return (channel, gain)
            }
            let primary = (isLeft ? input.left : input.right).map { [($0, Float(1))] } ?? []
            let weights = primary + folded
            // Keep both sides at the same gain, even with one missing side speaker.
            let folding = input.roles.contains { role in
                role != .left && role != .right && role != .lfe && !roles.contains(role)
            }
            let gain: Float = folding ? 0.55 : 1
            return weights.map { ($0.0, $0.1 * gain) }
        }
        let frontLeft = front(true)
        let frontRight = front(false)
        var result = [ChannelAssignment]()
        for speaker in speakers where speaker.output == output {
            let dest = speaker.channel
            func send(_ source: Int?, _ scale: Float = 1, lowPass: Float = 0) {
                if let source, (0..<input.channelCount).contains(source) {
                    result.append(.init(source, dest, scale: scale, lowPass: lowPass))
                }
            }
            func mono(_ scale: Float, cutoff: Float = 0) {
                if left == right { send(left, scale, lowPass: cutoff) }
                else {
                    send(left, scale * 0.5, lowPass: cutoff)
                    send(right, scale * 0.5, lowPass: cutoff)
                }
            }
            if layout == .everywhere, speakers.filter({ $0.output == output }).count == 1 {
                var monoWeights = [Int: Float]()
                for (index, level) in frontLeft + frontRight { monoWeights[index, default: 0] += level * 0.5 }
                for index in monoWeights.keys.sorted() { send(index, monoWeights[index]!) }
                continue
            }
            // A labelled discrete track always wins. Synthesize missing
            // speakers only for the stereo expansion the listener selected.
            switch speaker.role {
            case .left, .right:
                for (index, level) in speaker.role == .left ? frontLeft : frontRight { send(index, level) }
            case .lfe:
                if let lfe = input.lfe { send(lfe) }
                else if expandStereo && stereo { mono(0.5, cutoff: crossoverHz) }
            default:
                if let discrete = input[speaker.role] { send(discrete) }
                else if expandStereo && stereo {
                    switch speaker.role {
                    case .center: mono(0.7)
                    case .leftSurround: send(left, 0.4)
                    case .rightSurround: send(right, 0.4)
                    case .rearLeft, .heightLeft, .backHeightLeft, .wideLeft: send(left, 0.28)
                    case .rearRight, .heightRight, .backHeightRight, .wideRight: send(right, 0.28)
                    default: break
                    }
                }
            }
        }
        return result
    }
}
