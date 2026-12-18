import AppKit
import XCTest
@testable import CenterFieldCore
@testable import CenterField

/// The desk's motion, measured. Every limit here is one of the numbers the
/// redesign promised, so a failure names the promise that broke.
@MainActor final class CableMotionTests: XCTestCase {
    private let music = FieldSource(name: "Music", kind: .application("example.music"))
    private let mic = FieldSource(name: "Mic", kind: .input("interface"))
    private let speakers = Destination(name: "Speakers", deviceUID: "interface")
    private let desk = Destination(name: "Desk", deviceUID: "second")
    private let bus = Destination(name: "Call")
    private let size = CGSize(width: 1120, height: 497)
    private let frame: CGFloat = 1.0 / 240

    private func layout(_ field: Field) -> DeskLayout { DeskLayout(size: size, field: field, shortcuts: []) }

    private var routes: [Cable] {
        [Cable(start: CGPoint(x: 300, y: 120), end: CGPoint(x: 820, y: 120), bend: 0, bias: 0.5),
         Cable(start: CGPoint(x: 300, y: 90), end: CGPoint(x: 820, y: 400), bend: 0, bias: 0.5),
         Cable(start: CGPoint(x: 300, y: 380), end: CGPoint(x: 820, y: 110), bend: 47, bias: 0.71),
         Cable(start: CGPoint(x: 250, y: 200), end: CGPoint(x: 620, y: 240), bend: -47, bias: 0.29),
         Cable(start: CGPoint(x: 820, y: 180), end: CGPoint(x: 820, y: 330), bend: 0, bias: -150)]
    }

    /// Seconds until the strand rests, and the furthest it strayed on the way.
    private func settle(_ strand: inout Strand, limit: Double = 3) -> (time: Double, swing: CGFloat) {
        var time = 0.0, swing: CGFloat = 0
        while !strand.resting, time < limit {
            strand.step(frame)
            time += Double(frame)
            swing = max(swing, strand.deviation)
        }
        return (time, swing)
    }

    override func setUp() async throws { Haptic.silenced = true }

    // MARK: A desk with weight

    func testASeatedCableSettlesInTimeAndThenStopsCompletely() {
        var slowest = 0.0
        for route in routes {
            for (level, speed) in [(CGFloat(0), CGFloat(0)), (0.5, 400), (1, 900), (1, 4000)] {
                var strand = Strand(heldFrom: route.start, at: route.end)
                strand.seat(on: route, kick: CableStage.kick(level: level, speed: speed), at: 0)
                let result = settle(&strand)
                slowest = max(slowest, result.time)
                XCTAssertLessThanOrEqual(result.time, 0.45, "level \(level), speed \(speed)")
                XCTAssertEqual(strand.deviation, 0, "a resting cable is exactly on the curve the pointer hits")
                XCTAssertEqual(strand.speed, 0)
                let rest = strand.points
                for _ in 0 ..< 240 { strand.step(frame) }
                XCTAssertEqual(strand.points, rest, "nothing moves once it has stopped")
                XCTAssertEqual(strand.tip, route.end)
            }
        }
        print(String(format: "Slowest seat to rest: %.0f ms (limit 450)", slowest * 1000))
    }

    func testThePluckGrowsWithTheSoundAndStaysBounded() {
        var last: CGFloat = 0
        var swings = [CGFloat]()
        for step in 0 ... 10 {
            let level = CGFloat(step) / 10
            let kick = CableStage.kick(level: level, speed: 600)
            XCTAssertGreaterThan(kick, last)
            last = kick
            var strand = Strand(resting: routes[0])
            strand.seat(on: routes[0], kick: kick, at: 0)
            swings.append(settle(&strand).swing)
        }
        XCTAssertEqual(swings, swings.sorted(), "a louder cable twangs further")
        XCTAssertGreaterThan(swings[10], swings[0] * 1.8)
        let hardest = CableStage.kick(level: 4, speed: 90_000)
        XCTAssertEqual(hardest, CableStage.kick(level: 1, speed: DeskMotion.pluck.limit / DeskMotion.pluck.speed))
        var strand = Strand(resting: routes[0])
        strand.seat(on: routes[0], kick: hardest, at: 0)
        let most = settle(&strand).swing
        XCTAssertLessThan(most, 12, "even the hardest release stays a twang, not a swing")
        XCTAssertLessThan(CableStage.kick(level: 0, speed: 0), CableStage.kick(level: 0, speed: 500))
        print(String(format: "Twang from quiet to full: %.1f to %.1f pt, hardest %.1f pt", swings[0], swings[10], most))
    }

