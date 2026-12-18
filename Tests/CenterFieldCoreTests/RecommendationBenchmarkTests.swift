import XCTest
@testable import CenterFieldCore

/// Prospective release check. Freeze the recommender first. These are human
/// expectations for named tasks, not ratings collected from listeners.
final class RecommendationBenchmarkTests: XCTestCase {
    func testUnseenTasksWithoutChoiceHistory() {
        var count = 0, matches = 0
        func check(_ graph: Field, _ target: EQTarget, _ family: SoundFamily, _ label: String, inventory: Inventory = .init()) {
            let context = SoundContext(target: target, field: graph, inventory: inventory)
            let results = context.suggestions()
            if results.contains(where: { $0.family == family }) { matches += 1 }
            else { print("Cold start miss · \(label) · expected \(family), got \(context.family)") }
            count += 1
        }
        let apps: [(String, String, SoundFamily)] = [
            ("Roadtrip ’27", "com.apple.Music", .music),
            ("NPR podcasts", "net.radio.series", .dialogue),
            ("Roon ARC", "com.roon.arc", .music),
            ("Soundtrack for a run", "com.amazon.music", .music),
            ("Amazon Prime Video", "app.stream", .theater),
            ("Nightly viewing", "org.videolan.vlc", .theater),
            ("MUBI · Europe", "app.cinema", .theater),
            ("Walt Disney+", "local.stream", .theater),
            ("Sunday matinee", "org.project.player", .theater),
            ("Discord Canary", "com.hnc.discordcanary", .meeting),
            ("Zoom Workplace", "us.zoom", .meeting),
            ("Jitsi Meet", "app.jitsi", .meeting),
            ("Weekly sync", "com.cisco.webex", .meeting),
            ("Screen recording 42", "org.capture", .reference),
            ("Notes from a call", "app.bridge", .meeting),
            ("GarageBand instruments", "org.tools", .reference),
            ("DaVinci Resolve Studio", "org.editor", .reference),
            ("Logic Pro X", "com.apple.logic10", .reference),
            ("North mix bus", "com.engine", .reference),
            ("BBC news bulletin", "com.feed", .dialogue),
            ("Streaming concert", "com.tidal.desktop", .music),
            ("Private rehearsal", "net.local.device", .reference),
            ("Original music demos", "com.daw", .music),
            ("Audiobook chapter 7", "com.reader", .dialogue)
        ]
        for (name, bundle, family) in apps {
            let source = FieldSource(name: name, kind: .application(bundle))
            check(.init(sources: [source]), .source(source.id), family, name)
        }
        let channels: [(String, SoundFamily)] = [
            ("Host mic 04", .speech), ("Røde NT1", .speech),
            ("Studio microphone · left", .speech), ("Interview booth", .speech),
            ("Wurlitzer piano", .music), ("12-string guitar", .music),
            ("Vocal warm-up", .speech), ("Desk condenser B", .speech),
            ("60 Hz mains", .repair), ("Projector fan noise", .repair),
            ("Cassette hiss", .repair), ("Acoustic bass DI", .music)
        ]
        for (name, family) in channels {
            let line = FieldSource(name: name, kind: .input("dac"), channels: 8)
            check(.init(sources: [line]), .channel(line, 5), family, name)
        }
        let outputs: [(String, AudioTransport, Int, SoundFamily)] = [
            ("Lounge TX-NR", .hdmi, 8, .theater),
            ("Cinema room B", .airPlay, 2, .theater),
            ("iMac 24", .speakers, 2, .compact),
            ("Jo’s HomePod mini", .airPlay, 2, .compact),
            ("East shelf", .airPlay, 2, .reference),
            ("Listening pair", .usb, 2, .reference),
            ("Wireless headphones Mk II", .bluetooth, 2, .headphones),
            ("Satellite subwoofer", .usb, 1, .sub),
            ("Reference mains", .usb, 2, .reference),
            ("Living room · 12", .usb, 12, .theater),
            ("Upper surrounds", .airPlay, 2, .surround),
            ("Center monitor", .usb, 1, .dialogue)
        ]
        for (name, transport, channels, family) in outputs {
            let box = AudioDeviceSummary(id: 88, uid: "b", name: name, outputChannelCount: channels,
                                         speakerMap: .fallback(channelCount: channels), sampleRate: 48000, transport: transport)
            let sink = Destination(box)
            check(.init(outputs: [sink]), .output(sink.id), family, name, inventory: .init(outputs: [box]))
        }
        let routes: [(String, String, SoundFamily)] = [
            ("Talk show podcast", "Desk", .speech),
            ("Public radio", "Studio pair", .music),
            ("Guitar solo", "Receiver", .music),
            ("Film rough cut", "Laptop", .theater),
            ("Family call", "Ceiling speakers", .meeting),
            ("Stage feed", "Headphone amp", .headphones),
            ("Bass guitar", "USB headset", .headphones),
            ("Sports TV", "Display", .theater),
            ("Concert grand piano", "Bookshelf pair", .music),
            ("Bedroom synth", "Morning pair", .music),
            ("Narration take 03", "Room", .speech),
            ("Mix 4", "Studio", .reference)
        ]
        for (name, dest, family) in routes {
            let source = FieldSource(name: name, kind: .application("local.player"))
            let sink = Destination(name: dest, deviceUID: "b")
            var graph = Field(sources: [source], outputs: [sink])
            let path = graph.connect(source.id, to: sink.id)!
            check(graph, .path(path), family, name + " → " + dest)
        }
        print("Prospective cold-start tasks · \(matches)/\(count) top-three families")
        XCTAssertEqual(count, 60)
        XCTAssertGreaterThanOrEqual(Double(matches)/Double(count), 0.90)
    }
}
