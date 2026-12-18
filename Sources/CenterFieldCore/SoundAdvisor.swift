import Foundation

public struct SavedTone: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var eq: Equalizer

    public init(id: UUID = UUID(), name: String, eq: Equalizer) {
        self.id = id
        self.name = name
        self.eq = eq
    }
}

public struct SoundChoice: Equatable, Codable, Sendable {
    public let presetID: String
    public let family: SoundFamily
    public let role: SpeakerChannelRole?
    public let transport: AudioTransport?
    public let stage: String

    public init(_ preset: SoundPreset, for context: SoundContext) {
        presetID = preset.id
        family = context.family
        role = context.role
        transport = context.transport
        stage = context.stage
    }
}

public struct ToneLibrary: Equatable, Codable, Sendable {
    public var saved: [SavedTone] = []
    public var choices: [SoundChoice] = []

    public init() {}
    public mutating func learn(_ choice: SoundChoice) {
        choices.append(choice)
        choices = Array(choices.suffix(48))
    }
}

public struct SoundContext: Equatable, Sendable {
    public let family: SoundFamily
    public let role: SpeakerChannelRole?
    public let transport: AudioTransport?
    public let stage: String
    public let reason: String
    public let bassManaged: Bool
    private let suggestsHeight: Bool
    private let cleanup: String?

    private static let classifier = ContextClassifier<SoundFamily>([
        (.speech, ["podcast host", "voice mic", "microphone recording", "vocal", "narration", "studio mic", "usb microphone",
                   "voiceover", "dictation", "voice memos", "condenser", "sm7b", "yeti", "shure",
                   "voix", "voz", "stimme", "mikrofon", "microfono", "lav mic", "reporter"]),
        (.meeting, ["video call", "facetime", "facetime audio call", "teams call", "meet", "zoom meeting", "zoom us", "conference", "discord chat",
                    "slack huddle", "webex", "skype", "phone", "call", "google meet", "voice chat", "microsoft teams",
                    "teleconference", "videoconference", "webinar", "work huddle", "ringcentral"]),
        (.music, ["apple music", "tunes", "itunes music", "spotify", "tidal", "music", "live album", "radio", "lossless music",
                  "bandcamp", "guitar", "piano", "soundcloud", "deezer", "song", "vinyl", "records", "audio player",
                  "plexamp", "winamp", "audirvana", "roon", "foobar2000", "qobuz", "amazon music", "youtube music", "musique", "musik", "musica",
                  "guitar amp", "instrumental", "guitare", "bass guitar", "synth", "album"]),
        (.theater, ["surround theater", "theatre room", "av receiver", "avr", "movie", "tv", "video", "film", "movies", "hdmi screen",
                    "5.1", "cinema surround", "denon", "marantz", "netflix", "plex", "infuse", "vlc", "iina", "disney",
                    "hulu", "prime video", "paramount", "hbo", "peacock", "mubi", "kino", "pelicula", "projection"]),
        (.dialogue, ["center speaker", "centre", "dialogue", "center", "dialog", "speech clarity", "audiobook", "news reader", "podcasts"]),
        (.headphones, ["headphone cue", "earbuds", "airpods", "beats headphones", "earphones", "beyerdynamic", "hd600", "headset",
                       "headphones", "cans", "iems", "bose qc", "airpods max"]),
        (.compact, ["laptop", "macbook pro speakers", "macbook air", "portable speaker", "homepod mini", "desktop speakers",
                    "small speaker", "built in", "tiny", "kitchen speaker", "computer speakers"]),
        (.sub, ["subwoofer", "bass send", "sub bass", "lfe", "sub", "woofer", "low frequency effects"]),
        (.surround, ["rear speakers", "height speakers", "overhead", "surround pair", "side pair", "ceiling", "surrounds", "rears"]),
        (.repair, ["hum", "buzz", "noise", "mains", "tape hiss", "hiss", "rumble", "fan noise", "noisy room"]),
        (.reference, ["studio monitors", "mixing", "reference", "main mix", "line", "logic", "ableton live", "pro tools", "garageband",
                      "audio interface", "cubase", "mastering", "recording", "studio", "resolve", "reaper", "monitor", "audacity", "logic pro", "studio one", "protools", "mix bus"])
    ], phraseOnly: ["pro", "player", "apple", "app", "audio", "in", "room", "system", "built", "speaker",
                    "speakers", "5", "1", "live", "line", "desktop", "us", "effects", "low", "frequency", "pair", "bass", "one"])