    func testACarriedPlugIsThePointerAndOnlyAnOpenSocketPullsIt() {
        let start = CGPoint(x: 300, y: 200)
        var strand = Strand(heldFrom: start, at: start)
        for i in 1 ... 40 {
            let hand = CGPoint(x: 300 + CGFloat(i) * 9, y: 200 + sin(CGFloat(i) / 4) * 60)
            strand.carry(to: hand, magnet: nil)
            strand.step(frame * 4)
            XCTAssertEqual(strand.tip, hand, "the plug never lags the hand")
            XCTAssertEqual(strand.points.last, hand)
            XCTAssertEqual(strand.points.first, start)
        }
        let hand = CGPoint(x: 700, y: 220), socket = CGPoint(x: 742, y: 236)
        var time = 0.0
        strand.carry(to: hand, magnet: socket)
        while hypot(strand.tip.x - socket.x, strand.tip.y - socket.y) > 1, time < 1 { strand.step(frame); time += Double(frame) }
        XCTAssertLessThan(time, 0.2, "the plug reaches an open socket quickly")
        strand.carry(to: hand, magnet: nil)
        time = 0
        while hypot(strand.tip.x - hand.x, strand.tip.y - hand.y) > 1, time < 1 { strand.step(frame); time += Double(frame) }
        XCTAssertLessThan(time, 0.2, "and comes back to the hand as quickly")
        var held = strand
        XCTAssertLessThanOrEqual(settle(&held).time, 0.6)
        XCTAssertEqual(held.tip, hand, "a still hand leaves a still cable")
    }

    func testOneSocketWakesWellBeforeTheHandArrivesAndNeverTwo() throws {
        var field = Field(sources: [music, mic], outputs: [speakers, desk, bus])
        field.connect(mic.id, to: bus.id)
        let l = layout(field)
        let start = try XCTUnwrap(l.sourcePoints[music.id])
        let sockets = l.sockets(for: music.id)
        XCTAssertEqual(sockets.count, 3)
        var shortest = Double.infinity
        for output in field.outputs {
            let end = try XCTUnwrap(l.outputPoints[output.id])
            for pace in [CGFloat(350), 700, 1200, 2000] {
                for arc in [CGFloat(0), 70, -70] {
                    let length = hypot(end.x - start.x, end.y - start.y)
                    let duration = Double(length / pace)
                    var aim: DropTarget?
                    var woke: Double?, entered: Double?
                    var changes = 0
                    var time = 0.0
                    let hand = DeskPointer()
                    while time <= duration {
                        let u = CGFloat(time / duration)
                        let point = CGPoint(x: start.x + (end.x - start.x) * u,
                                            y: start.y + (end.y - start.y) * u + arc * sin(.pi * u))
                        let velocity = hand.travel(to: point, time: time)
                        let over = l.destination(at: point)
                        let next = over ?? Aim.wake(hand: point, velocity: velocity, sockets: sockets, holding: aim)
                        if next != aim { changes += 1 }
                        aim = next
                        if aim == .output(output.id), woke == nil { woke = time }
                        if over == .output(output.id), entered == nil { entered = time }
                        if aim != .output(output.id), entered == nil { woke = nil }
                        time += 1.0 / 120
                    }
                    let lead = try XCTUnwrap(entered) - (try XCTUnwrap(woke))
                    shortest = min(shortest, lead)
                    XCTAssertGreaterThanOrEqual(lead, 0.08, "\(output.name) at \(pace) pt/s, arc \(arc)")
                    XCTAssertLessThanOrEqual(changes, 4, "the aim does not flicker between sockets")
                }
            }
        }
        print(String(format: "Shortest wake before the drop area: %.0f ms (limit 80)", shortest * 1000))
        // One answer at most, whatever the hand does, and none for a still hand
        // away from every socket or for a socket that would refuse the cable.
        XCTAssertNil(Aim.wake(hand: CGPoint(x: l.width / 2, y: 40), velocity: .zero, sockets: sockets))
        XCTAssertNil(Aim.wake(hand: start, velocity: CGVector(dx: -900, dy: 0), sockets: sockets))
        XCTAssertFalse(l.sockets(for: mic.id).contains { $0.target == .output(bus.id) })
    }

