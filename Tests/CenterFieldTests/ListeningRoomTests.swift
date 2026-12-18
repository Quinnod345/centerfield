import XCTest
@testable import CenterField
@testable import CenterFieldCore

@MainActor final class ListeningRoomTests: XCTestCase {
    private func devices() -> Inventory {
        let box = AudioDeviceSummary(id: 4, uid: "avr", name: "Receiver", outputChannelCount: 6, speakerMap: .init(center: 2, lfe: 3),
                                     sampleRate: 48_000, transport: .hdmi, latencyMS: 30)
        let top = AudioDeviceSummary(id: 5, uid: "wireless", name: "Ceiling", outputChannelCount: 2, speakerMap: .fallback(channelCount: 2),
                                     sampleRate: 44_100, transport: .airPlay, latencyMS: 2060)
        let second = AudioDeviceSummary(id: 6, uid: "other", name: "Kitchen", outputChannelCount: 1, speakerMap: .fallback(channelCount: 1),
                                        sampleRate: 48_000, transport: .usb, latencyMS: 26)
        return .init(outputs: [box, top, second], defaultID: 4)
    }

    private func studio() throws -> (CenterFieldViewModel, ConfigurationStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        let source = FieldSource(name: "System", kind: .system)
        let receiver = Destination(devices().outputs[0])
        var graph = Field(sources: [source], outputs: [receiver])
        graph.connect(source.id, to: receiver.id)
        try StudioStore(beside: legacy).write(.init(field: graph))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (CenterFieldViewModel(store: legacy, observeLifecycle: false, devices: devices(), review: true), legacy)
    }

    func testPreviewingACeilingPairChangesNothingUntilAccepted() throws {
        let (model, _) = try studio()
        let saved = model.document
        let editor = RoomEditor(model)
        editor.open()
        XCTAssertNil(editor.suggested)
        let pair = editor.draft.choices[1].id
        let left = RoomSeat(role: .left)
        editor.swap(left, .init(role: .right))
        editor.edit { $0.toggle(pair) }
        let before = editor.draft
        XCTAssertTrue(editor.canSuggest)
        editor.showSuggestion(true)
        let preview = try XCTUnwrap(editor.preview)
        XCTAssertEqual(preview.room.layout, .fiveOneTwo)
        XCTAssertEqual(preview.room.speakers.count, 8)
        XCTAssertEqual(preview.speaker(.init(role: .heightLeft))?.output, pair)
        XCTAssertEqual(preview.speaker(left)?.channel, 1)
        XCTAssertEqual(before, editor.draft)
        XCTAssertEqual(saved, model.document)
        editor.showSuggestion(false)
        XCTAssertNil(editor.preview)
        XCTAssertEqual(before, editor.draft)
        editor.useSuggestion()
        XCTAssertEqual(editor.draft, preview)
        XCTAssertFalse(editor.canSuggest)
        XCTAssertEqual(saved, model.document)
        editor.undo()
        XCTAssertEqual(before, editor.draft)
        editor.redo()
        editor.apply()
        XCTAssertEqual(model.field.room?.layout, .fiveOneTwo)
        XCTAssertEqual(model.field.room?.speakers.count, 8)
    }

    func testManualCalibrationInputCannotSilentlyChangeToADifferentMic() throws {
        let (model, _) = try studio()
        let reference = InputDevice(id: 71, name: "Seat", uid: "seat", channels: 4, rate: 48000)
        let wrong = InputDevice(id: 71, name: "Seat", uid: "new", channels: 4, rate: 48000)
        let mic = InputDevice(id: 86, name: "Seat", uid: "seat", channels: 4, rate: 44100)
        var connected = devices()
        connected.inputs = [reference]
        model.useInventory(connected)
        let editor = RoomEditor(model)
        editor.open()
        editor.chooseMic(reference, channel: 2)
        XCTAssertEqual(editor.micChannel, 2)
        connected.inputs = [wrong]
        model.useInventory(connected)
        editor.refresh()
        XCTAssertNil(editor.microphone)
        connected.inputs = [wrong, mic]
        model.useInventory(connected)
        editor.refresh()
        XCTAssertEqual(editor.microphone, mic)
        XCTAssertEqual(editor.micChannel, 2)
        XCTAssertFalse(model.measuring)
        XCTAssertFalse(model.isRouteActive)
    }

