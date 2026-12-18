import XCTest
@testable import CenterFieldCore

final class RoomMapperTests: XCTestCase {
    func make(_ name: String, _ channels: Int = 2, _ map: SpeakerChannelMap? = nil) -> Destination {
        let device = AudioDeviceSummary(id: 0, uid: "transport-" + name, name: name, outputChannelCount: channels,
                                        speakerMap: map ?? .fallback(channelCount: channels), sampleRate: 48_000)
        return Destination(device)
    }

    func testHeldOutNamesBuildATheaterAcrossFiveDevicesInEitherOrder() {
        let a = make("Quinn’s front pair")
        let b = make("Sonos rear group")
        let c = make("TV center", 1)
        let d = make("Basement subwoofer", 1)
        let e = make("Dining room ceiling array")
        let inputs = [a,b,c,d,e]
        let source = UUID()
        let first = RoomMapper.suggest(layout: .fiveOneTwo, source: source, outputs: inputs)
        XCTAssertEqual(first, RoomMapper.suggest(layout: .fiveOneTwo, source: source, outputs: inputs.reversed()))
        XCTAssertEqual(first.room.emptyRoles, [])
        for (role, output) in zip(RoomLayout.fiveOneTwo.roles, [a, a, c, d, b, b, e, e]) {
            XCTAssertEqual(first.room.speakers.first { $0.role == role }?.output, output.id, role.displayName)
        }
        XCTAssertEqual(Set(first.room.speakers.map(\.address)).count, 8)
        XCTAssertEqual(first.evidence[.init(d.id,0)], .inferred)
    }

    func testSavedManualCorrectionAndDeviceLabelsBeatNames() {
        let screen = make("Back", 6, .init(center: 2, lfe: 3))
        let s = UUID()
        let mapped = RoomMapper.suggest(layout: .fiveOne, source: s, outputs: [screen])
        XCTAssertEqual(mapped.room.speakers.map(\.channel), [0,1,2,3,4,5])
        var corrected = mapped.room
        corrected.assign(.left, to: .init(screen.id, 1))
        let next = RoomMapper.suggest(layout: .fiveOne, source: s, outputs: [screen], saved: corrected)
        XCTAssertEqual(next.room.speakers, corrected.speakers)
        XCTAssertTrue(next.evidence.values.allSatisfy { $0 == .remembered })
    }

    func testUnidentifiedDevicesNeverFillLFEAndNamedSubIsNotAPair() {
        let unmapped = RoomMapper.suggest(layout: .fiveOne, source: UUID(), outputs: [make("x"), make("y"), make("z")])
        XCTAssertTrue(unmapped.room.emptyRoles.contains(.lfe))
        XCTAssertTrue(unmapped.needsReview)
        let sub = RoomMapper.suggest(layout: .stereo, source: UUID(), outputs: [make("My Subwoofer", 1)])
        XCTAssertTrue(sub.room.speakers.isEmpty)
    }

    func testChangingFromEverywhereToTheaterDoesNotTreatAllPairsAsFrontSpeakers() {
        let source = UUID()
        let rear = make("Back of room")
        let front = make("TV front speakers")
        let pairs = [rear, front]
        let old = RoomMapper.suggest(layout: .everywhere, source: source, outputs: pairs)
        let next = RoomMapper.suggest(layout: .quad, source: source, outputs: pairs, saved: old.room)
        XCTAssertEqual(next.room.speakers.map(\.output), [front.id, front.id, rear.id, rear.id])
    }

    func testEverywhereUsesThePairFromEachSelectedDevice() {
        let speaker = make("Back pair")
        let outputs = [make("Kitchen"), make("Main"), speaker, make("LFE",1)]
        let room = RoomMapper.suggest(layout: .everywhere, source: UUID(), outputs: outputs).room
        XCTAssertEqual(room.speakers.count, 6)
        XCTAssertEqual(room.speakers.filter { $0.output == speaker.id }.map(\.role), [.left,.right])
    }

    func testSuggestLayoutsAcrossDeviceOrdersWithoutFillingUnknownSurrounds() {
        let source = UUID()
        let fronts = make("Studio mains")
        let avr = make("Main receiver", 6)
        let over = make("Overhead speakers")
        let behind = make("Rear balconies")
        let pairs: [([Destination], RoomLayout?)] = [
            ([fronts], .stereo),
            ([fronts, make("Cinema sub", 1)], .stereoSub),
            ([fronts, behind], .quad),
            ([avr], .fiveOne),
            ([avr, over], .fiveOneTwo),
            ([avr, behind], .sevenOne),
            ([fronts, make("Attic")], .everywhere),
            ([make("Kitchen"), make("Den"), make("Hallway")], .everywhere),
            ([avr, make("Patio")], nil),
            ([make("Basement subwoofer", 1)], nil)
        ]
        for (speakers, layout) in pairs {
            XCTAssertEqual(RoomMapper.recommendedLayout(outputs: speakers, source: source), layout, "\(speakers.map(\.name))")
            XCTAssertEqual(RoomMapper.recommendedLayout(outputs: speakers.reversed(), source: source), layout)
        }
        var map = SpeakerChannelMap.unassigned(12)
        for (i, role) in RoomLayout.sevenOneFour.roles.reversed().enumerated() { map[role] = i }
        XCTAssertEqual(RoomMapper.recommendedLayout(outputs: [make("Home Cinema", 12, map)], source: source), .sevenOneFour)
    }
}