    func testAimHoldsItsSocketThroughAJitteryHand() throws {
        let field = Field(sources: [music], outputs: [speakers, desk, bus])
        let l = layout(field)
        let sockets = l.sockets(for: music.id)
        let a = try XCTUnwrap(l.outputPoints[speakers.id]), b = try XCTUnwrap(l.outputPoints[desk.id])
        let between = CGPoint(x: a.x - 60, y: (a.y + b.y) / 2)
        var aim = Aim.wake(hand: CGPoint(x: between.x, y: between.y - 3), velocity: .zero, sockets: sockets)
        XCTAssertEqual(aim, .output(speakers.id))
        var changes = 0
        for i in 0 ..< 60 {
            let wobble = CGPoint(x: between.x, y: between.y + (i.isMultiple(of: 2) ? 4 : -4))
            let next = Aim.wake(hand: wobble, velocity: .zero, sockets: sockets, holding: aim)
            if next != aim { changes += 1 }
            aim = next
        }
        XCTAssertLessThanOrEqual(changes, 1, "a hand held between two sockets keeps one of them")
    }

    // MARK: It keeps your place

    func testALostOutputLeavesItsPlugHangingBelowTheSocket() {
        for route in routes.prefix(4) {
            var strand = Strand(resting: route)
            strand.unseat(at: 10)
            XCTAssertEqual(strand.phase, .hanging)
            let result = settle(&strand)
            XCTAssertLessThanOrEqual(result.time, 0.9)
            XCTAssertEqual(strand.tip.x - route.end.x, DeskMotion.rest.width, accuracy: 0.001)
            XCTAssertEqual(strand.tip.y - route.end.y, DeskMotion.rest.height, accuracy: 0.001)
            XCTAssertGreaterThan(strand.tip.y, route.end.y, "the plug is below its socket, in view")
            XCTAssertEqual(strand.points.first, route.start, "it never leaves its source")
            XCTAssertEqual(strand.reach(at: 10 + DeskMotion.drain), 0, "its light has drained")
            XCTAssertEqual(strand.reach(at: 10), 1)
            // The same place is where a cable to an already missing output opens.
            XCTAssertEqual(Strand(resting: route, hanging: true).tip, strand.tip)
        }
    }

    func testAReturningOutputTakesItsPlugBackInTime() {
        var slowest = 0.0
        for route in routes.prefix(4) {
            var strand = Strand(resting: route, hanging: true)
            strand.rise()
            var time = 0.0, seated = false
            while !seated, time < 1 { seated = strand.step(frame); time += Double(frame) }
            XCTAssertTrue(seated)
            XCTAssertEqual(time, Arrival.reseat, accuracy: Double(frame) * 1.01)
            XCTAssertLessThanOrEqual(time, 0.35)
            XCTAssertEqual(strand.tip.x, route.end.x, accuracy: 0.001)
            XCTAssertEqual(strand.tip.y, route.end.y, accuracy: 0.001)
            strand.seat(on: route, kick: CableStage.kick(level: 0.6, speed: 0) * 0.6, at: time)
            let result = settle(&strand)
            slowest = max(slowest, time + result.time)
            XCTAssertEqual(strand.deviation, 0)
            XCTAssertLessThanOrEqual(result.time, 0.45)
            // The mixer waits the same time before the sound comes back.
            let mark = Arrival(started: 0, latency: 0.009, lead: Arrival.reseat)
            XCTAssertEqual(mark.landing - mark.crossing, time, accuracy: Double(frame) * 1.01)
        }
        print(String(format: "Plug back in its socket: %.0f ms (limit 350); at rest by %.0f ms", Arrival.reseat * 1000, slowest * 1000))
    }

    // MARK: Sound arrives

