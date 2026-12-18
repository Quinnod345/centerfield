import Foundation

public enum MappingEvidence: String, Equatable, Codable, Sendable {
    case remembered, labelled, inferred, check, manual, measured

    public var title: String {
        switch self {
        case .remembered: "Saved position"
        case .labelled: "Device label"
        case .inferred: "From speaker name"
        case .check: "Check position"
        case .manual: "Assigned by hand"
        case .measured: "Matched by sound"
        }
    }
}

public struct RoomProposal: Equatable, Sendable {
    public var room: ListeningRoom
    public var evidence: [SpeakerAddress: MappingEvidence]
    public var needsReview: Bool { evidence.values.contains(.check) || !room.emptyRoles.isEmpty }
}

public enum RoomMapper {
    private enum Group: CaseIterable {
        case front, sides, back, overhead, sub, center
    }
    private static let names = ContextClassifier<Group>([
        (.front, ["front monitors", "main stereo", "desk speakers", "screen", "front of room", "mains", "soundbar", "TV", "bookshelf"]),
        (.sides, ["side surrounds", "surround speakers", "side pair", "sides", "surround L", "surround R", "sofa"]),
        (.back, ["rear pair", "behind sofa", "back of room", "rears", "rear surrounds", "back left", "back right"]),
        (.overhead, ["ceiling pair", "height speakers", "overhead", "height", "heights", "top", "ceiling", "upfiring"]),
        (.sub, ["subwoofer", "sub", "LFE", "bass module", "sub bass", "woofer", "subwoofers", "low frequency effects"]),
        (.center, ["center", "centre", "center dialogue", "center channel", "dialog speaker", "centre voice", "speech"])
    ])

    private struct Candidate {
        var address: SpeakerAddress
        var label: SpeakerChannelRole?
        var known: Bool
        var channels: Int
        var group: [Group: Double]
        var side: SpeakerChannelRole?
        var height: Bool
        var rearHeight: Bool?
    }

    /// Only offer a larger layout if every new position has supporting
    /// evidence. A second pair in another room normally wants stereo too.
    public static func recommendedLayout(outputs: [Destination], source: UUID,
                                         retaining current: ListeningRoom? = nil) -> RoomLayout? {
        guard !outputs.isEmpty else { return nil }
        let selected = Set(outputs.map(\.id))
        let width = outputs.reduce(0) { $0 + $1.channels }
        let minimum = current?.layout == .everywhere ? 2 : current?.layout.roles.count ?? 1
        let options: [RoomLayout] = [.sevenOneFour, .sevenOneTwo, .fiveOneFour, .fiveOneTwo, .sevenOne, .sevenZero,
                                     .fiveOne, .fiveZero, .quad, .threeOne, .stereoSub, .threeZero, .stereo]
        for layout in options where layout.roles.count > minimum && layout.roles.count <= width {
            let result = suggest(layout: layout, source: source, outputs: outputs, saved: current)
            guard !result.needsReview, result.room.outputIDs == selected else { continue }
            if let current, current.layout != .everywhere,
               !current.speakers.allSatisfy(result.room.speakers.contains) { continue }
            return layout
        }
        guard current?.layout != .everywhere, outputs.count > 1, outputs.allSatisfy({ $0.channels <= 2 }),
              current == nil || current?.layout == .stereo else { return nil }
        let zones = suggest(layout: .everywhere, source: source, outputs: outputs, saved: current)
        return zones.room.outputIDs == selected ? .everywhere : nil
    }

    public static func suggest(layout: RoomLayout, source: UUID, outputs: [Destination],
                               saved: ListeningRoom? = nil) -> RoomProposal {
        var candidates = [Candidate]()
        for output in outputs.filter({ !$0.isVirtual }).sorted(by: { $0.uid < $1.uid }) {
            let probs = names.predict(output.name)
            let terms = Set(ContextClassifier<Group>.tokens(output.name))
            let side: SpeakerChannelRole? = !terms.isDisjoint(with: ["left", "l", "fl", "sl", "rl"]) ? .left :
                !terms.isDisjoint(with: ["right", "r", "fr", "sr", "rr"]) ? .right : nil
            let height = !terms.isDisjoint(with: ["height", "heights", "ceiling", "overhead", "upfiring", "top"])
            let rear: Bool? = !terms.isDisjoint(with: ["back", "rear", "behind"]) ? true :
                !terms.isDisjoint(with: ["front", "screen"]) ? false : nil
            for index in 0..<output.channels {
                let label = output.map.role(for: index)
                candidates.append(.init(address: .init(output.id, index), label: label,
                                        known: output.labelled == true && label != nil, channels: output.channels,
                                        group: probs, side: side, height: height, rearHeight: rear))
            }
        }
        var result = RoomProposal(room: ListeningRoom(layout: layout, source: source), evidence: [:])
        if layout == .everywhere {
            for output in outputs where !output.isVirtual {
                let group = names.predict(output.name)
                if group[.sub, default: 0] > 0.55 || output.channels <= 2 && output.map.lfe != nil { continue }
                let remembered = saved?.speakers.filter {
                    $0.output == output.id && [.left, .right].contains($0.role) && (0..<output.channels).contains($0.channel)
                } ?? []
                for role in [SpeakerChannelRole.left, .right] {
                    let previous = remembered.first(where: { $0.role == role })
                    let pair = output.channels == 2 ? output.map.roles.first { $0.side == role } : nil
                    let side = pair.flatMap { output.map[$0] } ?? output.map[role]
                    guard let channel = previous?.channel ?? side ?? (output.channels == 1 && role == .left ? 0 : nil),
                          output.map.role(for: channel) != .lfe,
                          previous != nil || !remembered.contains(where: { $0.channel == channel }) else { continue }
                    let address = SpeakerAddress(output.id, channel)
                    result.room.assign(role, to: address)
                    result.evidence[address] = previous != nil ? .remembered : output.labelled == true ? .labelled : .check
                }
            }
            return result
        }
        let roles = layout.roles
        let mapping = roles.map { role in
            candidates.map { score($0, role: role, layout: layout, saved: saved) }
        }
        let choices = match(mapping.map { row in row.map(\.0) + Array(repeating: 0, count: roles.count) })
        for (i, column) in choices.enumerated() where candidates.indices.contains(column) {
            let chosen = candidates[column]
            guard mapping[i][column].0 > 0 else { continue }
            result.room.assign(roles[i], to: chosen.address)
            result.evidence[chosen.address] = mapping[i][column].1
        }
        return result
    }

