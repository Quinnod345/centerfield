import AppKit
import CenterFieldCore
import CoreAudio
import Foundation

enum OutputMixChoice: Equatable {
    case factory(MixPreset)
    case saved(UUID)
}

enum MixPreset: String, CaseIterable, Identifiable {
    case flat
    case centerBoost
    case dialogue
    case night
    case rearAir
    case frontWash
    case cinema, score, commentary, lowImpact, overhead, surroundBed
    case smallRoom, nearField, acoustic, lateStereo, vocalCue, conversation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat:
            "Flat"
        case .centerBoost:
            "Center Boost"
        case .dialogue:
            "Dialogue"
        case .night:
            "Night"
        case .rearAir:
            "Rear Air"
        case .frontWash:
            "Front Wash"
        case .cinema: "Screening room"
        case .score: "Orchestra"
        case .commentary: "Play by play"
        case .lowImpact: "Quiet floor"
        case .overhead: "Overhead detail"
        case .surroundBed: "Soft rears"
        case .smallRoom: "Bookshelf"
        case .nearField: "Near field"
        case .acoustic: "Live session"
        case .lateStereo: "After hours"
        case .vocalCue: "Singer’s cue"
        case .conversation: "Video call"
        }
    }

    var systemImage: String {
        switch self {
        case .flat:
            "line.horizontal.3"
        case .centerBoost:
            "scope"
        case .dialogue:
            "quote.bubble"
        case .night:
            "moon.zzz"
        case .rearAir:
            "hifispeaker.2"
        case .frontWash:
            "arrow.triangle.branch"
        case .cinema: "film"
        case .score: "music.note.list"
        case .commentary: "sportscourt"
        case .lowImpact: "speaker.wave.1"
        case .overhead: "arrow.up.left.and.arrow.up.right"
        case .surroundBed: "hifispeaker.2"
        case .smallRoom: "hifispeaker"
        case .nearField: "waveform"
        case .acoustic: "guitars"
        case .lateStereo: "moon"
        case .vocalCue: "headphones"
        case .conversation: "video"
        }
    }

    func settings(for map: SpeakerChannelMap) -> CenterMixSettings {
        var next = CenterMixSettings(channelControls: .init(channelCount: map.channelCount))
        switch self {
        case .flat:
            next.centerSend = 0
            next.dryGain = 1
            next.stereoCenterFocus = 0
            next.centerBassGuardHz = 0
        case .centerBoost:
            next.centerSend = 3.4
            next.dryGain = 0.9
            next.stereoCenterFocus = 0.35
            next.centerBassGuardHz = 140
            setGain(4, for: map.center, in: &next.channelControls)
            setGain(-3, for: map.lfe, in: &next.channelControls)
        case .dialogue:
            next.centerSend = 1.4
            next.dryGain = 0.95
            next.stereoCenterFocus = 0.25
            next.centerBassGuardHz = 120
            setGain(3, for: map.center, in: &next.channelControls)
            setGain(-2, for: map.lfe, in: &next.channelControls)
            setGain(-1.5, for: map.leftSurround, in: &next.channelControls)
            setGain(-1.5, for: map.rightSurround, in: &next.channelControls)
        case .night:
            next.centerSend = 1.0
            next.dryGain = 0.85
            next.stereoCenterFocus = 0.2
            next.centerBassGuardHz = 160
            setGain(2, for: map.center, in: &next.channelControls)
            setGain(-10, for: map.lfe, in: &next.channelControls)
            setGain(-4, for: map.leftSurround, in: &next.channelControls)
            setGain(-4, for: map.rightSurround, in: &next.channelControls)
        case .rearAir:
            next.centerSend = 0.75
            next.dryGain = 1
            next.stereoCenterFocus = 0.15
            next.centerBassGuardHz = 100
            setGain(1, for: map.center, in: &next.channelControls)
            setGain(-2, for: map.lfe, in: &next.channelControls)
            setGain(3, for: map.leftSurround, in: &next.channelControls)
            setGain(3, for: map.rightSurround, in: &next.channelControls)
            addBridge(from: map.left, to: map.leftSurround, gainDecibels: -20, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.right, to: map.rightSurround, gainDecibels: -20, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.center, to: map.leftSurround, gainDecibels: -28, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.center, to: map.rightSurround, gainDecibels: -28, count: map.channelCount, in: &next.channelSends)
        case .frontWash:
            next.centerSend = 0.65
            next.dryGain = 1
            next.stereoCenterFocus = 0.15
            next.centerBassGuardHz = 110
            addBridge(from: map.left, to: map.leftSurround, gainDecibels: -14, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.right, to: map.rightSurround, gainDecibels: -14, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.left, to: map.rightSurround, gainDecibels: -24, count: map.channelCount, in: &next.channelSends)
            addBridge(from: map.right, to: map.leftSurround, gainDecibels: -24, count: map.channelCount, in: &next.channelSends)
        default:
            return voicedSettings(for: map)
        }

        // Keep the original routing and level presets, with the curve on
        // the stage it describes. Never replace physical room alignment.
        switch self {
        case .centerBoost, .dialogue:
            let curve = SoundPreset.named(self == .dialogue ? "dialog" : "soft-center")?.eq
            if let center = map.center, next.channelControls.controls.indices.contains(center) {
                next.channelControls.controls[center].equalizer = curve
            } else { next.equalizer = curve }
        case .night: next.equalizer = SoundPreset.named("apartment")?.eq
        case .rearAir, .frontWash:
            for i in next.channelSends.sends.indices {
                next.channelSends.sends[i].equalizer = SoundPreset.named(self == .rearAir ? "side" : "diffuse")?.eq
            }
        default: break
        }
        return next
    }

    func supported(on map: SpeakerChannelMap) -> Bool {
        switch self {
        case .rearAir, .frontWash: map.leftSurround != nil && map.rightSurround != nil && map.left != nil && map.right != nil
        case .overhead: map[.heightLeft] != nil && map[.heightRight] != nil
        case .surroundBed: map.leftSurround != nil && map.rightSurround != nil
        case .cinema: map.center != nil && map.left != nil && map.right != nil
        case .lowImpact: map.lfe != nil
        case .vocalCue, .smallRoom, .lateStereo, .nearField, .conversation:
            map.channelCount == 2 && map.left != nil && map.right != nil
        case .score, .acoustic, .commentary: map.left != nil && map.right != nil
        case .flat: true
        default: map.center != nil || map.left != nil && map.right != nil
        }
    }

    private func setGain(_ gainDecibels: Float, for channelIndex: Int?, in controls: inout ChannelControlSet) {
        guard let channelIndex else { return }
        guard let index = controls.controls.firstIndex(where: { $0.channelIndex == channelIndex }) else {
            return
        }
        controls.controls[index].gainDecibels = gainDecibels
    }

    private func addBridge(
        from sourceChannel: Int?,
        to destinationChannel: Int?,
        gainDecibels: Float,
        count: Int,
        in sends: inout ChannelSendSet
    ) {
        guard let sourceChannel, let destinationChannel else { return }
        sends.append(
            ChannelSend(
                sourceChannel: sourceChannel,
                destinationChannel: destinationChannel,
                gainDecibels: gainDecibels
            ),
            channelCount: count
        )
    }
}