    func testACableDrawnWithoutAHandMeetsItsSocketWhenItsSoundLands() {
        for route in routes {
            var strand = Strand(extending: route)
            XCTAssertEqual(strand.tip, route.start)
            var time = 0.0, seated = false
            while !seated, time < 1 { seated = strand.step(frame); time += Double(frame) }
            let wired = Arrival(started: 0, latency: 0.009)
            XCTAssertEqual(time, wired.landing, accuracy: 1.0 / 60, "plug and sound land within a frame")
            XCTAssertEqual(strand.tip.x, route.end.x, accuracy: 0.001)
            XCTAssertEqual(strand.tip.y, route.end.y, accuracy: 0.001)
        }
    }

    func testLightCrossesEachCableInThatOutputsDelay() {
        let id = UUID()
        for (name, latency) in [("wired", 0.009), ("Bluetooth", 0.17), ("AirPlay", 2.0)] {
            let transit = Arrival.transit(latency: latency)
            XCTAssertEqual(transit, max(Arrival.glance, latency))
            var track = LightTrack()
            // A single beat leaves the source at t = 1.
            var time = 0.0
            while time < 1 + transit + 0.5 {
                track.append([id: abs(time - 1) < 0.004 ? 1 : 0], at: time)
                time += 1.0 / 240
            }
            for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
                // The beat is at `fraction` along the cable when it has been
                // travelling for that share of the output's delay.
                let when = 1 + fraction * transit
                XCTAssertGreaterThan(track.level(id, at: when - fraction * transit), 0.9, "\(name) at \(fraction)")
                XCTAssertEqual(track.level(id, at: when + 0.05 - fraction * transit), 0, "\(name) has moved on")
            }
            // It reaches the socket exactly one delay after it left.
            XCTAssertGreaterThan(track.level(id, at: (1 + transit) - 1 * transit), 0.9)
        }
        XCTAssertGreaterThanOrEqual(LightTrack.memory, 2.5, "long enough to hold an AirPlay crossing")
    }

    func testTheLightFrontReachesTheSocketAsTheSoundLands() {
        for latency in [0.009, 0.17, 2.0] {
            for lead in [0.0, Arrival.reseat] {
                let mark = Arrival(started: 100, latency: latency, lead: lead)
                var strand = Strand(resting: routes[0])
                strand.lightFrom = mark.landing - mark.crossing
                strand.landing = mark.landing
                XCTAssertEqual(strand.reach(at: mark.landing - mark.crossing), 0, accuracy: 1e-9)
                XCTAssertEqual(strand.reach(at: mark.landing), 1, accuracy: 1e-9)
                XCTAssertEqual(strand.reach(at: mark.landing - mark.crossing / 2), 0.5, accuracy: 1e-9)
                XCTAssertLessThan(strand.reach(at: mark.landing - 1.0 / 60), 1)
                XCTAssertEqual(strand.reach(at: mark.landing + 5), 1)
                // The engine starts the sound on the same clock.
                XCTAssertEqual(mark.started + Double(mark.holdFrames) / 48_000 + latency, mark.landing, accuracy: 1.0 / 48_000)
            }
        }
    }

    func testLightHistoryIsBoundedInterpolatedAndKnowsSilence() {
        let id = UUID()
        var track = LightTrack()
        XCTAssertNil(track.lastSound)
        XCTAssertEqual(track.level(id, at: 1), 0)
        track.append([id: 0], at: 0)
        track.append([id: 1], at: 0.1)
        track.append([id: 0], at: 0.2)
        XCTAssertEqual(track.level(id, at: 0.05), 0.5, accuracy: 1e-6)
        XCTAssertEqual(track.level(id, at: 0.15), 0.5, accuracy: 1e-6)
        XCTAssertEqual(track.level(id, at: -1), 0)
        XCTAssertEqual(track.level(id, at: 9), 0)
        XCTAssertEqual(track.lastSound, 0.1)
        track.append([id: 1], at: 0.15)
        XCTAssertEqual(track.times.count, 3, "time never runs backwards")
        for i in 0 ..< 2000 { track.append([id: 0], at: 0.3 + Double(i) / 100) }
        XCTAssertLessThan(track.times.count, Int(LightTrack.memory * 100) + 4)
        XCTAssertTrue(track.silent)
        track.clear()
        XCTAssertNil(track.lastSound)
    }
}
