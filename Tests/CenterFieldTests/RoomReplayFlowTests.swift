import AppKit
import XCTest
@testable import CenterFieldCore
@testable import CenterField

/// The replay inside the room: what plays, when the room locks, and how a
/// person gets back out. Time is stepped by hand so every moment is exact.
@MainActor final class RoomReplayFlowTests: XCTestCase {
    private func studio() throws -> CenterFieldViewModel {
        let box = AudioDeviceSummary(id: 4, uid: "avr", name: "Receiver", outputChannelCount: 6, speakerMap: .init(center: 2, lfe: 3),
                                     sampleRate: 48_000, transport: .hdmi, latencyMS: 30)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        let system = FieldSource(name: "System", kind: .system)
        let receiver = Destination(box)
        var graph = Field(sources: [system], outputs: [receiver])
        graph.connect(system.id, to: receiver.id)
        try StudioStore(beside: legacy).write(.init(field: graph))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let model = CenterFieldViewModel(store: legacy, observeLifecycle: false, devices: .init(outputs: [box], defaultID: 4), review: true)
        addTeardownBlock { @MainActor in model.shutdown() }
        return model
    }

    /// Give every speaker a measured arrival, and a delay that leaves `residual` ms between first and last.
    private func measure(_ editor: RoomEditor, residual: Double) {
        let speakers = editor.room.speakers
        let last = 37.2 + 2.4 * Double(speakers.count - 1)
        editor.edit { state in
            for (index, speaker) in speakers.enumerated() {
                let arrival = 37.2 + 2.4 * Double(index)
                let delay = index == 0 ? last - arrival - residual : last - arrival
                state.setTiming(.init(delayMS: delay, basis: .microphone, arrivalMS: arrival), at: speaker.address)
            }
        }
    }

    override func setUp() async throws { Haptic.silenced = true }

    func testAReplayNeedsEverySpeakerHeardAndOpensOnWhatTheMicrophoneHeard() throws {
        let model = try studio()
        model.cables.manual = 100
        model.openRoom()
        let editor = model.room
        XCTAssertGreaterThanOrEqual(editor.room.speakers.count, 2)
        XCTAssertNil(editor.replayable, "nothing has been heard yet")
        editor.beginReplay()
        XCTAssertNil(editor.replay)

        measure(editor, residual: 0.2)
        let desk = model.document
        let replay = try XCTUnwrap(editor.replayable)
        XCTAssertEqual(replay.voices.count, editor.room.speakers.count)
        XCTAssertEqual(replay.spreadMS(.measured), 2.4 * Double(replay.voices.count - 1), accuracy: 1e-9)
        XCTAssertEqual(replay.spreadMS(.synced), 0.2, accuracy: 1e-9)
        editor.page = .layout
        editor.beginReplay()
        XCTAssertEqual(editor.replay, replay)
        XCTAssertEqual(editor.page, .timing)
        XCTAssertEqual(editor.take, .measured)
        XCTAssertTrue(editor.playing)
        XCTAssertFalse(editor.audible, "a review never drives the speakers")
        let run = try XCTUnwrap(editor.run)
        XCTAssertEqual(run.begins, 100.05, accuracy: 1e-9, "the first ring leaves as the take starts")
        XCTAssertEqual(model.document, desk, "watching a replay changes nothing on the desk")
        XCTAssertFalse(model.isRouteActive, "and starts no playback")
        // Every speaker lands on its measured time, at the one slow factor.
        for voice in replay.voices {
            XCTAssertEqual(run.lands(voice) - run.origin, (voice.arrivalMS - 37.2) * replay.slow / 1000, accuracy: 1e-9)
        }
    }

