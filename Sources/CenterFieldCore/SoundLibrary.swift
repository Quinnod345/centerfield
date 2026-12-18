import Foundation

public enum SoundFamily: String, CaseIterable, Codable, Sendable {
    case speech, meeting, music, theater, dialogue, headphones, compact, sub, surround, repair, reference

    public var title: String {
        switch self {
        case .speech: "Voice"
        case .meeting: "Calls"
        case .music: "Music"
        case .theater: "Cinema"
        case .dialogue: "Dialogue"
        case .headphones: "Headphones"
        case .compact: "Small speakers"
        case .sub: "Subwoofer"
        case .surround: "Surrounds"
        case .repair: "Cleanup"
        case .reference: "Studio"
        }
    }
}

public struct SoundPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let detail: String
    public let family: SoundFamily
    public let eq: Equalizer

    private init(_ id: String, _ name: String, _ family: SoundFamily, _ detail: String, _ bands: [EQBand]) {
        self.id = id
        self.name = name
        self.family = family
        self.detail = detail
        var recipe = Equalizer(bands)
        let response = recipe.response()
        let peak = (0...240).reduce(0.0) { best, index in
            max(best, response.decibels(at: 20 * pow(1000, Double(index) / 240)))
        }
        // A positive EQ curve should arrive with its own headroom.
        recipe.preampDB = -ceil(max(0, peak - 0.001) * 2) / 2
        eq = recipe
    }

    public static let all: [Self] = [
        .init("spoken", "Spoken word", .speech, "Cut stand noise and bring consonants forward.",
              [.init(.lowCut, 72), .init(.bell, 250, -2.8, 1.2), .init(.bell, 3_200, 2, 0.85), .init(.highShelf, 10_000, 0.8)]),
        .init("proximity", "Close mic", .speech, "Reduce the bass buildup right against a mic.",
              [.init(.lowCut, 58), .init(.lowShelf, 175, -4.5), .init(.bell, 430, -1.5, 1.6), .init(.bell, 2_700, 1.2)]),
        .init("chest", "More body", .speech, "Give a thin voice some weight below 200 Hz.",
              [.init(.lowCut, 60), .init(.bell, 155, 2.5, 0.92), .init(.bell, 920, -1.4, 1.4), .init(.highShelf, 8_200, 1)]),
        .init("esses", "Softer esses", .speech, "Tame a bright, sibilant microphone.",
              [.init(.bell, 5_500, -2, 1.7), .init(.bell, 7_800, -3.5, 2.5), .init(.highShelf, 12_000, -1)]),
        .init("host", "Radio host", .speech, "Low-mid warmth with a clear, present top.",
              [.init(.lowCut, 55), .init(.bell, 135, 2, 1.1), .init(.bell, 320, -2, 1.25), .init(.bell, 4_200, 2.6), .init(.highShelf, 9_700, -1.4)]),

        .init("conference", "Clear call", .meeting, "Focus on speech and trim distant rumble.",
              [.init(.lowCut, 115), .init(.bell, 380, -2, 1), .init(.bell, 2_200, 2.2), .init(.highCut, 11_000)]),
        .init("speakerphone", "Speakerphone", .meeting, "Smooth out a boxy conference speaker.",
              [.init(.lowCut, 145), .init(.bell, 620, -3.5, 1.6), .init(.bell, 3_700, -1.7), .init(.highCut, 9_500)]),
        .init("remote", "Distant guest", .meeting, "Pull up the speech range on a remote feed.",
              [.init(.lowShelf, 210, -3.5), .init(.bell, 1_500, 2.5, 0.8), .init(.bell, 3_400, 1.3), .init(.highShelf, 8_200, -3)]),
        .init("comfort", "Long meeting", .meeting, "Take the edge off hours of talking.",
              [.init(.lowCut, 90), .init(.bell, 2_900, -2.2, 1.4), .init(.highShelf, 5_500, -3)]),

        .init("full-range", "Full range", .music, "A shallow smile with room for the vocal.",
              [.init(.lowShelf, 95, 2.5), .init(.bell, 310, -1.2, 0.85), .init(.highShelf, 8_500, 1.8)]),
        .init("acoustic", "Acoustic", .music, "More string detail without extra boom.",
              [.init(.lowShelf, 85, -1), .init(.bell, 195, -1.6, 1), .init(.bell, 2_800, 1.25, 0.82), .init(.highShelf, 11_500, 1.4)]),
        .init("kick", "Kick and bass", .music, "Separate the low fundamental from muddy mids.",
              [.init(.lowCut, 28), .init(.bell, 65, 3.5, 1.15), .init(.bell, 230, -2.4, 1.3), .init(.bell, 3_200, 1.4, 1.1)]),
        .init("vinyl", "Soft top", .music, "Warm low mids and a relaxed high shelf.",
              [.init(.lowCut, 25), .init(.bell, 165, 1.65), .init(.highShelf, 6_800, -2.6)]),
        .init("piano", "Piano", .music, "Clarity in the middle register.",
              [.init(.lowShelf, 68, -1.5), .init(.bell, 420, -1, 1.6), .init(.bell, 1_900, 1.8, 1), .init(.highShelf, 7_600, 0.75)]),

        .init("screen", "Big screen", .theater, "Weight down low and a clear center image.",
              [.init(.lowShelf, 72, 2), .init(.bell, 300, -1.6, 1.2), .init(.bell, 2_300, 1.8), .init(.highShelf, 12_500, -1)]),
        .init("apartment", "Apartment night", .theater, "Keep voices while cutting deep effects.",
              [.init(.lowCut, 47), .init(.lowShelf, 130, -6.5), .init(.bell, 2_100, 1.85, 0.85), .init(.highShelf, 7_500, -2)]),
        .init("score", "Film score", .theater, "A little more weight and air for orchestral music.",
              [.init(.lowShelf, 75, 1.7), .init(.bell, 510, -1.25, 1.2), .init(.bell, 3_500, -0.85), .init(.highShelf, 9_700, 1.7)]),
        .init("live-game", "Stadium", .theater, "Make commentary distinct from the crowd.",
              [.init(.lowCut, 48), .init(.bell, 420, -2.2, 1.2), .init(.bell, 1_900, 2.2), .init(.highShelf, 7_300, -1.2)]),

        .init("dialog", "Center clarity", .dialogue, "Focus the center channel on words.",
              [.init(.lowShelf, 155, -2.1), .init(.bell, 380, -2, 1.2), .init(.bell, 2_600, 2.4, 0.9), .init(.bell, 6_100, -1.1, 1.9)]),
        .init("whisper", "Quiet dialogue", .dialogue, "Lift soft speech without lifting the bass.",
              [.init(.lowCut, 72), .init(.bell, 1_240, 1.35), .init(.bell, 3_300, 2.3), .init(.highShelf, 8_000, -1.7)]),
        .init("soft-center", "Gentle center", .dialogue, "Reduce the bite of a bright center speaker.",
              [.init(.bell, 240, 1, 0.89), .init(.bell, 3_700, -2.8, 1.1), .init(.highShelf, 8_500, -1.4)]),
        .init("news", "News desk", .dialogue, "Cut low noise and keep the presenter close.",
              [.init(.lowCut, 98), .init(.bell, 200, -1), .init(.bell, 1_700, 1.7), .init(.highCut, 14_000)]),

        .init("phones", "Long listen", .headphones, "Shave the upper mids on bright headphones.",
              [.init(.lowShelf, 100, 1.5), .init(.bell, 3_100, -2.2, 1.1), .init(.highShelf, 9_000, -1.7)]),
        .init("seal", "Light seal", .headphones, "Restore a little bass on a loose fit.",
              [.init(.lowShelf, 105, 3.2), .init(.bell, 265, -1.1, 1.3)]),
        .init("sealed", "Closed back", .headphones, "Open up the sound of bass-heavy headphones.",
              [.init(.lowShelf, 180, -2.2), .init(.bell, 640, -1.4, 1.7), .init(.highShelf, 8_700, 1.5)]),
        .init("soft-cue", "Vocal cue", .headphones, "A warm headphone feed for recording vocals.",
              [.init(.lowCut, 65), .init(.bell, 175, 1.3), .init(.bell, 2_300, 1.65), .init(.highShelf, 6_300, -2.8)]),

        .init("small", "Small speakers", .compact, "Trade sub-bass for usable mid-bass.",
              [.init(.lowCut, 82), .init(.bell, 158, 2.4, 1.1), .init(.bell, 530, -1.6, 1.2), .init(.highShelf, 7_600, -0.75)]),
        .init("laptop", "Laptop", .compact, "Round out thin speakers and soften glare.",
              [.init(.lowCut, 95), .init(.bell, 215, 1.8), .init(.bell, 3_800, -2.1, 1.3)]),
        .init("counter", "On a shelf", .compact, "Ease the low-mid buildup next to a wall.",
              [.init(.lowShelf, 165, -3), .init(.bell, 270, -1.6, 1.55), .init(.bell, 1_800, 1)]),
        .init("kitchen", "Hard surfaces", .compact, "Calm high reflections in a bright room.",
              [.init(.bell, 2_500, -1.5), .init(.highShelf, 5_900, -3.8)]),

        .init("sub80", "Sub · 80 Hz", .sub, "24 dB per octave low-pass for a bass send.",
              [.init(.highCut, 80), .init(.highCut, 80)]),
        .init("sub60", "Sub · 60 Hz", .sub, "Cross lower to meet large front speakers.",
              [.init(.highCut, 60), .init(.highCut, 60)]),
        .init("sub100", "Sub · 100 Hz", .sub, "A higher handoff for smaller satellites.",
              [.init(.highCut, 100), .init(.highCut, 100)]),
        .init("lfe", "LFE · 120 Hz", .sub, "Roll off above the dedicated effects band.",
              [.init(.highCut, 120), .init(.highCut, 120)]),
        .init("resonance", "Bass resonance", .sub, "Start at 55 Hz and drag to the room’s peak.",
              [.init(.bell, 55, -4, 4.5), .init(.bell, 110, -1.8, 3)]),
        .init("floor", "Less floor shake", .sub, "Reduce the lowest octave without losing impact.",
              [.init(.lowCut, 33), .init(.lowShelf, 58, -4)]),

        .init("side", "Surround detail", .surround, "Keep room cues clear of the front bass.",
              [.init(.lowCut, 92), .init(.bell, 310, -1.6, 1.1), .init(.highShelf, 6_200, 1.5)]),
        .init("height", "Height pair", .surround, "Trim bass and lift overhead detail.",
              [.init(.lowCut, 132), .init(.bell, 2_000, -1), .init(.highShelf, 7_400, 2)]),
        .init("diffuse", "Soft surrounds", .surround, "Make rear speakers less localizable.",
              [.init(.lowCut, 85), .init(.bell, 2_700, -2.8), .init(.highShelf, 7_100, -3)]),
        .init("satellite", "Small satellite", .surround, "A steep 100 Hz cut for compact surrounds.",
              [.init(.lowCut, 100), .init(.lowCut, 100), .init(.bell, 460, -1.25, 1.5)]),

        .init("hum60", "60 Hz hum", .repair, "Notch 60 Hz and its first two harmonics.",
              [.init(.notch, 60, 0, 16), .init(.notch, 120, 0, 16), .init(.notch, 180, 0, 16)]),
        .init("hum50", "50 Hz hum", .repair, "Notch 50 Hz and its first two harmonics.",
              [.init(.notch, 50, 0, 16), .init(.notch, 100, 0, 16), .init(.notch, 150, 0, 16)]),
        .init("rumble", "Rumble cut", .repair, "Remove handling noise below 70 Hz.",
              [.init(.lowCut, 70), .init(.lowCut, 70)]),
        .init("hiss", "Tape hiss", .repair, "Ease a steady high-frequency hiss.",
              [.init(.highShelf, 6_000, -3), .init(.highCut, 13_500)]),
        .init("box", "Boxy room", .repair, "Pull down a hollow midrange resonance.",
              [.init(.bell, 380, -3.5, 2), .init(.bell, 750, -1.5, 1.8)]),

        .init("smooth", "Gentle balance", .reference, "A subtle tilt for everyday listening.",
              [.init(.lowShelf, 115, 0.9), .init(.bell, 465, -0.65), .init(.highShelf, 7_200, -0.8)]),
        .init("translation", "Midrange check", .reference, "Isolate what survives on a tiny speaker.",
              [.init(.lowCut, 225), .init(.highCut, 4_600)]),
        .init("bass-check", "Low-end check", .reference, "Hear kick and bass without the rest of the mix.",
              [.init(.highCut, 180), .init(.highCut, 180)]),
        .init("clarify", "Open mids", .reference, "A gentle dip where dense mixes build up.",
              [.init(.bell, 275, -1.5), .init(.bell, 2_600, 0.9, 0.8), .init(.highShelf, 11_000, 0.7)])
    ]

    public static func named(_ id: String) -> Self? { all.first { $0.id == id } }
}
