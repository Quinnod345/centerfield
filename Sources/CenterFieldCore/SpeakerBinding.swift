import Foundation

/// A distinct destination for every source. A guessed channel can put a full-range
/// feed on the subwoofer when a receiver drops a label.
struct SpeakerPermutation: Equatable, Sendable {
    let indices: [Int]
    let width: Int
    init?(indices: [Int]) {
        guard (1...32).contains(indices.count), Set(indices) == Set(indices.indices) else { return nil }
        self.indices = indices
        width = indices.count
    }
    init?(from: SpeakerChannelMap, to: SpeakerChannelMap, allowAdditional: Bool = false) {
        guard (1...32).contains(from.channelCount), to.channelCount <= 32,
              from.channelCount == to.channelCount || allowAdditional && to.channelCount > from.channelCount else { return nil }
        width = to.channelCount
        if from == to {
            indices = Array(0..<from.channelCount)
            return
        }
        guard from.isComplete, to.isComplete, Set(from.roles).isSubset(of: Set(to.roles)) else { return nil }
        indices = (0..<from.channelCount).map { to[from.role(for: $0)!]! }
    }

    func settings(_ original: CenterMixSettings) -> CenterMixSettings {
        var result = original.aligned(channelCount: indices.count)
        result.channelControls = ChannelControlSet(controls: result.channelControls.controls.map {
            $0.moved(to: indices[$0.channelIndex])
        })
        for i in result.channelSends.sends.indices {
            let s = result.channelSends.sends[i]
            result.channelSends.sends[i].sourceChannel = indices[s.sourceChannel]
            result.channelSends.sends[i].destinationChannel = indices[s.destinationChannel]
        }
        return result.aligned(channelCount: width)
    }

    func speaker(_ channel: Int) -> Int {
        indices.indices.contains(channel) ? indices[channel] : channel
    }

    func timings(_ original: [SpeakerTiming]?) -> [SpeakerTiming]? {
        guard let original, original.count == indices.count else { return nil }
        var result = Array(repeating: SpeakerTiming(), count: width)
        for (old, new) in indices.enumerated() { result[new] = original[old] }
        return result
    }
}

extension Destination {
    public func matches(_ device: AudioDeviceSummary) -> Bool {
        guard uid == device.uid, channels == device.outputChannelCount else { return false }
        let live = device.speakerMap.resolvingUnlabelledChannels
        if labelled == true && !device.labelled && (channels > 2 || live != map) { return false }
        // A saved, numbered assignment has no evidence for a permutation.
        // A new set of labels could mean a new order or just better metadata.
        if labelled == false { return live == map }
        if map.roles.isEmpty || map == live { return true }
        // Legacy profiles have no label witness. Adopt the actual labels
        // when possible and never permute an incomplete map speculatively.
        if labelled != true && !map.isComplete { return true }
        return SpeakerPermutation(from: map, to: live) != nil
    }

    mutating func adopt(_ device: AudioDeviceSummary, remapping: Bool) -> SpeakerPermutation? {
        let target = device.speakerMap.resolvingUnlabelledChannels
        let permutation = remapping && target != map ? SpeakerPermutation(from: map, to: target) : nil
        if let permutation {
            settings = permutation.settings(settings)
            timings = permutation.timings(timings)
        }
        name = device.name
        map = target
        labelled = device.labelled
        return permutation
    }
}

extension Inventory {
    public func device(for output: Destination) -> AudioDeviceSummary? {
        let candidates = outputs.filter { $0.uid == output.uid }
        guard candidates.count == 1, output.matches(candidates[0]) else { return nil }
        return candidates[0]
    }

    func input(withUID uid: String) -> InputDevice? {
        let candidates = inputs.filter { $0.uid == uid }
        return candidates.count == 1 ? candidates[0] : nil
    }

    func sourceLayout(_ source: FieldSource) -> SpeakerChannelMap? {
        switch source.kind {
        case .input(let uid):
            guard let device = input(withUID: uid), device.channels == source.channels else { return nil }
            return device.speakerMap ?? .unassigned(source.channels)
        case .application, .system:
            guard source.channels > 2, let device = outputs.first(where: {
                $0.id == defaultID && $0.outputChannelCount == source.channels
            }) else { return nil }
            return device.labelled ? device.speakerMap : .unassigned(source.channels)
        case .tone: return nil
        }
    }

