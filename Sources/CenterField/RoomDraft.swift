import CenterFieldCore
import Foundation

/// A seat in a surround system, or the left/right seat *of one device* in
/// Everywhere. A position can be selected before it has a physical channel.
struct RoomSeat: Hashable, Identifiable {
    let role: SpeakerChannelRole
    var zone: UUID?
    var id: Self { self }
    func matches(_ speaker: RoomSpeaker) -> Bool {
        speaker.role == role && (zone == nil || speaker.output == zone)
    }
}

struct RoomDraft: Equatable {
    struct Recheck: Equatable {
        let repair: SpeakerRepair
        let devices: [AudioDeviceSummary]
        let microphone: InputDevice
        let channel: Int
    }

    let baseline: Field
    var choices: [Destination]
    var selected: Set<UUID>
    var room: ListeningRoom
    var evidence: [SpeakerAddress: MappingEvidence]
    let system: FieldSource
    private var acceptedInputs = Set<UUID>()
    private var confirmed = Set<UUID>()
    var recheck: Recheck?
    private var acceptedMoves = [SpeakerRepair]()
    private var replacements = [OutputRecovery]()

    init(document: StudioDocument, inventory: Inventory, preferred: UUID? = nil) {
        let field = document.field
        baseline = field
        let extra = FieldSource(name: "System Audio", kind: .system)
        system = field.sources.first { $0.kind == .system } ?? extra
        let incoming = field.sources.map(\.id) + field.inputs.map(\.id)
        let source = field.room?.source ?? preferred.flatMap { incoming.contains($0) ? $0 : nil }
            ?? incoming.first ?? system.id
        let devices = Self.candidates(document, inventory)
        choices = devices
        if let saved = field.room {
            selected = saved.outputIDs
            room = saved
            evidence = Dictionary(uniqueKeysWithValues: saved.speakers.map { ($0.address, .remembered) })
        } else {
            let connected = Set(field.paths.filter { $0.from == source }.map(\.to))
            var active = devices.filter { connected.contains($0.id) && $0.id != field.headphoneID }
            if active.isEmpty {
                active = Array(devices.filter { $0.id != field.headphoneID && inventory.device(for: $0) != nil }
                    .sorted { lhs, rhs in
                        let score: (Destination) -> Int = {
                            if field.output($0.id) != nil { return 3 }
                            if inventory.device(for: $0)?.id == inventory.defaultID { return 2 }
                            return ($0.channels > 2 && inventory.device(for: $0)?.transport == .hdmi) ? 1 : 0
                        }
                        return score(lhs) > score(rhs)
                    }.prefix(1))
            }
            selected = Set(active.map(\.id))
            let layout = RoomMapper.recommendedLayout(outputs: active, source: source) ?? Self.bestLayout(active)
            let proposal = RoomMapper.suggest(layout: layout, source: source, outputs: active)
            room = proposal.room
            evidence = proposal.evidence
        }
    }

    private static func candidates(_ document: StudioDocument, _ inventory: Inventory) -> [Destination] {
        let stored = document.field.monitors
        var seen = Set(stored.map(\.uid))
        return stored + inventory.outputs.compactMap { device in
            guard seen.insert(device.uid).inserted else { return nil }
            return Destination(device, profile: document.profiles.first { $0.deviceUID == device.uid })
        }
    }

    mutating func includeNewDevices(_ inventory: Inventory, document: StudioDocument) {
        var known = Set(choices.map(\.uid)).union(baseline.monitors.map(\.uid))
        for item in Self.candidates(document, inventory) where known.insert(item.uid).inserted {
            choices.append(item)
        }
    }

    static func bestLayout(_ outputs: [Destination]) -> RoomLayout {
        let count = outputs.map(\.channels).max() ?? 0
        if count >= 12 { return .sevenOneFour }
        if count == 10 { return outputs.contains { $0.map[.backHeightLeft] != nil } ? .fiveOneFour : .sevenOneTwo }
        if count >= 8 { return outputs.contains { $0.map[.heightLeft] != nil } ? .fiveOneTwo : .sevenOne }
        if count == 7 && outputs.contains(where: { $0.map[.rearLeft] != nil && $0.map.lfe == nil }) { return .sevenZero }
        if count >= 6 { return .fiveOne }
        if count == 5 { return .fiveZero }
        if count == 4 { return .quad }
        if count == 3 { return outputs.contains { $0.map.lfe != nil } ? .stereoSub : .threeZero }
        return outputs.count > 1 ? .everywhere : .stereo
    }

    var sources: [UUID] {
        var list = baseline.sources.map(\.id) + baseline.inputs.map(\.id)
        if !list.contains(system.id) { list.append(system.id) }
        return list
    }

    var desktop: [UUID] { [system.id] + baseline.sources.filter(\.isApp).map(\.id) }
    var sourceTitle: String {
        if room.sources.count == 1 { return sourceName(room.source) }
        return Set(room.sources) == Set(desktop) ? "All desktop audio" : "\(room.sources.count) sources"
    }

