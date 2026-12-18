import XCTest
@testable import CenterFieldCore

/// Release holdout. Each question asks whether at least one of the three
/// suggestions fits the intended use. No personalised history is supplied.
final class ReleaseContextTests: XCTestCase {
    func testReleaseTasks() {
        var seen = 0, correct = 0
        func score(_ target: EQTarget, _ graph: Field, _ expected: SoundFamily, _ name: String) {
            let context = SoundContext(target: target, field: graph, inventory: .init())
            let picks = context.suggestions()
            XCTAssertEqual(Set(picks.map(\.id)).count, 3)
            if picks.contains(where: { $0.family == expected }) { correct += 1 }
            else { print("Miss · \(name) expected \(expected), predicted \(context.family)") }
            seen += 1
        }
        let uses: [(String, String, SoundFamily)] = [
            ("Afternoon playlist", "com.spotify.client", .music),
            ("YouTube Music Desktop", "org.example", .music),
            ("Thursday standup", "com.microsoft.teams2", .meeting),
            ("Google Meet tab", "net.site.12", .meeting),
            ("FaceTime Audio", "com.apple.facetime", .meeting),
            ("Voice memo 8", "app.rec", .speech),
            ("Audition podcast", "com.app", .speech),
            ("Booth voiceover", "org.file", .speech),
            ("4K Movies", "net.videos", .theater),
            ("Hulu", "com.hulu.plus", .theater),
            ("Apple TV+", "com.apple.TV", .theater),
            ("Spare AUX", "com.sample", .reference),
            ("GarageBand session 92", "com.apple.garageband10", .reference),
            ("Movie dialogue stem", "io.raw", .dialogue),
            ("Balanced cans", "m.room", .headphones),
            ("Crackle and hiss", "app.example", .repair),
            ("Boom mic rumble", "app", .repair),
            ("Voix", "com.apple.podcasts", .speech),
            ("Mono guide", "com.test", .reference),
            ("24-bit Studio", "org.desk", .reference)
        ]
        for (i, sample) in uses.enumerated() {
            let source = FieldSource(name: sample.0, kind: .application(sample.1))
            let speakers = Destination(name: "Pair", deviceUID: "pair")
            var graph = Field(sources: [source], outputs: [speakers])
            graph.connect(source.id, to: speakers.id)
            let targets = [EQTarget.source(source.id), .channel(source, 1), .path(graph.paths[0].id), .output(speakers.id)]
            score(targets[i%targets.count], graph, sample.2, sample.0)
        }
        let positions = [SpeakerChannelRole.center, .lfe, .leftSurround, .rightSurround, .rearLeft, .rearRight,
                         .heightLeft, .heightRight, .backHeightLeft, .backHeightRight]
        var layout = SpeakerChannelMap.unassigned(12)
        for (i, role) in RoomLayout.sevenOneFour.roles.enumerated() { layout[role] = (i * 5 + 3) % 12 }
        var line = FieldSource(name: "In 32", kind: .input("convert"), channels: 12)
        line.speakerMap = layout
        var out = Destination(name: "Out 64", deviceUID: "convert", map: layout)
        for (i, role) in positions.enumerated() {
            let channel = layout[role]!
            let send = ChannelSend(sourceChannel: layout.left!, destinationChannel: channel, gainDecibels: -16)
            out.settings.channelSends.sends = [send]
            let graph = Field(sources: [line], outputs: [out])
            let expected: SoundFamily = role == .center ? .dialogue : role == .lfe ? .sub : .surround
            score(.channel(line, channel), graph, expected, "Input \(role)")
            score(i%2 == 0 ? .channel(out, channel) : .send(out.id, send.id), graph, expected, "Send or speaker \(role)")
        }
        print("Release holdout · \(correct)/\(seen) top-three matches")
        XCTAssertEqual(seen, 40)
        XCTAssertGreaterThanOrEqual(Double(correct)/Double(seen), 0.90)
    }
}