    func testTheRoomLocksOnceWithItsRingAndOnlyWhenItIsInStep() throws {
        let model = try studio()
        let clock = model.cables
        clock.manual = 100
        model.openRoom()
        let editor = model.room
        measure(editor, residual: 0.2)
        let ticks = Haptic.fired
        editor.beginReplay()
        var run = try XCTUnwrap(editor.run)

        // The measured take never locks, however long it is watched.
        clock.manual = run.lastLanding + 0.4
        editor.settle(at: clock.now)
        XCTAssertFalse(editor.locked)
        XCTAssertEqual(Haptic.fired, ticks)
        XCTAssertEqual(editor.take, .measured)

        // Then the same room with its delays follows on its own.
        clock.manual = run.ends
        editor.settle(at: clock.now)
        XCTAssertEqual(editor.take, .synced)
        run = try XCTUnwrap(editor.run)
        XCTAssertEqual(run.begins, clock.now + 0.05, accuracy: 1e-9)
        XCTAssertTrue(run.locks)
        XCTAssertLessThan(run.lastLanding - run.origin, 1.0 / 60, "this room lands inside one frame")

        clock.manual = run.lastLanding - 0.001
        editor.settle(at: clock.now)
        XCTAssertFalse(editor.locked, "no lock before the last speaker has landed")
        XCTAssertEqual(Haptic.fired, ticks, "and no tick without one")
        clock.manual = run.lastLanding
        editor.settle(at: clock.now)
        XCTAssertTrue(editor.locked)
        XCTAssertEqual(editor.locks, 1)
        XCTAssertEqual(Haptic.fired, ticks + 1, "one tick, with the ring")
        for step in 1 ... 40 {
            clock.manual = run.lastLanding + Double(step) / 60
            editor.settle(at: clock.now)
        }
        XCTAssertEqual(Haptic.fired, ticks + 1, "the lock ticks once however many frames it is on screen")
        XCTAssertTrue(editor.playing)
        clock.manual = run.ends
        editor.settle(at: clock.now)
        XCTAssertFalse(editor.playing, "a finished replay asks for no more frames")
        XCTAssertTrue(editor.locked, "and the ring stays")
        XCTAssertEqual(editor.run, run)

        // Playing it again locks again, once.
        editor.play(.synced)
        XCTAssertFalse(editor.locked)
        run = try XCTUnwrap(editor.run)
        clock.manual = run.ends
        editor.settle(at: clock.now)
        XCTAssertEqual(editor.locks, 2)
        XCTAssertEqual(Haptic.fired, ticks + 2)
        XCTAssertFalse(editor.playing)
    }

    func testARoomThreeMillisecondsApartNeverLocks() throws {
        let model = try studio()
        let clock = model.cables
        clock.manual = 40
        model.openRoom()
        let editor = model.room
        measure(editor, residual: 3)
        let ticks = Haptic.fired
        editor.beginReplay()
        for _ in 0 ..< 2 {
            let run = try XCTUnwrap(editor.run)
            XCTAssertFalse(run.locks)
            clock.manual = run.ends
            editor.settle(at: clock.now)
        }
        XCTAssertEqual(editor.take, .synced)
        XCTAssertFalse(editor.playing)
        XCTAssertFalse(editor.locked)
        XCTAssertEqual(editor.locks, 0)
        XCTAssertEqual(Haptic.fired, ticks, "the trackpad stays quiet when there is no lock to see")
    }

    func testARoomWithNoDelaysPlaysOnlyWhatWasMeasured() throws {
        let model = try studio()
        let clock = model.cables
        clock.manual = 10
        model.openRoom()
        let editor = model.room
        editor.edit { state in
            for (index, speaker) in editor.room.speakers.enumerated() {
                state.setTiming(.init(basis: .microphone, arrivalMS: 30 + Double(index)), at: speaker.address)
            }
        }
        editor.beginReplay()
        let run = try XCTUnwrap(editor.run)
        clock.manual = run.ends
        editor.settle(at: clock.now)
        XCTAssertEqual(editor.take, .measured, "there is no second take to show")
        XCTAssertFalse(editor.playing)
    }

    func testEscapeEditsAndClosingAllEndAReplayAndKeepTheDraft() throws {
        let model = try studio()
        model.cables.manual = 5
        model.openRoom()
        let editor = model.room
        measure(editor, residual: 0.2)
        let draft = editor.draft

        editor.beginReplay()
        model.leaveRoom()
        XCTAssertNil(editor.replay, "Escape leaves the replay first")
        XCTAssertNil(editor.run)
        XCTAssertFalse(editor.playing)
        XCTAssertTrue(model.roomOpen, "and the room stays open")
        XCTAssertEqual(editor.page, .timing)
        XCTAssertEqual(editor.draft, draft)

        editor.beginReplay()
        editor.page = .layout
        XCTAssertNil(editor.replay, "another page takes the stage back")

        editor.beginReplay()
        editor.undo()
        XCTAssertNil(editor.replay, "a replay never outlives the timing it was showing")
        editor.redo()
        XCTAssertEqual(editor.draft, draft)

        editor.beginReplay()
        XCTAssertNotNil(editor.replay)
        model.closeRoom()
        XCTAssertNil(editor.replay)
        model.openRoom()
        XCTAssertEqual(model.room.draft, draft, "the unapplied timing is still there")
        XCTAssertNil(model.room.replay, "and nothing is playing")
    }
}
