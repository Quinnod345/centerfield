import XCTest
@testable import CenterFieldCore
@testable import CenterField

final class OutputVoicingTests: XCTestCase {
    private func speakers(_ layout: RoomLayout, reverse: Bool = false) -> SpeakerChannelMap {
        var map = SpeakerChannelMap.unassigned(layout.roles.count)
        for (i, role) in layout.roles.enumerated() { map[role] = reverse ? layout.roles.count - i - 1 : i }
        return map
    }

    func testEveryMixRendersIsDistinctAndFollowsTheSpeakerAcrossReorder() throws {
        var all = Set<MixPreset>()
        var cases = 0
        for layout in RoomLayout.allCases where layout != .everywhere {
            let map = speakers(layout)
            let flipped = speakers(layout, reverse: true)
            var heard = [CenterMixSettings]()
            for preset in MixPreset.allCases where preset.supported(on: map) {
                all.insert(preset)
                let value = preset.settings(for: map)
                let context = "\(layout.title) · \(preset.title)"
                XCTAssertTrue(value.preserveExistingCenter && value.hardLimit, context)
                XCTAssertFalse(heard.contains { $0.matches(value) }, context)
                heard.append(value)
                if preset != .flat { XCTAssertGreaterThan(value.eqCount, 0, context) }
                XCTAssertTrue(value.transferred(from: map, to: flipped).matches(preset.settings(for: flipped)), context)
                let source = FieldSource(name: "Input", kind: .input("in"), channels: map.channelCount)
                let out = Destination(name: "Mix", deviceUID: "out", map: map, settings: value)
                var field = Field(sources: [source], outputs: [out])
                field.connect(source.id, to: out.id)
                let samples = [Float](repeating: 0.03125, count: 512 * map.channelCount)
                let result = try XCTUnwrap(FieldKernel(field).render([source.id: samples], frames: 512)[out.id])
                XCTAssertTrue(result.allSatisfy { $0.isFinite && abs($0) <= 1 }, context)
                XCTAssertTrue(result.contains { abs($0) > 0.002 }, context)
                cases += 1
            }
        }
        XCTAssertEqual(all, Set(MixPreset.allCases))
        print("Distinct output mixes rendered across layouts: \(cases) / \(all.count) presets")
    }

    func testSuggestionsFitTheActualRoomAndAdaptToChosenEQ() throws {
        let a = FieldSource(name: "Music", kind: .application("com.apple.Music"))
        let pair = Destination(name: "Pair", deviceUID: "p")
        var field = Field(sources: [a], outputs: [pair])
        field.connect(a.id, to: pair.id)
        func context(_ current: Field) -> SoundContext {
            SoundContext(target: .output(pair.id), field: current, inventory: .init())
        }
        let initial = context(field)
        let choices = MixPreset.recommendations(context: initial, curves: initial.suggestions(), map: pair.map)
        XCTAssertEqual(choices.first, .acoustic)
        let pick = SoundChoice(try XCTUnwrap(SoundPreset.named("vinyl")), for: initial)
        let after = initial.suggestions(history: [pick, pick])
        XCTAssertEqual(MixPreset.recommendations(context: initial, curves: after, map: pair.map).first, .lateStereo)
        let room = ListeningRoom(layout: .fiveOneTwo, source: a.id, speakers: [.init(.heightLeft, pair.id, 0),
                                                                              .init(.heightRight, pair.id, 1)])
        let overhead = try room.applying(to: field)
        let map = overhead.speakerLayout(pair)
        XCTAssertEqual(MixPreset.recommendations(context: context(overhead), curves: after, map: map), [.overhead])
        XCTAssertFalse(MixPreset.rearAir.supported(on: map))
        XCTAssertFalse(MixPreset.cinema.supported(on: pair.map))
    }
}
