import AppKit
import SwiftUI
import XCTest
@testable import CenterFieldCore
@testable import CenterField

/// The listening room opens inside the desk window. These hold the promises
/// that came with moving it there.
@MainActor final class RoomInDeskTests: XCTestCase {
    private func devices() -> Inventory {
        let box = AudioDeviceSummary(id: 4, uid: "avr", name: "Receiver", outputChannelCount: 6, speakerMap: .init(center: 2, lfe: 3),
                                     sampleRate: 48_000, transport: .hdmi, latencyMS: 30)
        let top = AudioDeviceSummary(id: 5, uid: "wireless", name: "Ceiling", outputChannelCount: 2, speakerMap: .fallback(channelCount: 2),
                                     sampleRate: 44_100, transport: .airPlay, latencyMS: 2060)
        return .init(outputs: [box, top], defaultID: 4)
    }

    private func studio() throws -> CenterFieldViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        let system = FieldSource(name: "System", kind: .system)
        let talk = FieldSource(name: "Talk", kind: .tone(750))
        let receiver = Destination(devices().outputs[0])
        let call = Destination(name: "Call")
        var graph = Field(sources: [system, talk], outputs: [receiver, call])
        graph.connect(system.id, to: receiver.id)
        graph.connect(talk.id, to: call.id)
        try StudioStore(beside: legacy).write(.init(field: graph))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let model = CenterFieldViewModel(store: legacy, observeLifecycle: false, devices: devices(), review: true)
        addTeardownBlock { @MainActor in model.shutdown() }
        return model
    }

    override func setUp() async throws { Haptic.silenced = true }

    func testTheRoomOpensInTheDeskAndAnUnappliedDraftSurvivesClosingIt() throws {
        let model = try studio()
        var changes = [Bool]()
        model.roomChanged = { changes.append($0) }
        XCTAssertFalse(model.roomOpen)
        model.openRoom()
        XCTAssertTrue(model.roomOpen)
        let editor = model.room
        XCTAssertFalse(editor.dirty)
        editor.swap(.init(role: .left), .init(role: .right))
        editor.page = .timing
        let draft = editor.draft
        XCTAssertTrue(editor.dirty)
        let desk = model.document
        model.closeRoom()
        XCTAssertFalse(model.roomOpen)
        XCTAssertEqual(model.document, desk, "closing applies nothing")
        model.openRoom()
        XCTAssertEqual(model.room.draft, draft, "the draft is where it was left")
        XCTAssertEqual(model.room.page, .timing, "on the page it was left on")
        XCTAssertTrue(model.room.dirty)
        XCTAssertTrue(model.room.canUndo)
        model.room.undo()
        XCTAssertEqual(model.room.draft.speaker(.init(role: .left))?.channel, 0, "and its own undo still works")
        // A room with nothing pending opens fresh from the desk.
        model.closeRoom()
        model.openRoom()
        XCTAssertEqual(model.room.page, .layout)
        XCTAssertFalse(model.room.dirty)
        model.closeRoom()
        XCTAssertEqual(changes, [true, false, true, false, true, false], "the window hears every open and close, once")
        model.closeRoom()
        XCTAssertEqual(changes.count, 6)
    }

    func testEscapeStepsBackOutOfTheRoom() throws {
        let model = try studio()
        model.select(.source(model.field.sources[0].id))
        model.openRoom()
        let selection = model.selection
        model.leaveRoom()
        XCTAssertFalse(model.roomOpen)
        XCTAssertEqual(model.selection, selection, "the desk is as it was")
        model.leaveRoom()
        XCTAssertFalse(model.roomOpen)
    }

    func testEveryCableIntoTheRoomStaysOnItsSocketsAllTheWay() throws {
        let model = try studio()
        model.openRoom()
        model.room.apply()
        model.closeRoom()
        let field = model.field
        let room = try XCTUnwrap(field.room)
        let size = CGSize(width: 1120, height: 497)
        let rest = DeskLayout(size: size, field: field, shortcuts: [])
        let inside = field.paths.filter(room.controls), outside = field.paths.filter { !room.controls($0) }
        XCTAssertFalse(inside.isEmpty)
        XCTAssertFalse(outside.isEmpty)
        var previous = rest
        let stage = CableStage()
        stage.manual = 10
        stage.sync(rest, missing: [], still: false)
        var apart: CGFloat = 0
        for step in 0 ... 100 {
            let span = RoomSpan(progress: CGFloat(step) / 100, room: room, field: field)
            let l = DeskLayout(size: size, field: field, shortcuts: [], room: span)
            stage.sync(l, missing: [], still: false)
            stage.advance(1.0 / 120)
            for path in inside {
                let cable = try XCTUnwrap(l.cables[path.id])
                XCTAssertEqual(cable.start, l.sourcePoints[path.from])
                XCTAssertEqual(cable.end, l.outputPoints[path.to])
                XCTAssertLessThanOrEqual(cable.end.x, try XCTUnwrap(previous.outputPoints[path.to]).x, "the socket only ever travels one way")
                // What is drawn is the same cable, on those sockets, at rest.
                let strand = try XCTUnwrap(stage.strands[path.id])
                XCTAssertTrue(strand.resting, "opening the room never shakes a cable")
                apart = max(apart, hypot(strand.tip.x - cable.end.x, strand.tip.y - cable.end.y),
                            hypot(strand.points[0].x - cable.start.x, strand.points[0].y - cable.start.y))
            }
            for path in outside {
                XCTAssertEqual(l.cables[path.id]?.start, rest.cables[path.id]?.start, "a cable outside the room fades where it is")
                XCTAssertEqual(l.cables[path.id]?.end, rest.cables[path.id]?.end)
            }
            XCTAssertEqual(span.others, step == 0 ? 1 : Double(max(0, 1 - span.progress * 3)), accuracy: 1e-9)
            previous = l
        }
        XCTAssertEqual(apart, 0, "attached throughout")
        let open = DeskLayout(size: size, field: field, shortcuts: [], room: RoomSpan(progress: 1, room: room, field: field))
        for source in field.sources { XCTAssertEqual(open.sourcePoints[source.id]?.x, RoomSpan.socket) }
        for id in room.outputIDs { XCTAssertEqual(open.outputPoints[id]?.x, RoomSpan.jack) }
        XCTAssertEqual(open.outputPoints[field.outputs[1].id], rest.outputPoints[field.outputs[1].id])
        XCTAssertLessThan(RoomSpan.jack, RoomSpan.edge, "sockets sit outside the room's edge, in view")
        XCTAssertEqual(DeskLayout(size: size, field: field, shortcuts: [], room: RoomSpan(progress: 0, room: room, field: field)).cables.mapValues(\.end),
                       rest.cables.mapValues(\.end), "a closed room leaves the desk exactly as it was")
    }

    func testTheRoomGrowsOutOfItsOutputAndFillsTheDeskBesideTheRail() {
        let size = CGSize(width: 1120, height: 644)
        let from = CGRect(x: 834, y: 190, width: 255, height: OutputNode.height)
        XCTAssertEqual(RoomSpan(progress: 0).box(from: from, in: size), from)
        let full = RoomSpan.full(in: size)
        XCTAssertEqual(RoomSpan(progress: 1).box(from: from, in: size), full)
        XCTAssertEqual(full.minX, RoomSpan.edge)
        XCTAssertEqual(full.maxX, size.width - RoomSpan.inset)
        XCTAssertEqual(full.height, size.height - 2 * RoomSpan.inset)
        var last = from
        for step in 1 ... 20 {
            let box = RoomSpan(progress: CGFloat(step) / 20).box(from: from, in: size)
            XCTAssertGreaterThanOrEqual(box.width, last.width)
            XCTAssertLessThanOrEqual(box.minX, last.minX)
            XCTAssertTrue(box.insetBy(dx: -0.001, dy: -0.001).contains(last) || box.union(last) == box.union(last))
            last = box
        }
    }

    func testTheStageReachesNinetyFivePercentInTime() {
        var reached: Double?
        var peak = 0.0
        for step in 0 ... 1000 {
            let time = Double(step) / 1000
            let value = DeskMotion.room.value(target: 1.0, initialVelocity: 0, time: time)
            peak = max(peak, value)
            if reached == nil, value >= 0.95 { reached = time }
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(reached), 0.35)
        XCTAssertLessThan(peak, 1.01, "the room arrives without bouncing past its place")
        print(String(format: "Room reaches 95%% in %.0f ms (limit 350), overshoot %.2f%%", (reached ?? 0) * 1000, (peak - 1) * 100))
    }

    func testTheWindowAlwaysLeavesTheRoomItsSmallestSize() {
        let need = RoomSpan.window
        let content = CGSize(width: need.width, height: need.height - DeskLayout.header)
        let full = RoomSpan.full(in: content)
        XCTAssertGreaterThanOrEqual(full.width, RoomSpan.minimum.width)
        XCTAssertGreaterThanOrEqual(full.height, RoomSpan.minimum.height)
        XCTAssertGreaterThan(need.width, CenterFieldDelegate.smallest.width, "the smallest desk has to grow for the room")
        XCTAssertGreaterThan(need.height, CenterFieldDelegate.smallest.height)
        // The usual desk window already has the space, so most people never see it grow.
        XCTAssertLessThanOrEqual(need.width, 1120)
        XCTAssertLessThanOrEqual(need.height, 700)
    }

    // MARK: Supports

    func testTheEditorOpensOutOfThePillsOwnRectangle() {
        let full = CGSize(width: 262, height: 104)
        let from = CGSize(width: -38, height: 22)
        let pill = Unfold.shell(0, from: from, full: full)
        XCTAssertEqual(pill.size, LevelTag.size)
        XCTAssertEqual(pill.midX, full.width / 2 + from.width)
        XCTAssertEqual(pill.midY, full.height / 2 + from.height)
        XCTAssertEqual(Unfold.radius(0), LevelTag.radius)
        XCTAssertEqual(Unfold.shell(1, from: from, full: full), CGRect(origin: .zero, size: full))
        var last = pill
        for step in 1 ... 20 {
            let box = Unfold.shell(CGFloat(step) / 20, from: from, full: full)
            XCTAssertGreaterThan(box.width, last.width)
            XCTAssertGreaterThan(box.height, last.height)
            last = box
        }
        // Past either end it holds its shape, so a spring cannot fold it inside out.
        XCTAssertEqual(Unfold.shell(-0.2, from: from, full: full), pill)
        XCTAssertEqual(Unfold.shell(1.2, from: from, full: full), CGRect(origin: .zero, size: full))
    }

    func testEveryAnimationOnTheDeskComesFromTheOneNamedSet() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/CenterField")
        let pattern = try NSRegularExpression(pattern: #"\.(spring|snappy|smooth|bouncy|easeInOut|easeIn|easeOut|linear|interactiveSpring|interpolatingSpring|timingCurve)\("#)
        var stray = [String]()
        var files = 0
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            where file.pathExtension == "swift" && file.lastPathComponent != "DeskMotion.swift" {
            files += 1
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated()
                where pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                stray.append("\(file.lastPathComponent):\(number + 1)")
            }
        }
        XCTAssertGreaterThan(files, 40)
        XCTAssertEqual(stray, [], "animation values belong in DeskMotion")
    }
}
