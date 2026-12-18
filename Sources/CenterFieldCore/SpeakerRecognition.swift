import CryptoKit
import Foundation

/// Coarse, level-independent energy of early reflections. Each byte describes
/// one third of a millisecond after the direct peak. No phase, absolute arrival,
/// original samples or microphone identifiers go into this vector.
struct ReflectionProfile: Codable, Equatable, Sendable {
    static let count = 120
    static let framesPerBin = 16
    static func window(after lag: Int) -> Range<Int> {
        let start = lag + 36
        return start..<(start + count * framesPerBin)
    }
    let energy: Data

    var valid: Bool { energy.count == Self.count && energy.contains { $0 > 0 } }

    static func extract(_ up: [Float], _ down: [Float], lag: Int) -> Self? {
        let frames = window(after: lag)
        guard lag >= 0, frames.upperBound < min(up.count, down.count) else { return nil }
        let peak = min(abs(up[lag]), abs(down[lag]))
        guard peak.isFinite, peak > 1e-8 else { return nil }
        var bins = [Float](repeating: 0, count: count)
        var differences = bins
        // Differencing suppresses the broad low-frequency autocorrelation
        // of the sweep. Keep an echo only where the two chirps agree.
        for i in frames {
            let a = up[i + 1] - up[i - 1]
            let b = down[i + 1] - down[i - 1]
            let k = (i - frames.lowerBound) / framesPerBin
            differences[k] = max(differences[k], abs(a - b) / peak)
            guard a * b > 0 else { continue }
            bins[k] = max(bins[k], min(abs(a), abs(b)) / peak)
        }
        // Dense, quiet reflections can fill every bin in a treated room.
        // Estimate noise from disagreement between the opposite sweeps. Keep
        // the repeatable detail above the diffuse background in both passes.
        let background = bins.sorted()[count / 2]
        let disagreement = differences.sorted()[count / 2]
        let cutoff = max(0.012, 0.5 * background, 1.5 * disagreement)
        let values = bins.map { max(0, $0 - cutoff) }
        guard values.max() ?? 0 > 0.023, values.filter({ $0 > 0.008 }).count >= 3 else { return nil }
        var compressed = Data(capacity: count)
        for i in values.indices {
            let before = i > 0 ? values[i - 1] : 0
            let after = i + 1 < count ? values[i + 1] : 0
            let strength = values[i] + 0.45 * (before + after)
            compressed.append(UInt8(min(255, (strength * 1100).rounded())))
        }
        return Self(energy: compressed)
    }

    // Local contrast rejects the slow decay shared by two speakers in
    // the same room. Keep the signed peaks and gaps between echoes.
    private var contrast: [Double] {
        // Compress the strongest wall and floor returns. Otherwise two seats
        // with a similar direct-to-floor distance can mask the other walls.
        let bins = energy.map { sqrt(Double($0)) }
        var sum = bins.prefix(4).reduce(0, +)
        var result = [Double]()
        for i in bins.indices {
            if i >= 5 { sum -= bins[i - 5] }
            if i + 4 < bins.count { sum += bins[i + 4] }
            let count = min(i + 5, bins.count) - max(i - 4, 0)
            result.append(bins[i] - sum / Double(count))
        }
        return result
    }

    func similarity(to other: Self) -> Double {
        guard valid, other.valid else { return 0 }
        var aa = 0.0, bb = 0.0, ab = 0.0
        for (a, b) in zip(contrast, other.contrast) {
            aa += a * a
            bb += b * b
            ab += a * b
        }
        return ab / sqrt(max(1, aa * bb))
    }
}

public struct RoomScan: Sendable {
    public let timing: TimingPlan
    let microphone: String
    let profiles: [SpeakerAddress: ReflectionProfile]

    static func identifier(_ input: InputDevice, channel: Int) -> String {
        let position: String
        if let map = input.speakerMap, map.isComplete, map.channelCount == input.channels,
           let role = map.role(for: channel) {
            position = "role:\(role.rawValue)"
        } else {
            position = "port:\(channel)/\(input.channels)"
        }
        let bytes = Data("\(input.uid)\u{0}\(position)".utf8)
        return Data(SHA256.hash(data: bytes).prefix(16)).base64EncodedString()
    }
}

