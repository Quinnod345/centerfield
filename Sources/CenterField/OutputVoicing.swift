import CenterFieldCore

extension MixPreset {
    /// Pick actual channel roles. A stereo DAC driving the heights has no
    /// fronts, even though it still reports two channels to Core Audio.
    func voicedSettings(for map: SpeakerChannelMap) -> CenterMixSettings {
        var mix = MixPreset.flat.settings(for: map)
        func curve(_ id: String) -> Equalizer? { SoundPreset.named(id)?.eq }
        func tune(_ roles: [SpeakerChannelRole], _ id: String?, trim: Float) {
            for role in roles {
                guard let index = map[role], mix.channelControls.controls.indices.contains(index) else { continue }
                mix.channelControls.controls[index].gainDecibels = trim
                mix.channelControls.controls[index].equalizer = id.flatMap(curve)
            }
        }
        let sides: [SpeakerChannelRole] = [.leftSurround, .rightSurround, .rearLeft, .rearRight]
        let heights: [SpeakerChannelRole] = [.heightLeft, .heightRight, .backHeightLeft, .backHeightRight]
        switch self {
        case .cinema:
            tune([.left, .right], "screen", trim: 0)
            tune([.center], "dialog", trim: 0)
            tune(sides, "side", trim: -1)
            tune(heights, "height", trim: -1)
            tune([.lfe], "lfe", trim: -1)
        case .score:
            mix.equalizer = curve("score")
            tune(sides, "diffuse", trim: -1)
            tune([.lfe], nil, trim: -2)
        case .commentary:
            mix.equalizer = curve("live-game")
            mix.stereoCenterFocus = map.center == nil ? 0.14 : 0
            tune(sides + heights, nil, trim: -3)
            tune([.lfe], nil, trim: -4)
        case .lowImpact:
            tune([.lfe], "floor", trim: -7)
            tune([.left, .right], "counter", trim: 0)
            tune([.center], "whisper", trim: 0)
        case .overhead:
            tune(heights, "height", trim: 0)
            tune(sides, nil, trim: -1.5)
        case .surroundBed:
            tune(sides, "diffuse", trim: -2)
            tune(heights, "satellite", trim: -3)
        case .smallRoom:
            mix.equalizer = curve("small")
            mix.dryGain = 0.95
        case .nearField:
            mix.equalizer = curve("smooth")
            mix.dryGain = 0.9
        case .acoustic:
            tune([.left, .right], "acoustic", trim: 0)
            tune([.center], "soft-center", trim: 0)
            tune([.lfe], nil, trim: -3)
        case .lateStereo:
            mix.equalizer = curve("vinyl")
            mix.stereoCenterFocus = 0.08
            mix.dryGain = 0.8
        case .vocalCue:
            mix.equalizer = curve("soft-cue")
            mix.dryGain = 0.85
        case .conversation:
            mix.equalizer = curve("conference")
            mix.stereoCenterFocus = 0.12
            mix.dryGain = 0.9
        default:
            break
        }
        return mix
    }

    var purpose: String? {
        switch self {
        case .cinema: "Discrete dialogue, surrounds and effects"
        case .score: "Orchestral detail and softer surrounds"
        case .commentary: "Keep commentary above the crowd"
        case .lowImpact: "Tame floor vibration and keep voices clear"
        case .overhead: "Clearer heights above quieter surrounds"
        case .surroundBed: "A softer surround field"
        case .smallRoom: "Mid-bass for a small stereo pair"
        case .nearField: "Gentle balance for near-field monitors"
        case .acoustic: "Clear strings and a softer vocal"
        case .lateStereo: "Warm highs at a lower level"
        case .vocalCue: "A softer headphone feed for vocals"
        case .conversation: "Speech focus with less rumble"
        default: nil
        }
    }

    static func recommendations(context: SoundContext, curves: [SoundPreset], map: SpeakerChannelMap) -> [MixPreset] {
        let preferred: [Self] = switch context.family {
        case .speech: [.vocalCue, .conversation, .commentary]
        case .meeting: [.conversation, .commentary]
        case .headphones: [.vocalCue, .lateStereo]
        case .music: [.acoustic, .score, .lateStereo]
        case .theater, .dialogue: [.cinema, .lowImpact, .score, .commentary]
        case .surround: [.overhead, .surroundBed]
        case .compact: [.smallRoom, .lateStereo]
        case .sub: [.lowImpact]
        case .repair, .reference: [.nearField, .acoustic]
        }
        // A learned favourite can bring its matching full mix forward.
        // Keep the familiar six in their keyboard order in the next section.
        let tied: [String: Self] = [
            "soft-cue": .vocalCue, "conference": .conversation, "screen": .cinema, "score": .score,
            "acoustic": .acoustic, "vinyl": .lateStereo, "floor": .lowImpact, "height": .overhead,
            "diffuse": .surroundBed, "smooth": .nearField, "small": .smallRoom, "live-game": .commentary
        ]
        let favorite = curves.first.flatMap { tied[$0.id] }
        var list = favorite.map { [$0] } ?? []
        list += preferred
        if context.family != .sub { list += [.overhead, .cinema, .surroundBed] }
        var seen = Set<Self>()
        return Array(list.filter { $0.supported(on: map) && seen.insert($0).inserted }.prefix(2))
    }
}
