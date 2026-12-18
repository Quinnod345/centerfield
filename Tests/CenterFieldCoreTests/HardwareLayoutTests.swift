import AudioToolbox
import XCTest
@testable import CenterFieldCore

final class HardwareLayoutTests: XCTestCase {
    func testAirPlayCanRouteEvenWhenItCannotBeDefault() {
        XCTAssertTrue(CoreAudioRouter.canRoute(.airPlay, isDefaultCandidate: false, hidden: true))
        XCTAssertTrue(CoreAudioRouter.canRoute(.hdmi, isDefaultCandidate: false, hidden: false))
        XCTAssertFalse(CoreAudioRouter.canRoute(.virtual, isDefaultCandidate: false, hidden: true))
        XCTAssertEqual(AudioTransport(kAudioDeviceTransportTypeAirPlay), .airPlay)
    }

    func testReceiverChangeWithReusedHALUIDStaysDisconnected() throws {
        func speaker(_ id: UInt32, _ name: String) -> AudioDeviceSummary {
            .init(id: id, uid: "AirPlay", name: name, outputChannelCount: 2, speakerMap: .fallback(channelCount: 2),
                  sampleRate: 44_100, transport: .airPlay, latencyMS: 1950)
        }
        let kitchen = speaker(123, "Kitchen")
        let next = speaker(12, "Kitchen")
        let other = speaker(123, "Bedroom")
        let out = Destination(kitchen)
        let field = Field(outputs: [out])
        XCTAssertEqual(next.uid, kitchen.uid)
        XCTAssertNotEqual(other.uid, kitchen.uid)
        XCTAssertEqual(other.hardwareUID, kitchen.hardwareUID)
        XCTAssertTrue(Inventory(outputs: [next]).unavailable(field).isEmpty)
        XCTAssertEqual(Inventory(outputs: [other], defaultID: 123).unavailable(field), [out.id])
        XCTAssertEqual(Inventory().resolvingMonitors(in: field), field)
        XCTAssertEqual(Inventory(outputs: [other]).resolvingMonitors(in: field), field)
        let roundTrip = try JSONDecoder().decode(Field.self, from: JSONEncoder().encode(field))
        XCTAssertTrue(Inventory(outputs: [next]).unavailable(roundTrip).isEmpty)
    }

    func testGenericAirPlayRoutesHaveAnIdentityBoundary() {
        func output(_ object: UInt32, _ source: UInt32?) -> AudioDeviceSummary {
            .init(id: object, uid: "AirPlay", name: "AirPlay", outputChannelCount: 2,
                  speakerMap: .fallback(channelCount: 2), sampleRate: 48000, transport: .airPlay, dataSource: source)
        }
        let saved = output(122, 7)
        XCTAssertEqual(saved.uid, output(525, 7).uid)
        XCTAssertNotEqual(saved.uid, output(122, 6).uid)
        XCTAssertEqual(output(122, nil), output(122, nil))
        XCTAssertNotEqual(output(122, nil).uid, output(525, nil).uid)
        XCTAssertTrue(saved.isCurrent(in: [saved, output(525, 6)]))
        XCTAssertFalse(saved.isCurrent(in: [output(122, 6)]))
        XCTAssertFalse(saved.isCurrent(in: [saved, output(525, 7)]))
        XCTAssertFalse(saved.isCurrent(in: [output(525, 7)]))
    }

    func testCoreAudioDescriptionsTagsAndBitmaps() throws {
        let tag = try XCTUnwrap(HardwareLayout.expand(tag: kAudioChannelLayoutTag_MPEG_5_1_A, count: 6))
        XCTAssertEqual(tag, .init(center: 2, lfe: 3))
        let stereo = try XCTUnwrap(HardwareLayout.expand(tag: kAudioChannelLayoutTag_UseChannelBitmap,
                                                       bitmap: .init(rawValue: 3), count: 2))
        XCTAssertEqual(stereo, .fallback(channelCount: 2))
        let reversed = try XCTUnwrap(HardwareLayout.fromLabels([kAudioChannelLabel_Right, kAudioChannelLabel_Left]))
        XCTAssertEqual(reversed.left, 1)
        XCTAssertEqual(reversed.right, 0)
        XCTAssertNil(HardwareLayout.expand(tag: kAudioChannelLayoutTag_MPEG_5_1_A, count: 2))
        XCTAssertNil(HardwareLayout.fromLabels([kAudioChannelLabel_Left, kAudioChannelLabel_Left]))
        XCTAssertNil(HardwareLayout.fromLabels([kAudioChannelLabel_Unknown, kAudioChannelLabel_Unknown]))
    }

    func testSideBackAndHeightAreDistinct() throws {
        let map = try XCTUnwrap(HardwareLayout.fromLabels([1, 2, 3, 4, 5, 6, 10, 11, 13, 15, 16, 18]))
        XCTAssertTrue(map.isComplete)
        XCTAssertEqual(map[.leftSurround], 6)
        XCTAssertEqual(map[.rearRight], 5)
        XCTAssertEqual(map[.heightLeft], 8)
        XCTAssertEqual(map[.backHeightRight], 11)
        XCTAssertEqual(try JSONDecoder().decode(SpeakerChannelMap.self, from: JSONEncoder().encode(map)), map)
    }

    func testLiveInventoryDoesNotChangeTheMacOutput() throws {
        let router = CoreAudioRouter()
        let before = try router.defaultOutputDeviceID()
        let inventory = try Inventory.read()
        XCTAssertEqual(try router.defaultOutputDeviceID(), before)
        for output in inventory.outputs {
            XCTAssertFalse(output.hardwareUID.isEmpty)
            XCTAssertEqual(output.speakerMap.channelCount, output.outputChannelCount)
            XCTAssertGreaterThanOrEqual(output.latencyMS ?? 0, 0)
        }
    }
}
