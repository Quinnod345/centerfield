import AudioToolbox
import XCTest
@testable import CenterFieldCore

final class SpeakerLabelTests: XCTestCase {
    private func device(_ name: String, labels: [AudioChannelLabel]) throws -> Destination {
        let map = try XCTUnwrap(HardwareLayout.fromLabels(labels))
        return Destination(.init(id: 1, uid: name, name: name, outputChannelCount: labels.count,
                                 speakerMap: map, sampleRate: 48_000))
    }

    func testDedicatedCenterAndSubPairNeverBecomeFrontLeftAndRight() throws {
        let split = try device("Aux", labels: [kAudioChannelLabel_LFEScreen, kAudioChannelLabel_Center])
        XCTAssertEqual(split.map.lfe, 0)
        XCTAssertEqual(split.map.center, 1)
        XCTAssertNil(split.map.left)
        let source = FieldSource(name: "Stereo", kind: .system)
        let front = Destination(name: "Front", deviceUID: "main")
        var graph = Field(sources: [source], outputs: [split])
        graph.connect(source.id, to: split.id)
        let block = try FieldKernel(graph).render([source.id: [0.125, 0.375]], frames: 1)
        XCTAssertEqual(block[split.id], [0,0.25])
        graph.headphoneID = split.id
        XCTAssertThrowsError(try graph.validate())
        let room = RoomMapper.suggest(layout: .threeOne, source: source.id, outputs: [front, split]).room
        XCTAssertEqual(room.speakers.first { $0.role == .center }?.address, .init(split.id, 1))
        XCTAssertEqual(room.speakers.first { $0.role == .lfe }?.address, .init(split.id, 0))
        let pairs = RoomMapper.suggest(layout: .everywhere, source: source.id, outputs: [front,split])
        XCTAssertEqual(pairs.room.outputIDs, [front.id])
    }

    func testIsolatedSubOnlyReceivesDedicatedBassOutsideRoom() throws {
        let sub = try device("Aux", labels: [kAudioChannelLabel_LFEScreen])
        let source = FieldSource(name: "Music", kind: .system)
        var graph = Field(sources: [source], outputs: [sub])
        graph.connect(source.id, to: sub.id)
        XCTAssertTrue(graph.channelMix(for: graph.paths[0]).isEmpty)
        XCTAssertEqual(try FieldKernel(graph).render([source.id: [0.2,0.2]], frames: 1)[sub.id], [0])
        graph.sources[0].channels = 6
        graph.sources[0].speakerMap = .init(center: 2, lfe: 3)
        XCTAssertEqual(graph.channelMix(for: graph.paths[0]), [.init(3,0)])
        XCTAssertEqual(try FieldKernel(graph).render([source.id: [0,0,0,0.25,0,0]], frames: 1)[sub.id], [0.25])
        XCTAssertTrue(RoomMapper.suggest(layout: .everywhere, source: source.id, outputs: [sub]).room.speakers.isEmpty)
    }

    func testRoleMappingSurvivesDifferentInputOutputWidths() throws {
        var input = FieldSource(name: "Movie", kind: .system, channels: 6)
        input.speakerMap = .init(center: 2, lfe: 3)
        let wide = Destination(name: "7.1", deviceUID: "8", map: .fallback(channelCount: 8))
        var graph = Field(sources: [input], outputs: [wide])
        graph.connect(input.id, to: wide.id)
        let result = try FieldKernel(graph).render([input.id: [0,0,0.5,0.125,0,0]], frames: 1)
        XCTAssertEqual(result[wide.id], [0,0,0.125,0.5,0,0,0,0])
        graph.sources[0].channels = 8
        graph.sources[0].speakerMap = wide.map
        graph.outputs[0].map = .init(center: 2, lfe: 3)
        graph.outputs[0].settings = graph.outputs[0].settings.aligned(channelCount: 6)
        let narrow = try FieldKernel(graph).render([input.id: [0,0,0.125,0.5,0,0,0,0]], frames: 1)
        XCTAssertEqual(narrow[wide.id], [0,0,0.5,0.125,0,0])
    }

    func testEveryLabelledLayoutCanRecoverItsRoles() throws {
        let source = UUID()
        for layout in RoomLayout.allCases where layout != .everywhere {
            var map = SpeakerChannelMap.unassigned(layout.roles.count)
            for (index, role) in layout.roles.reversed().enumerated() { map[role] = index }
            let output = Destination(.init(id: 234, uid: "receiver", name: "Receiver", outputChannelCount: map.channelCount,
                                            speakerMap: map, sampleRate: 48_000))
            XCTAssertEqual(RoomMapper.recommendedLayout(outputs: [output], source: source), layout)
            let proposed = RoomMapper.suggest(layout: layout, source: source, outputs: [output])
            XCTAssertFalse(proposed.needsReview, layout.title)
            XCTAssertEqual(proposed.room.speakers.map(\.channel), Array(layout.roles.indices.reversed()))
        }
    }

    func testFrontAndBackHeightNamesWinOverEnumerationOrder() {
        let box = Destination(name: "Receiver", deviceUID: "box", map: .fallback(channelCount: 6))
        let rear = Destination(name: "Rear ceiling pair", deviceUID: "a")
        let high = Destination(name: "Front height", deviceUID: "z")
        let source = UUID()
        let suggested = RoomMapper.suggest(layout: .fiveOneFour, source: source, outputs: [rear,box,high])
        for speaker in suggested.room.speakers {
            if [.heightLeft, .heightRight].contains(speaker.role) { XCTAssertEqual(speaker.output, high.id) }
            if [.backHeightLeft, .backHeightRight].contains(speaker.role) { XCTAssertEqual(speaker.output, rear.id) }
        }
        XCTAssertEqual(suggested.room.speakers.count, 10)
        let pair = RoomMapper.suggest(layout: .stereo, source: source, outputs: [high])
        XCTAssertEqual(pair.room.speakers.count, 2)
    }
}