public struct SpeakerRepair: Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        public let role: SpeakerChannelRole
        public let from: SpeakerAddress
        public let to: SpeakerAddress
    }
    public let moves: [Move]

    public func applying(to room: ListeningRoom) throws -> ListeningRoom {
        guard !moves.isEmpty, Set(moves.map(\.from)) == Set(moves.map(\.to)),
              Set(moves.map(\.from)).count == moves.count else {
            throw FieldError("The speaker change is incomplete. Check the room again.")
        }
        var result = room
        for move in moves {
            guard move.role != .lfe, move.from.output == move.to.output,
                  let i = room.speakers.firstIndex(where: { $0.role == move.role && $0.address == move.from }) else {
                throw FieldError("The speaker positions changed. Measure this room again.")
            }
            result.speakers[i].address = move.to
        }
        return result
    }

    /// Follow the speaker through the *live* mix. Keep the HAL map intact for
    /// future labelled reconnects. The measurement supplies fresh timing at
    /// the actual physical channel, so no timing permutation is needed here.
    public func moveControls(in field: inout Field) throws {
        for (id, changes) in Dictionary(grouping: moves, by: { $0.from.output }) {
            guard let i = field.outputs.firstIndex(where: { $0.id == id }) else { continue }
            let width = field.outputs[i].channels
            var order = Array(0..<width)
            for change in changes {
                guard order.indices.contains(change.from.channel), order.indices.contains(change.to.channel),
                      change.to.output == id else { throw FieldError("The receiver changed. Measure again.") }
                order[change.from.channel] = change.to.channel
            }
            guard let permutation = SpeakerPermutation(indices: order) else {
                throw FieldError("The channel order is incomplete.")
            }
            field.outputs[i].settings = permutation.settings(field.outputs[i].settings)
            field.movePathDestinations(output: id, by: permutation)
        }
    }
}

public enum SpeakerComparison: Sendable, Equatable {
    case matched, uncertain, otherMicrophone, changedLayout, moved(SpeakerRepair)
}

/// One locally learned example per confirmed speaker position. A nearest
/// neighbour counts only when it is mutual, distinct in both directions and
/// part of a complete permutation of a single physical output.
public struct SpeakerReference: Equatable, Codable, Sendable {
    struct Example: Codable, Equatable, Sendable {
        let output: UUID
        let role: SpeakerChannelRole
        let profile: ReflectionProfile
    }
    private let microphone: String
    private let examples: [Example]

    public var count: Int { examples.count }

    public func originalMicrophone(in inventory: Inventory) -> RoomMicrophone? {
        let matches = inventory.measurementInputs.compactMap { RoomMicrophone.find(microphone, on: $0) }
        return matches.count == 1 ? matches[0] : nil
    }

    static func eligible(_ room: ListeningRoom) -> [RoomSpeaker] {
        let full = room.speakers.filter { $0.role != .lfe }
        let groups = Dictionary(grouping: full, by: \.output)
        return full.filter { (groups[$0.output]?.count ?? 0) > 1 }
    }

    public static func canLearn(_ room: ListeningRoom) -> Bool { !eligible(room).isEmpty }

    func fits(_ room: ListeningRoom) -> Bool {
        let speakers = Self.eligible(room)
        guard microphone.utf8.count == 24, !examples.isEmpty, examples.count == speakers.count else { return false }
        return speakers.allSatisfy { speaker in
            examples.contains { $0.output == speaker.output && $0.role == speaker.role && $0.profile.valid }
        }
    }

    public init?(room: ListeningRoom, scan: RoomScan) {
        let speakers = Self.eligible(room)
        microphone = scan.microphone
        examples = speakers.compactMap { speaker in
            guard let profile = scan.profiles[speaker.address] else { return nil }
            return Example(output: speaker.output, role: speaker.role, profile: profile)
        }
        guard fits(room), compare(room: room, scan: scan) == .matched else { return nil }
    }

    public func compare(room: ListeningRoom, scan: RoomScan) -> SpeakerComparison {
        guard microphone == scan.microphone else { return .otherMicrophone }
        guard fits(room) else { return .changedLayout }
        let speakers = Self.eligible(room)
        var moves = [SpeakerRepair.Move]()
        for device in Set(speakers.map(\.output)).sorted(by: { $0.uuidString < $1.uuidString }) {
            let positions = speakers.filter { $0.output == device }
            let prior = positions.compactMap { speaker in
                examples.first { $0.output == device && $0.role == speaker.role }?.profile
            }
            let current = positions.compactMap { scan.profiles[$0.address] }
            guard current.count == positions.count, prior.count == positions.count else { return .uncertain }
            let scores = prior.map { saved in current.map { saved.similarity(to: $0) } }
            for i in positions.indices {
                let row = scores[i]
                guard let best = row.max(), let j = row.firstIndex(of: best), best >= 0.89,
                      positions.indices.allSatisfy({ $0 == j || best - row[$0] >= 0.16 }),
                      positions.indices.allSatisfy({ $0 == i || best - scores[$0][j] >= 0.16 }) else { return .uncertain }
                if i != j {
                    moves.append(.init(role: positions[i].role, from: positions[i].address, to: positions[j].address))
                }
            }
        }
        return moves.isEmpty ? .matched : .moved(.init(moves: moves))
    }
}