    public init(target: EQTarget, field: Field, inventory: Inventory) {
        let path: SignalPath?
        if case .path(let id) = target { path = field.path(id) } else { path = nil }
        let output = field.output(path?.to ?? target.endpoint)
        var channel: Int?
        var inputRole: SpeakerChannelRole?
        switch target {
        case .source: stage = "source"
        case .inputChannel(let id, _, _):
            stage = "input"
            if let source = field.source(id), let n = target.index(in: source) {
                inputRole = source.speakerMap?.role(for: n)
            }
        case .path: stage = "path"
        case .output: stage = "output"
        case .send(_, let uuid):
            stage = "send"
            channel = output?.settings.channelSends.sends.first { $0.id == uuid }?.destinationChannel
        case .speaker:
            stage = "speaker"
            channel = output.flatMap { target.index(in: $0) }
        }
        let position = field.room?.speakers.first { $0.output == output?.id && $0.channel == channel }
        role = inputRole ?? position?.role ?? channel.flatMap { idx in output.flatMap { field.speakerLayout($0).role(for: idx) } }
        let device = output.flatMap { inventory.device(for: $0) }
        transport = device?.transport
        bassManaged = position?.role == .lfe && field.room.map {
            $0.expandStereo && $0.sources.allSatisfy { field.channelCount($0) <= 2 }
        } == true
        let direct = field.source(path?.from ?? target.endpoint)
        let feeds = output.map { item in field.incoming(item.id).compactMap { field.source($0.from) } } ?? []
        let source = direct ?? (feeds.count == 1 ? feeds.first : nil)
        let sourceText = source?.name ?? ""
        func inference(_ text: String) -> SoundFamily? {
            let scores = Self.classifier.predict(text)
            let best = SoundFamily.allCases.max { scores[$0, default: 0] < scores[$1, default: 0] }
            guard let best, scores[best, default: 0] > 0.28 else { return nil }
            return best
        }
        let tokens = Set(ContextClassifier<SoundFamily>.tokens(sourceText + " " + (output?.name ?? "")))
        suggestsHeight = tokens.contains("height") || tokens.contains("overhead") || tokens.contains("ceiling")
        // Keep the source diagnosis when a label includes both a device
        // and an audible problem. Reserve room for a relevant corrective curve.
        if tokens.contains("hum") || tokens.contains("buzz") {
            cleanup = tokens.contains("50") || tokens.contains("50hz") ? "hum50" : "hum60"
        } else if tokens.contains("rumble") { cleanup = "rumble" }
        else if tokens.contains("hiss") { cleanup = "hiss" }
        else { cleanup = nil }
        let onDevice = inference(output?.name ?? "")
        let content: SoundFamily? = {
            if let signal = inference(sourceText) { return signal }
            if case .application(let bundle) = source?.kind { return inference(bundle) }
            return nil
        }()
        if let role, [.lfe,.center,.leftSurround,.rightSurround,.rearLeft,.rearRight,
                      .heightLeft,.heightRight,.backHeightLeft,.backHeightRight].contains(role) {
            family = role == .lfe ? .sub : role == .center ? .dialogue : .surround
            reason = role.displayName
        } else if let output, output.id == field.headphoneID || onDevice == .headphones {
            family = .headphones
            reason = "Headphone output"
        } else if let source, let content {
            family = content
            reason = source.name
        } else if let source, case .input = source.kind {
            family = .speech
            reason = "Audio input"
        } else if let output, output.channels > 2 || device?.transport == .hdmi {
            family = .theater
            reason = output.channels > 2 ? "\(output.channels)-channel output" : "Display audio"
        } else if let output, let onDevice {
            family = onDevice
            reason = output.name
        } else if transport == .speakers {
            family = .compact
            reason = "Built-in speakers"
        } else {
            family = .reference
            reason = "Full-range signal"
        }
    }

    /// The small on-device recommender learns from explicit picks. It stores
    /// categorical observations only, never app titles, names or recordings.
    public func suggestions(history: [SoundChoice] = []) -> [SoundPreset] {
        var ranking: [String: Double] = [:]
        let candidates = SoundPreset.all.filter { preset in
            if family == .sub { return preset.family == .sub }
            if preset.family == .sub { return false }
            return true
        }
        let preferred: [String]
        if bassManaged { preferred = ["resonance", "floor", "sub80"] }
        else if family == .reference { preferred = ["smooth", "clarify", "full-range"] }
        else if family == .surround && suggestsHeight || role == .heightLeft || role == .heightRight || role == .backHeightLeft || role == .backHeightRight {
            preferred = ["height", "satellite", "side"]
        } else if role == .lfe && stage != "send" { preferred = ["lfe", "resonance", "floor"] }
        else { preferred = candidates.filter { $0.family == family }.prefix(3).map(\.id) }
        for (i, key) in preferred.enumerated() { ranking[key] = 3 - Double(i) * 0.55 }
        if let cleanup, family != .sub && role == nil {
            ranking[cleanup] = family == .repair ? 3.1 : 2.1
        }
        // Weighted nearest neighbours. Equal context beats a generic choice
        // and recent confirmations outweigh an old experiment.
        for (age, example) in history.suffix(48).reversed().enumerated() {
            guard family == example.family else { continue }
            let distance = (role == example.role ? 0 : 2) + (transport == example.transport ? 0 : 1) +
                (stage == example.stage ? 0 : 1)
            guard distance <= 2 else { continue }
            ranking[example.presetID, default: 0] += 2.15 * exp(-Double(age)/16) / Double(1 + distance)
        }
        return Array(candidates.sorted { a, b in
            let x = ranking[a.id, default: 0], y = ranking[b.id, default: 0]
            return x == y ? a.id < b.id : x > y
        }.prefix(3))
    }
}