    func sourceName(_ id: UUID) -> String { id == system.id ? system.name : baseline.name(id) }
    func sourceWidth(_ id: UUID) -> Int { id == system.id ? system.channels : baseline.channelCount(id) }
    var included: [Destination] { choices.filter { selected.contains($0.id) } }
    func output(_ id: UUID) -> Destination? { choices.first { $0.id == id } }

    var seats: [RoomSeat] {
        if room.layout != .everywhere { return room.layout.roles.map { RoomSeat(role: $0) } }
        return included.flatMap { device in
            let roles: [SpeakerChannelRole] = device.channels == 1 ? [.left] : [.left, .right]
            return roles.map { RoomSeat(role: $0, zone: device.id) }
        }
    }

    func position(_ speaker: RoomSpeaker) -> RoomSeat {
        .init(role: speaker.role, zone: room.layout == .everywhere ? speaker.output : nil)
    }
    func speaker(_ seat: RoomSeat) -> RoomSpeaker? { room.speakers.first(where: seat.matches) }
    func assigned(_ address: SpeakerAddress) -> RoomSpeaker? { room.speakers.first { $0.address == address } }
    func label(_ seat: RoomSeat) -> String {
        if let zone = seat.zone, output(zone)?.channels == 1 { return "Mono" }
        return seat.role.displayName
    }
    var missingCount: Int { seats.filter { speaker($0) == nil }.count }
    var unused: [Destination] { included.filter { !room.outputIDs.contains($0.id) } }

    func alternative() -> RoomDraft? {
        if recheck != nil {
            var fixed = self
            do { try fixed.acceptMoves() } catch { return nil }
            return fixed
        }
        guard !unused.isEmpty || room.layout == .everywhere || included.contains(where: { $0.channels > seats.count }),
              let layout = RoomMapper.recommendedLayout(outputs: included, source: room.source, retaining: room) else { return nil }
        var draft = self
        draft.suggest(layout, retaining: room)
        return draft
    }

    func issue(_ output: Destination, inventory: Inventory) -> String? {
        guard inventory.device(for: output)?.speakerMap.resolvingUnlabelledChannels != output.map else { return nil }
        let live = inventory.outputs.filter { $0.uid == output.uid }
        if live.isEmpty { return "Disconnected" }
        if live.count > 1 { return "Ambiguous device" }
        return live[0].outputChannelCount == output.channels ? "Check channels" : "Channel count changed"
    }

    func alternatives(to old: Destination, in inventory: Inventory) -> [OutputRecovery] {
        guard selected.contains(old.id), baseline.output(old.id) != nil,
              !replacements.contains(where: { $0.output == old.id }), inventory.device(for: old) == nil,
              !acceptedMoves.contains(where: { $0.moves.contains { $0.from.output == old.id } }) else { return [] }
        return inventory.outputs.compactMap { device in
            guard device.isCurrent(in: inventory.outputs),
                  !baseline.monitors.contains(where: { $0.id != old.id && $0.uid == device.uid }),
                  !included.contains(where: { $0.id != old.id && $0.uid == device.uid }) else { return nil }
            return OutputRecovery(old, replacement: device)
        }
    }

    mutating func replace(_ change: OutputRecovery, in inventory: Inventory) throws {
        guard let i = choices.firstIndex(where: { $0.id == change.output }),
              alternatives(to: choices[i], in: inventory).contains(change) else {
            throw FieldError("The receiver changed. Reload the room before reconnecting.")
        }
        choices[i] = try change.replacing(choices[i])
        choices.removeAll { $0.id != change.output && $0.uid == change.device.uid }
        change.moveSpeakers(in: &room)
        evidence = evidence.filter { $0.key.output != change.output }
        for item in room.speakers where item.output == change.output {
            evidence[item.address] = change.followsLabels ? .remembered : .check
        }
        replacements.append(change)
        confirmed.remove(change.output)
    }

    mutating func checkChannels(_ id: UUID, in inventory: Inventory) {
        guard let i = choices.firstIndex(where: { $0.id == id }) else { return }
        let device = choices[i]
        let items = inventory.outputs.filter { $0.uid == device.uid && $0.outputChannelCount == device.channels }
        guard items.count == 1 else { return }
        var field = Field(outputs: [device])
        field.confirmChannels(id, on: items[0])
        choices[i] = field.outputs[0]
        confirmed.insert(id)
        for speaker in room.speakers where speaker.output == id { evidence[speaker.address] = .check }
    }

    mutating func checkInputs(_ inventory: Inventory) { acceptedInputs.formUnion(unconfirmed(inventory)) }
    func requiresInputCheck(_ inventory: Inventory) -> Bool { !unconfirmed(inventory).isEmpty }

    private func unconfirmed(_ inventory: Inventory) -> [UUID] {
        room.sources.filter { id in
            guard let source = baseline.source(id), source.speakerMap != nil, !acceptedInputs.contains(id) else { return false }
            var test = Field(sources: [source])
            guard inventory.unavailable(test).contains(id) else { return false }
            test.sources[0].speakerMap = nil
            return !inventory.unavailable(test).contains(id)
        }
    }

