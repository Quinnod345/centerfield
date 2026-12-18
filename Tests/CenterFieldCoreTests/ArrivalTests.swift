import CenterFieldDSP
import XCTest
@testable import CenterFieldCore

/// A new connection is silent while its light crosses the cable, then fades
/// in. Nothing else on the desk may hear the difference.
final class ArrivalTests: XCTestCase {
    let music = FieldSource(name: "Music", kind: .application("source.music"))
    let call = FieldSource(name: "Call", kind: .application("source.call"))
    let room = Destination(name: "Living Room", deviceUID: "device.room")
    let pods = Destination(name: "AirPods", deviceUID: "device.pods")

    private func steady(_ frames: Int, _ value: Float = 0.5) -> [Float] { [Float](repeating: value, count: frames * 2) }
    private func left(_ samples: [Float]) -> [Float] { stride(from: 0, to: samples.count, by: 2).map { samples[$0] } }

    func testHoldIsExactSilenceThenAClicklessRise() throws {
        var field = Field(sources: [music], outputs: [room])
        field.connect(music.id, to: room.id)
        for latency in [0.009, 0.170, 2.0] {
            let kernel = try FieldKernel(Field(sources: [music], outputs: [room]))
            try kernel.apply(field) { _ in (latency, false) }
            let mark = try XCTUnwrap(kernel.arrivals[field.paths[0].id])
            let hold = Int(mark.holdFrames)
            XCTAssertEqual(hold, Int(((max(Arrival.floor, latency) - latency) * 48_000).rounded()))
            let frames = hold + Int(CFArrivalRamp) + 512
            let heard = left(try XCTUnwrap(kernel.render([music.id: steady(frames)], frames: frames)[room.id]))
            XCTAssertTrue(heard[..<hold].allSatisfy { $0 == 0 }, "sound before the light lands at \(latency) s")
            XCTAssertGreaterThan(heard[hold], 0)
            let rise = Array(heard[hold ..< hold + Int(CFArrivalRamp)])
            XCTAssertEqual(rise, rise.sorted())
            // A raised cosine never moves faster than π ÷ 2 ÷ ramp of full scale per sample.
            let steepest = zip(heard.dropFirst(), heard).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThanOrEqual(steepest, 0.5 * .pi / 2 / Float(CFArrivalRamp) * 1.001)
            XCTAssertEqual(heard[hold + Int(CFArrivalRamp) - 1], 0.5, accuracy: 1e-6)
            XCTAssertTrue(heard[(hold + Int(CFArrivalRamp))...].allSatisfy { $0 == 0.5 })
            print(String(format: "Arrival: latency %.0f ms, hold %d frames (%.1f ms), steepest step %.6f",
                         latency * 1000, hold, Double(hold) / 48, steepest))
        }
    }

    func testSoundLandsWithTheLightWithinAFrame() throws {
        for (latency, lead) in [(0.009, 0.0), (0.170, 0.0), (2.0, 0.0), (0.009, Arrival.reseat), (0.170, Arrival.reseat), (2.0, Arrival.reseat)] {
            let mark = Arrival(started: 100, latency: latency, lead: lead)
            // The mixer holds, then the output adds its own delay.
            let heard = mark.started + Double(mark.holdFrames) / 48_000 + latency
            XCTAssertEqual(heard, mark.landing, accuracy: 1.0 / 60)
            XCTAssertEqual(mark.front(at: mark.landing), 1)
            XCTAssertEqual(mark.front(at: mark.landing - mark.crossing), 0, accuracy: 1e-9)
            XCTAssertLessThan(mark.front(at: mark.landing - 1.0 / 120), 1)
            XCTAssertGreaterThanOrEqual(mark.hold, 0)
            print(String(format: "Landing: latency %.0f ms lead %.0f ms, light %.3f s, sound %.3f s, apart %.3f ms",
                         latency * 1000, lead * 1000, mark.wait, heard - mark.started, (heard - mark.landing) * 1000))
        }
    }

    func testAddingACableLeavesEveryOtherCableBitIdentical() throws {
        var before = Field(sources: [music, call], outputs: [room, pods])
        before.connect(call.id, to: room.id)
        var after = before
        after.connect(music.id, to: pods.id)
        let tone = (0 ..< 9_600).flatMap { i -> [Float] in
            let v = 0.25 * Float(sin(2 * Double.pi * 440 * Double(i) / 48_000))
            return [v, v]
        }
        let reference = try FieldKernel(before)
        try reference.apply(before) { _ in (0.009, false) }
        let untouched = try XCTUnwrap(reference.render([call.id: tone], frames: 9_600)[room.id])

        let kernel = try FieldKernel(before)
        try kernel.apply(before) { _ in (0.009, false) }
        let first = try XCTUnwrap(kernel.render([call.id: Array(tone[..<9_600])], frames: 4_800)[room.id])
        try kernel.apply(after) { _ in (0.009, false) }
        let second = try kernel.render([call.id: Array(tone[9_600...]), music.id: steady(4_800)], frames: 4_800)
        XCTAssertEqual(first + (second[room.id] ?? []), untouched)
        // The new cable is still on its hold for the first 151 ms.
        XCTAssertTrue(left(try XCTUnwrap(second[pods.id]))[..<4_800].allSatisfy { $0 == 0 })
    }

