import AppKit
import Combine
import CenterFieldCore

enum StudioPanel: Equatable {
    case settings, about, help(HelpTopic), equalizer(EQTarget), room
}

extension Editor {
    func topic(page: OutputPage) -> HelpTopic {
        switch self {
        case .source: .sources
        case .destination: .connections
        case .input, .rename: .macInput
        case .scenes: .scenes
        case .listen: .headphones
        case .output:
            switch page {
            case .mix: .mix
            case .channels: .channels
            case .sends: .sends
            case .signal: .signal
            }
        }
    }
}

enum HelpTopic: String, CaseIterable, Identifiable, Sendable {
    case start = "Your first mix"
    case sources = "Apps and devices"
    case connections = "Connect and trace"
    case macInput = "Create a Mac input"
    case calls = "Share audio on a call"
    case recording = "Record a mix"
    case headphones = "Listen on headphones"
    case airPlay = "Connect an AirPlay speaker"
    case room = "Build a listening room"
    case sync = "Sync speaker timing"
    case measure = "Measure at your seat"
    case replay = "Watch the replay"
    case levels = "Levels and filters"
    case filters = "Tune a high-pass filter"
    case equalizer = "Edit an EQ curve"
    case suggestions = "Find the right sound"
    case mapping = "Map channels"
    case mix = "Shape an output"
    case presets = "Choose a preset"
    case channels = "Check your speakers"
    case sends = "Add channel sends"
    case signal = "Read the meters"
    case scenes = "Scenes and output mixes"
    case settings = "Settings"
    case menus = "Menu bar controls"
    case shortcuts = "Keyboard shortcuts"
    case privacy = "Audio permissions"
    case silent = "No sound"
    case echo = "Echo or doubled sound"
    case devices = "Missing devices"
    case storage = "Save and restore"

    var id: String { rawValue }
    var group: String {
        switch self {
        case .start, .sources, .connections: "Getting started"
        case .macInput, .calls, .recording, .headphones: "Routing"
        case .airPlay, .room, .sync, .measure, .replay: "Rooms and speakers"
        case .levels, .filters, .equalizer, .suggestions, .mapping, .mix, .presets, .channels, .sends, .signal: "Mixing"
        case .scenes, .settings, .menus, .shortcuts: "On your Mac"
        case .privacy, .silent, .echo, .devices, .storage: "Troubleshooting"
        }
    }

    var symbol: String {
        switch self {
        case .start: "play.circle"
        case .sources: "macbook"
        case .connections: "cable.connector"
        case .macInput: "mic"
        case .calls: "phone"
        case .recording: "record.circle"
        case .headphones: "headphones"
        case .airPlay: "airplayaudio"
        case .room: "hifispeaker.2"
        case .sync: "waveform.path"
        case .measure: "mic"
        case .replay: "dot.circle"
        case .equalizer: "waveform.path.ecg"
        case .suggestions: "wand.and.stars"
        case .levels: "slider.horizontal.3"
        case .filters: "waveform.path"
        case .mapping: "square.grid.3x3"
        case .mix: "hifispeaker.2"
        case .presets: "slider.vertical.3"
        case .channels: "speaker.wave.2"
        case .sends: "arrow.triangle.branch"
        case .signal: "waveform"
        case .scenes: "square.stack.3d.up"
        case .settings: "gearshape"
        case .menus: "menubar.rectangle"
        case .shortcuts: "keyboard"
        case .privacy: "hand.raised"
        case .silent: "speaker.slash"
        case .echo: "wave.3.right"
        case .devices: "cable.connector.slash"
        case .storage: "externaldrive"
        }
    }

    var related: [Self] {
        switch self {
        case .start: [.macInput, .room, .equalizer, .shortcuts]
        case .sources: [.connections, .privacy]
        case .connections: [.levels, .mapping]
        case .macInput: [.calls, .recording, .devices]
        case .calls: [.echo, .privacy]
        case .recording: [.signal, .headphones]
        case .headphones: [.settings, .echo]
        case .airPlay: [.room, .sync, .devices]
        case .room: [.airPlay, .sync, .measure]
        case .sync: [.measure, .replay, .room, .echo]
        case .measure: [.sync, .replay, .privacy, .channels]
        case .replay: [.measure, .sync, .room]
        case .equalizer: [.suggestions, .filters, .sends]
        case .suggestions: [.equalizer, .settings, .presets]
        case .levels: [.equalizer, .filters, .mapping]
        case .filters: [.equalizer, .sends, .mix]
        case .mapping: [.channels, .sends]
        case .mix: [.presets, .channels, .signal]
        case .presets: [.suggestions, .scenes, .sends]
        case .channels: [.room, .mapping, .devices]
        case .sends: [.filters, .mix, .echo]
        case .signal: [.silent, .devices]
        case .scenes: [.presets, .storage]
        case .settings: [.headphones, .shortcuts]
        case .menus: [.settings, .shortcuts]
        case .shortcuts: [.menus, .connections]
        case .privacy: [.sources, .silent]
        case .silent: [.privacy, .signal, .devices]
        case .echo: [.calls, .connections]
        case .devices: [.macInput, .storage]
        case .storage: [.scenes, .settings]
        }
    }