    func testRoomTransactionMergeReopenWithSceneAndUndo() throws {
        let (model, url) = try studio()
        let original = model.field
        let editor = RoomEditor(model)
        editor.open()
        let id = editor.draft.choices[1].id
        editor.edit { $0.toggle(id) }
        editor.edit { $0.suggest(.fiveOneTwo, retaining: $0.room) }
        let l = RoomSeat(role: .left), r = RoomSeat(role: .right)
        editor.swap(l,r)
        XCTAssertEqual(editor.draft.speaker(l)?.channel, 1)
        editor.undo()
        XCTAssertEqual(editor.draft.speaker(l)?.channel, 0)
        editor.redo()
        XCTAssertEqual(editor.draft.speaker(l)?.channel, 1)
        editor.estimate()
        XCTAssertNil(editor.warning)
        let front = try XCTUnwrap(editor.draft.speaker(l))
        XCTAssertEqual(editor.draft.timing(front.address).delayMS, 2030)
        XCTAssertEqual(model.field, original)
        model.changeEQ(.path(original.paths[0].id)) { $0 = Equalizer([.init(.bell, 1400, 2)]) }
        let afterEQ = model.field
        editor.apply()
        XCTAssertNil(editor.warning)
        XCTAssertEqual(model.field.room?.speakers.count, 8)
        XCTAssertEqual(model.field.paths.count, 2)
        XCTAssertEqual(model.field.paths[0].equalizer, afterEQ.paths[0].equalizer)
        XCTAssertEqual(model.field.output(front.output)?.timing(1).delayMS, 2030)
        editor.undo()
        XCTAssertEqual(model.field, afterEQ)
        editor.redo()
        XCTAssertEqual(model.field.room?.speakers.count, 8)
        model.saveScene(named: "Projector")
        let saved = model.field
        editor.remove()
        XCTAssertNil(model.field.room)
        XCTAssertEqual(model.field.paths, afterEQ.paths)
        model.flushSave()
        let reopened = CenterFieldViewModel(store: url, observeLifecycle: false, devices: devices(), review: true)
        reopened.recall(try XCTUnwrap(reopened.document.scenes.first))
        XCTAssertEqual(reopened.field, saved)
        reopened.flushSave()
        let file = try XCTUnwrap(StudioStore(beside: url).read())
        XCTAssertEqual(file.field, saved)
        editor.close()
    }

    func testCancelledScrubRestoresTimingEvidenceAndRedoHistory() throws {
        let (model, _) = try studio()
        let editor = RoomEditor(model)
        editor.open()
        editor.estimate()
        let reading = editor.draft
        let address = try XCTUnwrap(editor.speaker?.address)
        XCTAssertEqual(reading.timing(address).basis, .device)
        editor.beginScrub()
        for n in 1...100 { editor.adjust(address, \.trimDB, value: Double(n)/10) }
        editor.endScrub(cancelled: false)
        let edited = editor.draft
        XCTAssertEqual(edited.timing(address).trimDB, 10)
        editor.undo()
        XCTAssertEqual(editor.draft, reading)
        editor.beginScrub()
        editor.adjust(address, \.delayMS, value: 105.25)
        editor.endScrub(cancelled: true)
        XCTAssertEqual(editor.draft, reading)
        XCTAssertTrue(editor.canRedo)
        editor.redo()
        XCTAssertEqual(editor.draft, edited)
    }

    func testDraftChecksHardwareAndStaleMap() throws {
        let (model, _) = try studio()
        var draft = RoomDraft(document: model.document, inventory: devices())
        let out = try XCTUnwrap(draft.choices.first)
        let lost = AudioDeviceSummary(id: 80, uid: out.uid, name: "Receiver", outputChannelCount: 6, speakerMap: .fallback(channelCount: 6),
                                      sampleRate: 48_000, transport: .hdmi, labelled: false)
        let changed = Inventory(outputs: [lost])
        XCTAssertThrowsError(try draft.candidate(model.field, inventory: changed))
        draft.checkChannels(out.id, in: changed)
        XCTAssertEqual(try draft.candidate(model.field, inventory: changed).monitors.first?.labelled, false)
        let duplicate = Inventory(outputs: [lost, lost])
        XCTAssertThrowsError(try draft.candidate(model.field, inventory: duplicate))
        model.change { $0.outputs[0].setTiming(.init(delayMS: 44), at: 0) }
        XCTAssertFalse(draft.isCurrent(model.field))
        XCTAssertThrowsError(try draft.candidate(model.field, inventory: changed))
    }