    func testAnArrivalHappensOnceAndSurvivesASlotChange() throws {
        var field = Field(sources: [music, call], outputs: [room, pods])
        field.connect(call.id, to: room.id)
        field.connect(music.id, to: pods.id)
        let kernel = try FieldKernel(Field(sources: [music, call], outputs: [room, pods]))
        try kernel.apply(field) { _ in (0.009, false) }
        _ = try kernel.render([call.id: steady(2_400), music.id: steady(2_400)], frames: 2_400)
        // Removing the first path moves the second into its slot mid-hold.
        var moved = field
        moved.remove(field.paths[0].id)
        try kernel.apply(moved) { _ in (0.009, false) }
        let hold = Int(try XCTUnwrap(kernel.arrivals[field.paths[1].id]).holdFrames)
        let rest = left(try XCTUnwrap(kernel.render([music.id: steady(9_600)], frames: 9_600)[pods.id]))
        XCTAssertTrue(rest[..<(hold - 2_400)].allSatisfy { $0 == 0 })
        XCTAssertGreaterThan(rest[hold - 2_400], 0)
        XCTAssertEqual(rest.last, 0.5)
        // A fader move, a mute and an unmute never repeat the hold.
        var louder = moved
        louder.paths[0].gainDB = -6
        try kernel.apply(louder) { _ in (0.009, false) }
        let edited = left(try XCTUnwrap(kernel.render([music.id: steady(512)], frames: 512)[pods.id]))
        XCTAssertTrue(edited.allSatisfy { $0 > 0.2 })
    }

    func testAReturningOutputSeatsAgainAndPlainRendersNeverHold() throws {
        var field = Field(sources: [music], outputs: [room])
        field.connect(music.id, to: room.id)
        let offline = try FieldKernel(field)
        XCTAssertEqual(try offline.render([music.id: [0.5, 0.5]], frames: 1)[room.id], [0.5, 0.5])
        XCTAssertTrue(offline.arrivals.isEmpty)

        let kernel = try FieldKernel(field)
        try kernel.apply(field) { _ in (0.009, false) }
        _ = try kernel.render([music.id: steady(24_000)], frames: 24_000)
        try kernel.apply(field) { _ in (0.009, true) }
        let mark = try XCTUnwrap(kernel.arrivals[field.paths[0].id])
        XCTAssertEqual(mark.lead, Arrival.reseat)
        XCTAssertEqual(mark.wait, Arrival.reseat + Arrival.floor, accuracy: 1e-9)
        let hold = Int(mark.holdFrames)
        let back = left(try XCTUnwrap(kernel.render([music.id: steady(24_000)], frames: 24_000)[room.id]))
        XCTAssertTrue(back[..<hold].allSatisfy { $0 == 0 })
        XCTAssertGreaterThan(back[hold], 0)
    }

    func testOutputDelayIsTheMixersBufferTheDeviceAndTheEarliestSpeakerDelay() throws {
        func device(_ id: UInt32, _ transport: AudioTransport, _ ms: Double?, buffer: Int) -> AudioDeviceSummary {
            .init(id: id, uid: "uid.\(id)", name: "Device \(id)", outputChannelCount: 2,
                  speakerMap: .fallback(channelCount: 2), sampleRate: 48_000, transport: transport, latencyMS: ms, bufferFrames: buffer)
        }
        let wired = device(1, .usb, 9, buffer: 512), air = device(2, .airPlay, nil, buffer: 4096)
        var near = Destination(wired)
        near.setTiming(.init(delayMS: 1_991), at: 0)
        near.setTiming(.init(delayMS: 1_993), at: 1)
        let far = Destination(air), call = Destination(name: "Call mix")
        let inventory = Inventory(outputs: [wired, air])
        let source = FieldSource(name: "Mac", kind: .system)
        let field = Field(sources: [source], outputs: [near, far, call], headphoneID: near.id)
        // A playback port holds one device callback, one sample and three mixer blocks.
        let plain = Double(512 + 1 + 3 * Int(CFBlock)) / 48_000
        XCTAssertEqual(Double(cf_playback_reserve(513)) / 48_000, plain)
        XCTAssertEqual(cf_playback_reserve(100), 1024, "never less than the port's floor")
        XCTAssertEqual(inventory.pathDelay(near, in: field), 0.009 + plain, accuracy: 1e-9)
        XCTAssertEqual(inventory.outputDelay(near, in: field), 2.0 + plain, accuracy: 1e-9)
        XCTAssertEqual(inventory.outputDelay(far, in: field), 2.5 + Double(4096 + 1 + 3 * Int(CFBlock)) / 48_000, accuracy: 1e-9)
        XCTAssertEqual(inventory.outputDelay(call, in: field), 0)
        // Speakers in the room share one clock, sized for the largest callback among them.
        let room = ListeningRoom(layout: .stereo, source: source.id, speakers: [.init(.left, near.id, 0), .init(.right, far.id, 0)])
        let roomed = try room.applying(to: field)
        let shared = Double(4096 + 768) / 48_000
        XCTAssertEqual(inventory.pathDelay(try XCTUnwrap(roomed.output(near.id)), in: roomed), 0.009 + shared, accuracy: 1e-9)
        XCTAssertEqual(inventory.pathDelay(try XCTUnwrap(roomed.output(far.id)), in: roomed), 2.5 + shared, accuracy: 1e-9)
        XCTAssertEqual(Arrival.transit(latency: 0.009), Arrival.glance)
        XCTAssertEqual(Arrival.transit(latency: 2.0), 2.0)
    }
}
