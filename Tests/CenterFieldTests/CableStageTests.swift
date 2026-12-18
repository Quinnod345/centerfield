import AppKit
import Combine
import XCTest
@testable import CenterFieldCore
@testable import CenterField

/// The stage that owns every cable on the desk, driven on a frozen clock.
@MainActor final class CableStageTests: XCTestCase {
    private let music = FieldSource(name: "Music", kind: .application("example.music"))
    private let speakers = Destination(name: "Speakers", deviceUID: "interface")
    private let desk = Destination(name: "Desk", deviceUID: "second")
    private let size = CGSize(width: 1120, height: 497)

    private func layout(_ field: Field) -> DeskLayout { DeskLayout(size: size, field: field, shortcuts: []) }

    private func stage(_ field: Field, still: Bool = false) -> CableStage {
        let stage = CableStage()
        stage.manual = 50
        stage.sync(layout(field), missing: [], still: still)
        return stage
    }

    private func levels(_ peaks: [UUID: Float], arrivals: [UUID: Arrival] = [:]) -> Levels {
        var value = Levels()
        value.peaks = peaks
        value.arrivals = arrivals
        return value
    }

    override func setUp() async throws { Haptic.silenced = true }

    func testAHandSeatsACableOnceWithExactlyOneTick() throws {
        var field = Field(sources: [music], outputs: [speakers, desk])
        let stage = stage(field)
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id]), end = try XCTUnwrap(l.outputPoints[speakers.id])
        stage.carry(from: start, to: CGPoint(x: (start.x + end.x) / 2, y: end.y + 40), socket: nil)
        stage.advance(0.1)
        stage.carry(from: start, to: CGPoint(x: end.x - 20, y: end.y + 6), socket: end)
        stage.advance(0.15)
        XCTAssertEqual(try XCTUnwrap(stage.carried).tip.x, end.x, accuracy: 1, "an open socket takes the plug")
        let ticks = Haptic.fired
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        stage.seat(id, level: 0.8, speed: 500, delay: 0.009)
        XCTAssertEqual(Haptic.fired, ticks, "nothing ticks before the seat is drawn")
        stage.sync(layout(field), missing: [], still: false)
        XCTAssertEqual(stage.seats, 1)
        XCTAssertEqual(Haptic.fired, ticks + 1)
        XCTAssertNil(stage.carried)
        let strand = try XCTUnwrap(stage.strands[id])
        XCTAssertEqual(strand.phase, .seated)
        XCTAssertNotNil(strand.ring(at: stage.now), "the tick has a ring on screen")
        XCTAssertTrue(stage.wantsFrames)
        stage.advance(0.5)
        XCTAssertTrue(try XCTUnwrap(stage.strands[id]).resting)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).deviation, 0)
        XCTAssertFalse(stage.wantsFrames)
        // A fader move, a mute or any later layout never seats it again.
        for _ in 0 ..< 5 { stage.sync(layout(field), missing: [], still: false); stage.advance(0.05) }
        XCTAssertEqual(stage.seats, 1)
        XCTAssertEqual(Haptic.fired, ticks + 1)
    }

    func testAPlugDroppedOnAnOutputThatIsNotThereHangsWithNoTick() throws {
        var field = Field(sources: [music], outputs: [speakers])
        let stage = stage(field)
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id]), end = try XCTUnwrap(l.outputPoints[speakers.id])
        stage.carry(from: start, to: CGPoint(x: end.x - 12, y: end.y + 4), socket: end)
        stage.advance(0.2)
        let ticks = Haptic.fired
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        stage.seat(id, level: 0.8, speed: 300, delay: 0.009)
        stage.sync(layout(field), missing: [speakers.id], still: false)
        XCTAssertNil(stage.carried)
        let strand = try XCTUnwrap(stage.strands[id])
        XCTAssertEqual(strand.phase, .hanging, "the cable is kept, waiting by its socket")
        XCTAssertNil(strand.ring(at: stage.now), "nothing seated, so no ring")
        XCTAssertEqual(stage.seats, 0)
        XCTAssertEqual(Haptic.fired, ticks, "and no tick")
        stage.advance(1.2)
        let hung = try XCTUnwrap(stage.strands[id])
        XCTAssertTrue(hung.resting)
        XCTAssertEqual(hung.tip.x - end.x, DeskMotion.rest.width, accuracy: 0.001)
        XCTAssertEqual(hung.tip.y - end.y, DeskMotion.rest.height, accuracy: 0.001)
        // When the output comes back the plug goes in by itself, still without a tick.
        stage.sync(layout(field), missing: [], still: false)
        stage.advance(0.6)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .seated)
        XCTAssertEqual(Haptic.fired, ticks)
        // Reduce Motion reaches the same place at once.
        let quiet = self.stage(Field(sources: [music], outputs: [speakers]), still: true)
        quiet.carry(from: start, to: end, socket: end)
        quiet.seat(id, level: 0.8, speed: 300, delay: 0.009)
        quiet.sync(layout(field), missing: [speakers.id], still: true)
        let still = try XCTUnwrap(quiet.strands[id])
        XCTAssertEqual(still.phase, .hanging)
        XCTAssertTrue(still.resting)
        XCTAssertEqual(still.tip.y - end.y, DeskMotion.rest.height, accuracy: 0.001)
        XCTAssertEqual(quiet.seats, 0)
        XCTAssertEqual(Haptic.fired, ticks)
    }

    func testAMissedDropReelsBackWithNoTick() throws {
        let field = Field(sources: [music], outputs: [speakers])
        let stage = stage(field)
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id])
        let ticks = Haptic.fired
        stage.carry(from: start, to: CGPoint(x: 500, y: 60), socket: nil)
        stage.advance(0.1)
        stage.drop()
        XCTAssertNil(stage.carried)
        XCTAssertEqual(stage.loose.count, 1)
        XCTAssertTrue(stage.wantsFrames)
        stage.advance(0.5)
        XCTAssertTrue(stage.loose.isEmpty, "the cable has gone back into its source")
        XCTAssertFalse(stage.wantsFrames)
        // A release that promised a cable the desk then refused.
        stage.carry(from: start, to: CGPoint(x: 500, y: 60), socket: nil)
        stage.seat(UUID(), level: 1, speed: 900, delay: 0)
        stage.sync(l, missing: [], still: false)
        XCTAssertNil(stage.carried)
        XCTAssertEqual(stage.loose.count, 1)
        XCTAssertEqual(stage.seats, 0)
        XCTAssertEqual(Haptic.fired, ticks, "no seat on screen, so no tick")
    }

    func testCablesMadeAndRemovedWithoutAHandTravelOnTheirOwn() throws {
        var field = Field(sources: [music], outputs: [speakers, desk])
        let first = try XCTUnwrap(field.connect(music.id, to: desk.id))
        let stage = stage(field)
        XCTAssertTrue(try XCTUnwrap(stage.strands[first]).resting, "a desk opens with its cables in place")
        XCTAssertFalse(stage.wantsFrames)
        let ticks = Haptic.fired
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        stage.sync(layout(field), missing: [], still: false)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .extending)
        stage.advance(Arrival.floor - 1.0 / 60)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .extending)
        stage.advance(2.0 / 60)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .seated, "it meets its socket as its sound lands")
        stage.advance(0.5)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).deviation, 0)
        XCTAssertEqual(Haptic.fired, ticks, "a cable no hand carried does not tick the trackpad")
        field.remove(id)
        stage.sync(layout(field), missing: [], still: false)
        XCTAssertNil(stage.strands[id])
        XCTAssertEqual(stage.loose.count, 1)
        stage.advance(0.5)
        XCTAssertTrue(stage.loose.isEmpty)
        XCTAssertTrue(try XCTUnwrap(stage.strands[first]).resting, "its neighbour never stirred")
    }

    func testALostOutputHangsAndItsReturnSeatsThroughTheStage() throws {
        var field = Field(sources: [music], outputs: [speakers])
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        let stage = stage(field)
        let l = layout(field)
        let socket = try XCTUnwrap(l.outputPoints[speakers.id])
        stage.sync(l, missing: [speakers.id], still: false)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .hanging)
        stage.advance(1)
        let hung = try XCTUnwrap(stage.strands[id])
        XCTAssertTrue(hung.resting)
        XCTAssertEqual(hung.tip, CGPoint(x: socket.x + DeskMotion.rest.width, y: socket.y + DeskMotion.rest.height))
        XCTAssertFalse(stage.wantsFrames)
        for _ in 0 ..< 3 { stage.sync(l, missing: [speakers.id], still: false) }
        XCTAssertTrue(try XCTUnwrap(stage.strands[id]).resting, "it stays put for as long as the output is away")
        stage.sync(l, missing: [], still: false)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .rising)
        stage.advance(Arrival.reseat + 1.0 / 120)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).phase, .seated)
        XCTAssertNotNil(try XCTUnwrap(stage.strands[id]).ring(at: stage.now))
        stage.advance(0.5)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).tip, socket)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).deviation, 0)
    }

    func testReduceMotionReachesTheSameStatesWithNoTravel() throws {
        var field = Field(sources: [music], outputs: [speakers, desk])
        let moving = stage(field), still = stage(field, still: true)
        var travel: CGFloat = 0
        /// Run both desks for a second. The still one must not move a point.
        func run(_ missing: Set<UUID> = []) {
            moving.sync(layout(field), missing: missing, still: false)
            still.sync(layout(field), missing: missing, still: true)
            let before = still.strands.mapValues(\.points)
            XCTAssertFalse(still.wantsFrames)
            XCTAssertTrue(still.loose.isEmpty)
            for _ in 0 ..< 60 {
                still.advance(1.0 / 60)
                for (id, strand) in still.strands {
                    for (a, b) in zip(strand.points, before[id] ?? []) { travel += hypot(a.x - b.x, a.y - b.y) }
                }
            }
            moving.advance(1.2)
            XCTAssertEqual(Set(moving.strands.keys), Set(still.strands.keys))
            for (id, strand) in moving.strands {
                let other = still.strands[id]!
                XCTAssertEqual(strand.phase, other.phase)
                XCTAssertTrue(strand.resting && other.resting)
                for (a, b) in zip(strand.points, other.points) {
                    XCTAssertEqual(a.x, b.x, accuracy: 0.001)
                    XCTAssertEqual(a.y, b.y, accuracy: 0.001)
                }
            }
        }
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id]), end = try XCTUnwrap(l.outputPoints[speakers.id])
        // A hand carries a cable to an open socket. Without motion the plug is
        // either at the pointer or in the socket, never between.
        for stage in [moving, still] { stage.carry(from: start, to: CGPoint(x: end.x - 24, y: end.y + 8), socket: end) }
        XCTAssertEqual(try XCTUnwrap(still.carried).tip, end)
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        for stage in [moving, still] { stage.seat(id, level: 1, speed: 800, delay: 0.009) }
        run()
        XCTAssertNil(try XCTUnwrap(still.strands[id]).ring(at: still.now), "no ring opens either")
        XCTAssertEqual(still.seats, 1, "the seat still happened, and still ticks")
        // A second cable from a menu, then the output goes and comes back.
        let second = try XCTUnwrap(field.connect(music.id, to: desk.id))
        run()
        run([desk.id])
        XCTAssertEqual(try XCTUnwrap(still.strands[second]).phase, .hanging)
        run()
        field.remove(second)
        run()
        XCTAssertEqual(travel, 0, "Reduce Motion: every state reached with no travel")
    }

    func testSilenceAndAStillHandAskForNoFrames() throws {
        var field = Field(sources: [music], outputs: [speakers])
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        let stage = stage(field)
        func feed(_ peak: Float) {
            stage.feed(levels([music.id: peak, id: peak]), field: field, missing: []) { _ in 0.009 }
        }
        for _ in 0 ..< 90 { feed(0); stage.advance(1.0 / 30) }
        XCTAssertFalse(stage.wantsFrames, "three seconds of silence wants nothing drawn")
        XCTAssertEqual(stage.level(id), 0)
        feed(0.5)
        XCTAssertTrue(stage.wantsFrames, "sound moves the light")
        XCTAssertGreaterThan(stage.level(id), 0.5)
        var frames = 0
        while stage.wantsFrames, frames < 600 { stage.advance(1.0 / 30); feed(0); frames += 1 }
        let tail = Double(frames) / 30
        XCTAssertLessThan(tail, Arrival.glance + 0.25, "and stops once the last of it has crossed")
        // With the travelling light switched off, sound still lights the cable
        // by level alone and no frame is asked for.
        stage.sync(layout(field), missing: [], still: false, travelling: false)
        feed(0.5)
        XCTAssertFalse(stage.wantsFrames)
        XCTAssertGreaterThan(stage.level(id), 0.5)
        stage.halt()
        XCTAssertEqual(stage.level(id), 0)
    }

    func testANewCablesLightIsItsSourceUntilTheSoundLands() throws {
        var field = Field(sources: [music], outputs: [speakers])
        let stage = stage(field)
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        stage.sync(layout(field), missing: [], still: false)
        let mark = Arrival(started: stage.now, latency: 0.009)
        let held = levels([music.id: 0.5, id: 0], arrivals: [id: mark])
        stage.feed(held, field: field, missing: []) { _ in 0.009 }
        let strand = try XCTUnwrap(stage.strands[id])
        XCTAssertEqual(strand.landing, mark.landing)
        XCTAssertEqual(strand.lightFrom, mark.landing - mark.crossing)
        XCTAssertEqual(stage.level(id), Double(Ink.meter(0.5)), accuracy: 1e-6,
                       "the mixer holds the cable silent, so the light shows what is on its way")
        XCTAssertEqual(strand.reach(at: stage.now), 0, accuracy: 1e-9)
        stage.advance(mark.crossing / 2)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).reach(at: stage.now), 0.5, accuracy: 0.01)
        stage.advance(mark.crossing / 2 + 0.01)
        stage.feed(levels([music.id: 0.5, id: 0.25], arrivals: [id: mark]), field: field, missing: []) { _ in 0.009 }
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).reach(at: stage.now), 1)
        XCTAssertEqual(stage.level(id), Double(Ink.meter(0.25)), accuracy: 1e-6, "then it shows what the cable carries")
        // The same mark on every later poll starts nothing new.
        let from = try XCTUnwrap(stage.strands[id]).lightFrom
        stage.advance(1)
        stage.feed(levels([music.id: 0.5, id: 0.25], arrivals: [id: mark]), field: field, missing: []) { _ in 0.009 }
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).lightFrom, from)
        // A muted cable carries no light whatever its source is doing.
        field.paths[0].muted = true
        stage.feed(levels([music.id: 0.9, id: 0]), field: field, missing: []) { _ in 0.009 }
        XCTAssertEqual(stage.level(id), 0)
    }

    func testSeatingRedrawsTheLayerThatDrawsTheHandsCable() throws {
        var field = Field(sources: [music], outputs: [speakers, desk])
        let stage = stage(field)
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id]), end = try XCTUnwrap(l.outputPoints[speakers.id])
        stage.carry(from: start, to: CGPoint(x: end.x - 20, y: end.y + 6), socket: end)
        // Let go while the cable is still swinging, as a hand does.
        stage.advance(0.03)
        XCTAssertTrue(stage.wantsFrames)
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        var told = 0
        let watching = stage.objectWillChange.sink { told += 1 }
        defer { watching.cancel() }
        let held = stage.stamp
        stage.seat(id, level: 0.5, speed: 300, delay: 0.009)
        // The seat itself is drawn by the layout pass that follows, which
        // cannot publish. Without this, the layer over the nodes keeps its
        // last picture and the cable stays in the hand's place beside its
        // seated self.
        XCTAssertEqual(told, 1, "the layer that draws the hand's cable was not told to draw again")
        XCTAssertNotEqual(stage.stamp, held, "and would have kept its last picture")
        let promised = stage.stamp
        stage.sync(layout(field), missing: [], still: false)
        XCTAssertNil(stage.carried, "one cable, not two")
        XCTAssertTrue(stage.loose.isEmpty)
        XCTAssertNotEqual(stage.stamp, promised)
        // A cable let go over nothing tells that layer too.
        stage.carry(from: start, to: CGPoint(x: start.x + 90, y: start.y + 50), socket: nil)
        told = 0
        stage.drop()
        XCTAssertEqual(told, 1)
        XCTAssertNil(stage.carried)
    }

    func testALayerThatStandsStillIsCounted() async throws {
        let field = Field(sources: [music], outputs: [speakers])
        let stage = CableStage()
        let l = layout(field)
        stage.sync(l, missing: [], still: false)
        let start = try XCTUnwrap(l.sourcePoints[music.id])
        stage.carry(from: start, to: CGPoint(x: start.x + 60, y: start.y + 30), socket: nil)
        stage.carry(from: start, to: CGPoint(x: start.x + 160, y: start.y + 90), socket: nil)
        for _ in 0 ..< 50 where !stage.active { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(stage.active, "a cable in the hand asks for frames")
        let began = Date()
        func tick(_ index: Int) -> Date { began.addingTimeInterval(Double(index) / 60) }
        // Both layers draw every frame, in either order.
        for i in 0 ..< 10 {
            stage.drawing(over: false, at: tick(i), stamp: stage.stamp)
            stage.drawing(over: true, at: tick(i), stamp: stage.stamp)
        }
        for i in 10 ..< 20 {
            stage.drawing(over: true, at: tick(i), stamp: stage.stamp)
            stage.drawing(over: false, at: tick(i), stamp: stage.stamp)
        }
        // The same frame drawn twice is one frame.
        stage.drawing(over: false, at: tick(19), stamp: stage.stamp)
        XCTAssertEqual(stage.lagging, 0)
        // The two timelines can be a frame apart: one frame late is not standing still.
        stage.drawing(over: false, at: tick(20), stamp: stage.stamp)
        stage.drawing(over: false, at: tick(21), stamp: stage.stamp)
        stage.drawing(over: true, at: tick(21), stamp: stage.stamp)
        XCTAssertEqual(stage.lagging, 0)
        // The cables go on drawing and the layer over them does not.
        for i in 22 ..< 32 { stage.drawing(over: false, at: tick(i), stamp: stage.stamp) }
        XCTAssertEqual(stage.lagging, 8, "every frame from the second one the hand's cable stood still for")
        // A pause between frames is not a missed frame.
        stage.drawing(over: true, at: tick(31), stamp: stage.stamp)
        stage.drawing(over: false, at: tick(60), stamp: stage.stamp)
        XCTAssertEqual(stage.lagging, 8)
        stage.drop()
    }

    func testAFrontTheHandStartedKeepsItsStart() throws {
        var field = Field(sources: [music], outputs: [speakers])
        let stage = stage(field)
        stage.feed(levels([music.id: 0.5]), field: field, missing: []) { _ in 0.17 }
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id]), end = try XCTUnwrap(l.outputPoints[speakers.id])
        stage.carry(from: start, to: end, socket: end)
        let id = try XCTUnwrap(field.connect(music.id, to: speakers.id))
        let released = stage.now
        stage.seat(id, level: 0.7, speed: 300, delay: 0.17)
        stage.sync(layout(field), missing: [], still: false)
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).lightFrom, released, "light leaves as the plug seats")
        XCTAssertEqual(try XCTUnwrap(stage.strands[id]).transit, 0.17, "and crosses in the output's own delay")
        stage.advance(0.012)
        let mark = Arrival(started: released + 0.004, latency: 0.17)
        stage.feed(levels([music.id: 0.5, id: 0], arrivals: [id: mark]), field: field, missing: []) { _ in 0.17 }
        let strand = try XCTUnwrap(stage.strands[id])
        XCTAssertEqual(strand.lightFrom, released, "the mixer's clock sets where the front lands, not where it began")
        XCTAssertEqual(strand.landing, mark.landing)
        XCTAssertEqual(strand.reach(at: mark.landing), 1, accuracy: 1e-9)
    }
}