    func testEmptyDeskBuildsOneSystemInputAndNeverRoutesToExcludedSpeakers() throws {
        let base = StudioDocument(field: Field())
        let inventory = devices()
        var draft = RoomDraft(document: base, inventory: inventory)
        let ids = draft.choices.map(\.id)
        XCTAssertEqual(draft.selected, [ids[0]])
        draft.toggle(ids[1])
        draft.toggle(ids[2])
        draft.suggest(.everywhere, retaining: nil)
        let both = try draft.candidate(base.field, inventory: inventory)
        XCTAssertEqual(both.paths.count, 3)
        XCTAssertEqual(both.sources.map(\.kind), [.system])
        XCTAssertEqual(both.room?.speakers.count, 5)
        let a = RoomSeat(role: .left, zone: ids[0])
        let b = RoomSeat(role: .right, zone: ids[1])
        XCTAssertFalse(draft.canMove(a, to: b))
        draft.move(a, to: .init(role: .right, zone: ids[0]))
        draft.toggle(ids[2])
        XCTAssertEqual(draft.speaker(a)?.channel, 1)
        XCTAssertFalse(draft.room.outputIDs.contains(ids[2]))
        let next = try draft.candidate(base.field, inventory: inventory)
        XCTAssertEqual(next.paths.count, 2)
        XCTAssertEqual(next.outputs.count, 2)
    }

    func testAllLayoutsHaveDistinctDragTargetsAndTimingShowsResidual() {
        for layout in RoomLayout.allCases where layout != .everywhere {
            let seats = layout.roles.map { RoomSeat(role: $0) }
            let floor = RoomGeometry(size: CGSize(width: 413, height: 366), seats: seats)
            for item in seats {
                let p = floor.point(item)
                XCTAssertTrue((32...381).contains(p.x) && (34...330).contains(p.y))
                for other in seats where item != other {
                    let q = floor.point(other)
                    XCTAssertEqual(floor.nearest(to: q, from: item), other)
                    XCTAssertGreaterThan(hypot(p.x - q.x, p.y - q.y), 62)
                }
            }
        }
        let aligned = ArrivalScale([.init(delayMS: 28.5, arrivalMS: 10), .init(arrivalMS: 38.5)])
        XCTAssertEqual(aligned.residual, 0)
        let mixed = ArrivalScale([.init(delayMS: 10), .init(arrivalMS: 38.5)])
        XCTAssertNil(mixed.residual)
        let partial = ArrivalScale([.init(delayMS: 28, arrivalMS: 10), .init(arrivalMS: 38.5)])
        XCTAssertEqual(partial.residual, 0.5)
    }

    func testCheckIsAReadOnlyObservationThatExpiresWithTheRoom() throws {
        let (model, _) = try studio()
        let editor = RoomEditor(model)
        editor.open()
        editor.estimate()
        let before = editor.draft
        let original = model.document
        let a = try XCTUnwrap(editor.speaker?.address)
        let reading = SpeakerTiming(basis: .microphone, arrivalMS: 74.7, levelDB: -22, confidence: 0.99)
        let samples = Dictionary(uniqueKeysWithValues: editor.room.speakers.map { ($0.address, reading) })
        let proof = try RoomVerification(readings: samples)
        try editor.acceptVerification(proof)
        XCTAssertEqual(editor.draft, before)
        XCTAssertEqual(model.document, original)
        XCTAssertEqual(editor.displayTiming(a).arrivalMS, 74.7)
        XCTAssertEqual(editor.verification?.spreadMS, 0)
        editor.beginScrub()
        editor.adjust(a, \.delayMS, value: 13)
        XCTAssertNil(editor.verification)
        editor.endScrub(cancelled: true)
        XCTAssertEqual(editor.verification, proof)
        editor.adjust(a, \.delayMS, value: 8)
        XCTAssertNil(editor.verification)
        XCTAssertEqual(editor.displayTiming(a).arrivalMS, 30)
        editor.undo()
        try editor.acceptVerification(proof)
        editor.apply()
        XCTAssertEqual(editor.verification, proof)
        XCTAssertNil(model.field.outputs[0].timing(a.channel).confidence)
        editor.close()
        XCTAssertNil(editor.verification)
    }

    func testReviewCannotStartTestOrOpenMicrophone() throws {
        let (model, _) = try studio()
        let editor = RoomEditor(model)
        editor.open()
        editor.audition()
        XCTAssertNil(model.testingSpeaker)
        editor.measure()
        editor.checkSync()
        XCTAssertFalse(model.measuring)
        XCTAssertNil(model.cancelMeasurement)
    }
}
