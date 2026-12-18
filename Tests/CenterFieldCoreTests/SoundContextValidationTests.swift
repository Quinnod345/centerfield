import XCTest
@testable import CenterFieldCore

/// Separate from the original name-only cases. Freeze the expected use before
/// running the recommender. No history, no edits or test-specific model weights.
final class SoundContextValidationTests: XCTestCase {
    func testNewTargetAndHardwareContexts() throws {
        enum Stage {
            case app, input, path, output, cue, send(Int), speaker(Int), height, bass
        }
        struct Context {
            let stage: Stage, title: String, expected: String
            let transport: AudioTransport
            init(_ stage: Stage, _ title: String, _ expected: String, _ transport: AudioTransport = .other) {
                self.stage = stage
                self.title = title
                self.expected = expected
                self.transport = transport
            }
        }
        let cases: [Context] = [
            .init(.app, "Riley’s Webex guest", "remote"),
            .init(.app, "Overdub · voiceover 2", "spoken"),
            .init(.app, "Saturday SoundCloud set", "acoustic"),
            .init(.app, "Infuse Pro 8", "score"),
            .init(.app, "Reaper 7 project", "smooth"),
            .init(.app, "Quick capture", "clarify"),
            .init(.input, "AT2020", "proximity"),
            .init(.input, "Scarlett vocals · SM7B", "spoken"),
            .init(.input, "Piano DI", "full-range"),
            .init(.path, "Discord tournament", "conference"),
            .init(.path, "Bandcamp desktop", "kick", .airPlay),
            .init(.path, "Town hall call", "speakerphone", .usb),
            .init(.path, "VLC 4.0 Preview", "screen"),
            .init(.output, "Kanto YU", "apartment", .hdmi),
            .init(.output, "QZ-711", "laptop", .speakers),
            .init(.output, "Marantz NR1510", "screen", .usb),
            .init(.output, "IE 900 earphones", "phones", .bluetooth),
            .init(.output, "KRK reference system", "smooth", .usb),
            .init(.cue, "DAC 8", "sealed"),
            .init(.cue, "Work desk", "phones", .usb),
            .init(.speaker(2), "AVR @ loft", "lfe"),
            .init(.speaker(3), "Main stage", "soft-center", .hdmi),
            .init(.speaker(4), "USB multichannel", "diffuse", .usb),
            .init(.speaker(5), "Playback rack", "side"),
            .init(.send(2), "Duplicate bass", "sub60"),
            .init(.send(3), "General mix", "dialog"),
            .init(.send(5), "Music system", "side"),
            .init(.height, "Library", "satellite", .airPlay),
            .init(.height, "Kef pair", "height", .bluetooth),
            .init(.bass, "Floor", "resonance", .usb)
        ]
        var hits = 0
        var stages = Set<String>()
        for example in cases {
            let count: Int
            switch example.stage { case .send, .speaker, .bass: count = 6; default: count = 2 }
            let device = AudioDeviceSummary(id: 10, uid: "u1", name: example.title, outputChannelCount: count,
                                             speakerMap: .fallback(channelCount: count), sampleRate: 48_000,
                                             transport: example.transport)
            let output = Destination(device)
            var source = FieldSource(name: example.title, kind: .application("app.user.player"))
            var field = Field(outputs: [output])
            let target: EQTarget
            switch example.stage {
            case .input:
                source.kind = .input("mic")
                field.sources = [source]
                target = .source(source.id)
            case .app: field.sources = [source]; target = .source(source.id)
            case .path:
                field.sources = [source]
                target = .path(try XCTUnwrap(field.connect(source.id, to: output.id)))
            case .output: target = .output(output.id)
            case .cue: field.headphoneID = output.id; target = .output(output.id)
            case .send(let index):
                let send = ChannelSend(sourceChannel: 0, destinationChannel: index)
                field.outputs[0].settings.channelSends.sends = [send]
                target = .send(output.id, send.id)
            case .speaker(let index): target = .channel(output, index)
            case .height, .bass:
                let seat: SpeakerChannelRole
                if case .height = example.stage { seat = .heightLeft } else { seat = .lfe }
                field.sources = [source]
                field = try ListeningRoom(layout: .fiveOneTwo, source: source.id,
                                          speakers: [.init(seat, output.id, 0)]).applying(to: field)
                target = .channel(output, 0)
            }
            try field.validate()
            let context = SoundContext(target: target, field: field, inventory: .init(outputs: [device]))
            stages.insert(context.stage)
            let ids = context.suggestions().map(\.id)
            XCTAssertEqual(Set(ids).count, 3)
            if ids.contains(example.expected) { hits += 1 }
            else { print("Miss \(context.stage) \(example.title) expected \(example.expected), got \(ids)") }
        }
        XCTAssertEqual(stages.count, 5)
        print("Independent target and hardware top-three \(hits)/\(cases.count)")
        XCTAssertGreaterThanOrEqual(Double(hits) / Double(cases.count), 0.90)
    }
}