    var aliases: String {
        switch self {
        case .start: "quick start beginner set up setup tutorial"
        case .calls: "Zoom Teams FaceTime Meet Discord mix minus"
        case .recording: "OBS QuickTime stream streaming podcast"
        case .macInput: "virtual microphone virtual device publish"
        case .headphones: "audition cue solo before after"
        case .airPlay: "wireless wifi network HomePod Apple TV pair Control Center"
        case .room: "home theater cinema avr auto map auto-map 5.1.2 5.1.4 7.1.2 7.1.4 heights surround speakers assignments swapped reordered reconnect devices receiver"
        case .sync: "auto sync synchronize late early drift skew delay timing alignment lip sync offset"
        case .measure: "calibration calibrate measurement automatic sweeps chirps acoustics room correction remember positions speaker patterns swapped cables receiver AVR order echo"
        case .replay: "rings ticks slowed slow motion landing arrivals seat lock locked play again original with delay"
        case .equalizer: "equalizer equaliser parametric frequency bands bell shelf bypass notch preamp resonance spectrum"
        case .suggestions: "recommendation suggestions suggested saved curves learn learning history presets library"
        case .levels: "gain hpf high pass bass cut"
        case .filters: "cutoff curve knee frequency high-pass crossover bass guard low cut roll-off attenuation"
        case .mapping: "matrix channel assignments"
        case .presets: "flat night center boost rear air front wash dialogue"
        case .channels: "5.1 7.1 subwoofer lfe receiver test tone"
        case .signal: "dropouts pops crackle distortion latency sample rate"
        case .scenes: "save recall layout presets"
        case .shortcuts: "hotkeys commands keys bindings"
        case .settings: "preferences options"
        case .privacy: "allow access denied blocked privacy security"
        case .silent: "silent muted silence troubleshooting"
        case .echo: "feedback doubled looping"
        case .devices: "disconnected unavailable reconnect missing"
        case .storage: "backup files migration configuration"
        default: ""
        }
    }
}

/// Source headings double as stable Help menu titles. The shipped guide is usable offline.
struct Guide: Sendable {
    struct Article: Sendable {
        let topic: HelpTopic
        let lines: [String]
        let index: String
    }

    static let shared: Guide = {
        let source = Bundle.main.url(forResource: "Guide", withExtension: "md")
            ?? Bundle(for: GuideIndex.self).url(forResource: "Guide", withExtension: "md")
            ?? (Bundle.main.bundleURL.pathExtension == "app" ? nil : Bundle.module.url(forResource: "Guide", withExtension: "md"))
        return Guide(markdown: source.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    }()

    let articles: [HelpTopic: Article]

    init(markdown: String) {
        var pages = [HelpTopic: [String]]()
        var topic: HelpTopic?
        for piece in markdown.split(whereSeparator: \.isNewline) {
            let line = piece.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { topic = HelpTopic(rawValue: String(line.dropFirst(3))) }
            else if let topic, !line.isEmpty { pages[topic, default: []].append(line) }
        }
        var result = [HelpTopic: Article]()
        for (key, lines) in pages {
            result[key] = Article(topic: key, lines: lines, index: Self.normalized(lines.joined(separator: " ")))
        }
        articles = result
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "‑", with: " ")
    }

    func search(_ text: String) -> [HelpTopic] {
        let query = Self.normalized(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return HelpTopic.allCases }
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches: [(topic: HelpTopic, score: Int)] = HelpTopic.allCases.compactMap { topic in
            let title = Self.normalized(topic.rawValue)
            let tags = Self.normalized(topic.aliases)
            let contents = articles[topic]?.index ?? ""
            var score = title == query ? 40 : title.contains(query) ? 18 : 0
            for word in terms {
                if title.contains(word) { score += 7 }
                // A complete layout name should outrank the prefix of a larger one.
                else if tags.split(separator: " ").contains(Substring(word)) { score += 5 }
                else if tags.contains(word) { score += 4 }
                else if contents.contains(word) { score += 1 }
                else { return nil }
            }
            return (topic, score)
        }
        return matches.sorted { $0.score > $1.score }.map(\.topic)
    }
}

/// AppKit can ask for Help results on a background thread. Search immutable text only.
final class GuideIndex: NSObject, NSUserInterfaceItemSearching {
    let open: @MainActor @Sendable (HelpTopic?, String) -> Void
    init(open: @escaping @MainActor @Sendable (HelpTopic?, String) -> Void) { self.open = open }

    func searchForItems(withSearch string: String, resultLimit: Int, matchedItemHandler handler: @escaping ([Any]) -> Void) {
        let matches = Guide.shared.search(string).prefix(max(0, resultLimit))
        handler(matches.map(\.rawValue))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        guard let title = item as? String, let topic = HelpTopic(rawValue: title) else { return [] }
        return ["CenterField Help", topic.rawValue]
    }

    func performAction(forItem item: Any) {
        guard let title = item as? String, let topic = HelpTopic(rawValue: title) else { return }
        Task { @MainActor [open] in open(topic, "") }
    }

    func showAllHelpTopics(forSearch query: String) {
        Task { @MainActor [open] in open(nil, query) }
    }
}