    private static func group(_ role: SpeakerChannelRole, layout: RoomLayout) -> [Group] {
        switch role {
        case .left, .right, .wideLeft, .wideRight: [.front]
        case .leftSurround, .rightSurround: layout.roles.contains(.rearLeft) ? [.sides] : [.sides, .back]
        case .rearLeft, .rearRight: [.back]
        case .heightLeft, .heightRight, .backHeightLeft, .backHeightRight: [.overhead]
        case .lfe: [.sub]
        case .center: [.center]
        }
    }

    private static func score(_ c: Candidate, role: SpeakerChannelRole, layout: RoomLayout,
                              saved: ListeningRoom?) -> (Int, MappingEvidence) {
        // An Everywhere room has several equally valid front pairs. Its
        // duplicate roles are not a preference for any one theater position.
        if let saved, saved.layout != .everywhere,
           saved.speakers.contains(where: { $0.address == c.address && $0.role == role }) {
            return (10_000, .remembered)
        }
        // Never re-purpose a labelled LFE or send a full-band channel to a
        // named sub in order to fill a vacant position.
        if c.known && (c.channels > 2 || (c.label != .left && c.label != .right)) {
            return c.label == role ? (1_000, .labelled) : (-1, .check)
        }
        var probability = group(role, layout: layout).reduce(0.0) { $0 + c.group[$1, default: 0] }
        let strongest = c.group.values.max() ?? 0
        if c.group[.sub, default: 0] > 0.55 && role != .lfe { return (-1, .check) }
        if c.channels > 2 {
            if layout == .quad && c.channels == 4 {
                return layout.roles[c.address.channel] == role ? (250, .check) : (-1, .check)
            }
            if c.label == role { return (250, .check) }
            if c.label == .lfe || role == .lfe { return (-1, .check) }
            return (8, .check)
        }
        let isLeft: Bool? = role.side.map { $0 == .left }
        if c.height && layout != .stereo {
            let rear = role == .backHeightLeft || role == .backHeightRight
            guard role == .heightLeft || role == .heightRight || rear else { return (-1, .check) }
            if layout.roles.contains(.backHeightLeft), let expected = c.rearHeight, expected != rear { return (-1, .check) }
            probability = max(probability, 0.75)
        }
        let side = c.channels == 1 ? c.side : c.label
        if let isLeft, let side, (side == .left) != isLeft { return (-1, .check) }
        if role == .lfe && probability < 0.50 { return (-1, .check) }
        if c.channels == 2 && isLeft == nil && probability < 0.5 { return (-1, .check) }
        let exact = c.channels == 2 && c.label == role
        var value = exact ? 95 : c.channels == 1 && role == .center ? 73 : 30
        if c.channels == 1 && c.side != nil && isLeft != nil { value += 64 }
        value += Int(probability * 500)
        if strongest > 0.5 && probability < 0.20 { value -= 130 }
        if probability > 0.5 { return (value, .inferred) }
        return (value, exact && c.known ? .labelled : .check)
    }

    /// Rectangular Hungarian assignment, including a free "leave unassigned"
    /// column for each role. Matching all seats together avoids a greedy
    /// front pair consuming the only candidate for the rear of the room.
    private static func match(_ score: [[Int]]) -> [Int] {
        guard let first = score.first else { return [] }
        let n = score.count, m = first.count
        var u = [Int](repeating: 0, count: n + 1), v = [Int](repeating: 0, count: m + 1)
        var p = v, way = v
        for i in 1...n {
            p[0] = i
            var j0 = 0
            var minimum = [Int](repeating: Int.max, count: m + 1)
            var seen = [Bool](repeating: false, count: m + 1)
            repeat {
                seen[j0] = true
                let i0 = p[j0]
                var delta = Int.max, j1 = 0
                for j in 1...m where !seen[j] {
                    let cost = -score[i0 - 1][j - 1] - u[i0] - v[j]
                    if cost < minimum[j] { minimum[j] = cost; way[j] = j0 }
                    if minimum[j] < delta { delta = minimum[j]; j1 = j }
                }
                for j in 0...m {
                    if seen[j] { u[p[j]] += delta; v[j] -= delta }
                    else { minimum[j] -= delta }
                }
                j0 = j1
            } while p[j0] != 0
            repeat {
                let previous = way[j0]
                p[j0] = p[previous]
                j0 = previous
            } while j0 != 0
        }
        var result = [Int](repeating: -1, count: n)
        for j in 1...m where p[j] > 0 { result[p[j]-1] = j-1 }
        return result
    }
}