extension CenterMixSettings {
    /// Fresh sends get new IDs on every application. A checkmark reflects the sound.
    func matches(_ other: Self) -> Bool {
        var normalized = other
        let a = channelSends.sends
        let b = other.channelSends.sends
        normalized.channelSends = channelSends
        return normalized == self && a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.sourceChannel == y.sourceChannel && x.destinationChannel == y.destinationChannel &&
                x.highPassHz == y.highPassHz && x.equalizer == y.equalizer && x.gainDecibels == y.gainDecibels && x.isEnabled == y.isEnabled
        }
    }

    /// Warn about a change that is easy to miss in a compact preset name.
    /// Evaluate it without applying the mix or sending anything to the engine.
    func preview(replacing current: Self) -> String {
        if matches(current) { return "Matches the current mix" }
        let from = current.channelSends.sends.count
        let to = channelSends.sends.count
        if from > 0 && to == 0 { return "Removes \(from) \(from == 1 ? "send" : "sends") · Undo with ⌘Z" }
        if current.hardLimit && !hardLimit { return "Turns off the limiter · Undo with ⌘Z" }
        var onlySends = current
        onlySends.channelSends = channelSends
        if !onlySends.matches(current) {
            if from == 0 { return "Adds \(to) \(to == 1 ? "send" : "sends") · Undo with ⌘Z" }
            return "Replaces \(from) \(from == 1 ? "send" : "sends") with \(to) · Undo with ⌘Z"
        }
        if current.channelControls.controls.contains(where: { $0.isSoloed || $0.isMuted }),
           !channelControls.controls.contains(where: { $0.isSoloed || $0.isMuted }) {
            return "Clears channel mutes and solos · Undo with ⌘Z"
        }
        return "Applies to this output · Undo with ⌘Z"
    }

    var eqCount: Int {
        (equalizer?.active == true ? 1 : 0) +
        channelControls.controls.filter { $0.equalizer?.active == true }.count +
        channelSends.sends.filter { $0.equalizer?.active == true }.count
    }

    func presetDetail(for map: SpeakerChannelMap) -> String {
        let front = "Front \(Int((dryGain * 100).rounded()))%"
        if map.center != nil {
            let center = centerSend > 0 ? String(format: "Center %.2f×", centerSend) : "Center fill off"
            return "\(center)  ·  \(front)  ·  Filter \(Ink.hz(centerBassGuardHz))"
        }
        if map.channelCount == 2 {
            return "\(front)  ·  Dialogue \(Int((stereoCenterFocus * 100).rounded()))%"
        }
        return "\(front)  ·  \(map.channelCount) channels"
    }
}