    mutating func toggle(_ id: UUID) {
        if selected.remove(id) == nil { selected.insert(id) }
        suggest(room.layout, retaining: room)
    }

    mutating func suggest(_ layout: RoomLayout, retaining current: ListeningRoom?) {
        let previous = room
        let oldEvidence = evidence
        let proposal = RoomMapper.suggest(layout: layout, source: room.source, outputs: included, saved: current)
        room = proposal.room
        room.useSources(previous.sources)
        room.expandStereo = previous.expandStereo
        room.crossoverHz = previous.crossoverHz
        room.useReference(previous.speakerReference)
        evidence = proposal.evidence
        if let current {
            for item in room.speakers where current.speakers.contains(item) {
                if let hand = oldEvidence[item.address] {
                    evidence[item.address] = hand
                }
            }
        }
    }

    mutating func assign(_ seat: RoomSeat, to address: SpeakerAddress?) {
        guard seats.contains(seat) else { return }
        if let address {
            guard selected.contains(address.output), (0..<(output(address.output)?.channels ?? 0)).contains(address.channel),
                  seat.zone == nil || address.output == seat.zone else { return }
            let old = room.speakers
            room.assign(seat.role, to: address)
            for item in room.speakers where !old.contains(item) { evidence[item.address] = .manual }
        } else { room.speakers.removeAll(where: seat.matches) }
        room.useReference(room.speakerReference)
        evidence = evidence.filter { assigned($0.key) != nil }
    }

    func canMove(_ seat: RoomSeat, to other: RoomSeat) -> Bool {
        seat != other && seat.zone == other.zone && speaker(seat) != nil
    }

    mutating func move(_ seat: RoomSeat, to other: RoomSeat) {
        guard canMove(seat, to: other) else { return }
        assign(other, to: speaker(seat)?.address)
    }

    func timing(_ address: SpeakerAddress) -> SpeakerTiming {
        output(address.output)?.timing(address.channel) ?? .init()
    }

    mutating func setTiming(_ timing: SpeakerTiming, at address: SpeakerAddress) {
        guard let i = choices.firstIndex(where: { $0.id == address.output }) else { return }
        choices[i].setTiming(timing, at: address.channel)
    }

    mutating func accept(_ plan: TimingPlan) throws {
        guard Set(plan.corrections.keys) == Set(room.speakers.map(\.address)) else {
            throw FieldError("The room changed. Measure this set of speakers again.")
        }
        for (key, timing) in plan.corrections { setTiming(timing, at: key) }
    }

    mutating func acceptMoves() throws {
        guard let repair = recheck?.repair else { return }
        room = try repair.applying(to: room)
        for move in repair.moves { evidence[move.to] = .measured }
        acceptedMoves.append(repair)
        recheck = nil
    }

    /// Never replace the user's changes in other windows. A structural change
    /// requires a fresh draft. New EQ, mute and path level edits merge in place.
    func isCurrent(_ live: Field) -> Bool {
        guard baseline.room == live.room,
              baseline.sources.map(\.captureEndpoint) == live.sources.map(\.captureEndpoint),
              baseline.sources.map(\.speakerMap) == live.sources.map(\.speakerMap),
              baseline.outputs.map(\.id) == live.outputs.map(\.id) else { return false }
        return zip(baseline.outputs, live.outputs).allSatisfy {
            $0.uid == $1.uid && $0.map == $1.map && $0.labelled == $1.labelled && $0.timings == $1.timings
        }
    }

    func candidate(_ live: Field, inventory: Inventory) throws -> Field {
        guard recheck == nil else { throw FieldError("Review the suggested speaker changes first.") }
        guard isCurrent(live) else { throw FieldError("The desk changed. Reload the room before applying.") }
        guard !room.speakers.isEmpty else { throw FieldError("Choose an output and assign a speaker.") }
        var next = live
        for replacement in replacements where room.outputIDs.contains(replacement.output) {
            try replacement.apply(to: &next, inventory: inventory)
        }
        if room.sources.contains(system.id) && live.source(system.id) == nil { next.sources.append(system) }
        if requiresInputCheck(inventory) { throw FieldError("Check the source’s channel order before applying.") }
        for index in next.sources.indices where acceptedInputs.contains(next.sources[index].id) &&
            room.sources.contains(next.sources[index].id) {
            next.sources[index].speakerMap = nil
        }
        for out in included where room.outputIDs.contains(out.id) {
            if let issue = issue(out, inventory: inventory) {
                throw FieldError("\(out.name) · \(issue). Check this output before applying.")
            }
            if let i = next.outputs.firstIndex(where: { $0.id == out.id }) {
                if confirmed.contains(out.id) {
                    next.outputs[i].map = out.map
                    next.outputs[i].labelled = out.labelled
                }
                next.outputs[i].timings = out.timings
            } else { next.outputs.append(out) }
        }
        for correction in acceptedMoves { try correction.moveControls(in: &next) }
        return try room.applying(to: inventory.resolvingMonitors(in: next))
    }
}
