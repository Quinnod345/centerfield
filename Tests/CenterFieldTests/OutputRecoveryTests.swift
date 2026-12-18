import CenterFieldCore
import XCTest
@testable import CenterField

final class OutputRecoveryTests: XCTestCase {
    private let mic = FieldSource(name: "Desktop", kind: .system)
    private let saved = AudioDeviceSummary(id: 1, uid: "old", name: "TV", outputChannelCount: 6,
                                           speakerMap: .init(center: 2, lfe: 3), sampleRate: 48_000,
                                           transport: .hdmi)
    private func current(_ uid: String = "new", width: Int = 8, labelled: Bool = true,
                         id: UInt32 = 45) -> AudioDeviceSummary {
        let map = width == 8 ? SpeakerChannelMap.fallback(channelCount: 8) : .fallback(channelCount: width)
        return .init(id: id, uid: uid, name: "New TV", outputChannelCount: width, speakerMap: map,
                     sampleRate: 48_000, transport: .hdmi, labelled: labelled)
    }

    private func build() throws -> Field {
        var out = Destination(saved)
        out.setTiming(.init(delayMS: 11.5, trimDB: -1), at: 2)
        out.settings.channelControls.controls[3].gainDecibels = -8
        out.settings.channelSends.sends = [.init(sourceChannel: 0, destinationChannel: 2, gainDecibels: -9, highPassHz: 92)]
        let seats = RoomLayout.fiveOne.roles.map { RoomSpeaker($0, out.id, out.map[$0]!) }
        let room = ListeningRoom(layout: .fiveOne, source: mic.id, speakers: seats)
        var field = Field(sources: [mic], outputs: [out])
        field.connect(mic.id, to: out.id)
        field.paths[0].mapping = [.init(sourceChannel: 0, destinationChannel: 2)]
        return try room.applying(to: field)
    }

    func testReviewAndMoveToNewUIDOrLargerLayoutInPlace() throws {
        for device in [current(), current("old"), current(width: 6)] {
            let inventory = Inventory(outputs: [device])
            let original = try build()
            let out = original.monitors[0]
            var draft = RoomDraft(document: .init(field: original), inventory: inventory)
            XCTAssertThrowsError(try draft.candidate(original, inventory: inventory))
            let transfer = try XCTUnwrap(draft.alternatives(to: out, in: inventory).first)
            XCTAssertTrue(transfer.followsLabels)
            try draft.replace(transfer, in: inventory)
            XCTAssertEqual(draft.included.map(\.uid), [device.uid])
            draft.includeNewDevices(inventory, document: .init(field: original))
            XCTAssertEqual(draft.choices.count, 1)
            XCTAssertEqual(draft.speaker(.init(role: .center))?.channel, 3)
            var edited = original
            let late = Equalizer([.init(.bell, 1060, 1)])
            EQTarget.channel(out, 2).write(late, to: &edited)
            let mix = try draft.candidate(edited, inventory: inventory)
            try mix.validate()
            let receiver = mix.outputs[0]
            XCTAssertEqual(receiver.id, out.id)
            XCTAssertEqual(receiver.uid, device.uid)
            XCTAssertEqual(receiver.map, device.speakerMap)
            XCTAssertEqual(receiver.settings.channelControls.controls.count, device.outputChannelCount)
            XCTAssertEqual(receiver.settings.channelControls.control(for: 2)?.gainDecibels, -8)
            XCTAssertEqual(receiver.settings.channelControls.control(for: 3)?.equalizer, late)
            XCTAssertEqual(receiver.settings.channelSends.sends[0].destinationChannel, 3)
            XCTAssertEqual(receiver.timing(3).delayMS, 11.5)
            XCTAssertEqual(receiver.timing(3).trimDB, -1)
            XCTAssertEqual(receiver.timing(2), SpeakerTiming())
            XCTAssertEqual(mix.paths[0].id, edited.paths[0].id)
            XCTAssertEqual(mix.paths[0].mapping?.first?.destinationChannel, 3)
            XCTAssertEqual(mix.room?.speakers.first { $0.role == .center }?.channel, 3)
            XCTAssertTrue(inventory.unavailable(mix).isEmpty)
            XCTAssertThrowsError(try draft.candidate(edited, inventory: .init(outputs: [saved])))
            XCTAssertThrowsError(try draft.candidate(edited, inventory: .init(outputs: [device, saved])))
        }
    }

    func testNeverStealAnOutputLoseAChannelOrGuessAnExpansion() throws {
        var field = try build()
        let old = field.outputs[0]
        let other = current("owned")
        field.outputs.append(Destination(other))
        let candidate = current(width: 6, labelled: false)
        let inventory = Inventory(outputs: [other, current("small", width: 2), current("larger", labelled: false),
                                             current("duplicate"), current("duplicate", id: 99), candidate])
        var draft = RoomDraft(document: .init(field: field), inventory: inventory)
        let options = draft.alternatives(to: old, in: inventory)
        XCTAssertEqual(options.map(\.device), [candidate])
        let numbers = try XCTUnwrap(options.first)
        XCTAssertFalse(numbers.followsLabels)
        try draft.replace(numbers, in: inventory)
        let moved = try draft.candidate(field, inventory: inventory)
        XCTAssertEqual(moved.monitors[0].timing(2), old.timing(2))
        XCTAssertEqual(moved.monitors[0].settings, old.settings)
        XCTAssertEqual(moved.monitors[1], field.monitors[1])
        XCTAssertEqual(moved.room?.speakers, field.room?.speakers)
        XCTAssertTrue(draft.evidence.values.allSatisfy { $0 == .check })
    }
}