    func sourceMatches(_ source: FieldSource) -> Bool {
        if case let .input(uid) = source.kind, input(withUID: uid)?.channels != source.channels { return false }
        guard let old = source.speakerMap else { return true }
        guard let next = sourceLayout(source) else { return false }
        if old.roles.isEmpty || next.roles.isEmpty {
            return old.resolvingUnlabelledChannels == next.resolvingUnlabelledChannels &&
                (source.channels <= 2 || old.roles.isEmpty)
        }
        return SpeakerPermutation(from: old, to: next) != nil
    }

    public func resolvingMonitors(in field: Field) -> Field {
        var result = field
        for (i, output) in field.outputs.enumerated() where !output.isVirtual {
            guard let device = device(for: output) else { continue }
            if let move = result.outputs[i].adopt(device, remapping: true) {
                result.movePathDestinations(output: output.id, by: move)
                if var room = result.room {
                    for j in room.speakers.indices where room.speakers[j].output == output.id {
                        room.speakers[j].channel = move.speaker(room.speakers[j].channel)
                    }
                    result.room = room
                }
            }
        }
        for (i, source) in field.sources.enumerated() {
            guard let layout = sourceLayout(source), sourceMatches(source), source.speakerMap != layout else { continue }
            if let old = source.speakerMap, let move = SpeakerPermutation(from: old, to: layout) {
                if let curves = source.channelEQ {
                    result.sources[i].channelEQ = Dictionary(uniqueKeysWithValues: curves.map { (move.speaker($0.key), $0.value) })
                }
                for j in result.paths.indices where result.paths[j].from == source.id {
                    result.paths[j].mapping = result.paths[j].mapping?.map {
                        ChannelConnection(sourceChannel: move.speaker($0.sourceChannel), destinationChannel: $0.destinationChannel)
                    }
                }
            }
            result.sources[i].speakerMap = layout
        }
        // Device estimates follow reported latency changes as one group.
        // Partial connections and measured or hand-edited rooms keep their
        // corrections until the listener deliberately recalibrates. The one
        // exception is a measured AirPlay output, below.
        if let room = result.room, !room.speakers.isEmpty,
           room.speakers.allSatisfy({ result.output($0.output)?.timing($0.channel).basis == .device }),
           let estimate = try? TimingPlan.estimated(for: room, in: result, inventory: self),
           room.speakers.contains(where: { result.output($0.output)?.timing($0.channel) != estimate.corrections[$0.address] }),
           let adjusted = try? estimate.applying(to: result) {
            result = adjusted
        }
        // AirPlay reports a different delay each time it connects, and a
        // speaker timed by microphone arrives later or sooner by that same
        // difference. Follow it, so a measured room stays in step.
        if let room = result.room {
            var later = [SpeakerAddress: Double]()
            for speaker in room.speakers {
                guard let output = result.output(speaker.output), let live = device(for: output), live.isAirPlay,
                      let now = live.latencyMS, now.isFinite,
                      let then = output.timing(speaker.channel).reportedMS, abs(now - then) >= 0.25 else { continue }
                later[speaker.address] = now - then
            }
            if !later.isEmpty, let followed = try? TimingPlan.following(later, room: room, in: result) { result = followed }
        }
        return result
    }
}

extension CenterMixSettings {
    public func transferred(from savedMap: SpeakerChannelMap?, to live: SpeakerChannelMap) -> CenterMixSettings {
        if let savedMap, let move = SpeakerPermutation(from: savedMap, to: live) { return move.settings(self) }
        return aligned(channelCount: live.channelCount)
    }
}

extension Field {
    mutating func movePathDestinations(output: UUID, by move: SpeakerPermutation) {
        for j in paths.indices where paths[j].to == output {
            paths[j].mapping = paths[j].mapping?.map {
                ChannelConnection(sourceChannel: $0.sourceChannel, destinationChannel: move.speaker($0.destinationChannel))
            }
        }
    }

    /// Explicit confirmation for receivers that no longer report their old
    /// layout. Replacing a UID or changing width always requires a new output.
    public mutating func confirmChannels(_ id: UUID, on device: AudioDeviceSummary) {
        guard let index = outputs.firstIndex(where: { $0.id == id && $0.uid == device.uid &&
            $0.channels == device.outputChannelCount }) else { return }
        _ = outputs[index].adopt(device, remapping: false)
    }
}