extension CenterFieldViewModel {
    var processingSummary: String {
        var parts: [String] = []
        if settings.eqCount > 0 { parts.append("\(settings.eqCount) active EQ") }
        if hasMappedCenter {
            parts.append(settings.centerSend > 0 ? String(format: "Dialogue to center %.2f×", settings.centerSend) : "Center fill off")
            if settings.centerBassGuardHz >= 1 { parts.append("Center bass filter \(Int(settings.centerBassGuardHz)) Hz") }
            if !settings.preserveExistingCenter { parts.append("Original center replaced") }
        } else if currentOutputChannelCount == 2 {
            parts.append(settings.stereoCenterFocus > 0 ? "Stereo dialogue focus" : "Stereo focus off")
        }
        let enabled = settings.channelSends.sends.filter(\.isEnabled).count
        parts.append("\(enabled) added route\(enabled == 1 ? "" : "s")")
        if settings.dryGain != 1 { parts.append(String(format: "Front level %.0f%%", settings.dryGain * 100)) }
        let muted = settings.channelControls.controls.filter(\.isMuted).count
        let soloed = settings.channelControls.controls.filter(\.isSoloed).count
        if muted > 0 { parts.append("\(muted) muted") }
        if soloed > 0 { parts.append("\(soloed) soloed") }
        parts.append(settings.hardLimit ? "Limiter on" : "Limiter off")
        return parts.joined(separator: " · ")
    }

    /// A saved mix can sound exactly like a factory preset. Keep the chosen
    /// name on this output while its settings match, including after Undo.
    func matchingMix(for output: Destination) -> OutputMixChoice? {
        func matches(_ mix: SavedScene) -> Bool {
            mix.settings.transferred(from: mix.speakerMap, to: field.speakerLayout(output)).matches(output.settings)
        }
        switch preferredMix[output.id] {
        case .saved(let id):
            if let saved = document.mixes.first(where: { $0.id == id }), matches(saved) { return .saved(id) }
        case .factory(let preset):
            if preset.settings(for: field.speakerLayout(output)).matches(output.settings) { return .factory(preset) }
        case nil: break
        }
        if let preset = MixPreset.allCases.first(where: { $0.supported(on: field.speakerLayout(output)) && $0.settings(for: field.speakerLayout(output)).matches(output.settings) }) {
            return .factory(preset)
        }
        return document.mixes.first(where: { matches($0) }).map { .saved($0.id) }
    }

    func applyPreset(_ preset: MixPreset) {
        stopChannelTest()
        let next = preset.settings(for: currentSpeakerMap)
        if let dest = selectedOutput {
            preferredMix[dest.id] = .factory(preset)
            changeOutput(dest.id) { $0.settings = next }
        } else {
            settings = next
        }
        status = "Applied \(preset.title)."
    }

    /// Group membership comes from speaker roles, never assumed channel order.
    var groupRouteSuggestions: [GroupRouteSuggestion] {
        let map = currentSpeakerMap
        let front = [map.left, map.right].compactMap { $0 }
        let surround = [map.leftSurround, map.rightSurround].compactMap { $0 }
        let center = [map.center].compactMap { $0 }
        var suggestions: [GroupRouteSuggestion] = []
        if front.count == 2 && surround.count == 2 {
            suggestions.append(.init(id: "front-surround", title: "Front pair to surrounds", sources: front, destinations: surround, highPassHz: 100))
            suggestions.append(.init(id: "surround-front", title: "Surround pair to fronts", sources: surround, destinations: front, highPassHz: 0))
        }
        if front.count == 2 && center.count == 1 {
            suggestions.append(.init(id: "center-front", title: "Center to front pair", sources: center, destinations: front, highPassHz: 0))
        }
        return suggestions
    }

    func addGroupRoute(_ suggestion: GroupRouteSuggestion) {
        let connections = suggestion.connections
        do {
            let previousCount = settings.channelSends.sends.count
            let next = try settings.channelSends.adding(
                connections: connections,
                channelCount: currentOutputChannelCount,
                gainDecibels: -18,
                highPassHz: suggestion.highPassHz
            )
            let added = next.sends.count - previousCount
            if added == 0 {
                status = "These routes already exist. Their levels and filters were kept."
            } else {
                settings.channelSends = next
                status = "Added \(added) route\(added == 1 ? "" : "s"): \(suggestion.title), at -18 dB."
            }
        } catch {
            status = error.localizedDescription
        }
    }
}
