import CoreAudio
import XCTest
@testable import CenterFieldCore

final class RoomRoutingTests: XCTestCase {
    let source = FieldSource(name: "Program", kind: .application("test"), channels: 6)
    let device = AudioDeviceSummary(id: 11, uid: "receiver", name: "Theater", outputChannelCount: 6,
                                    speakerMap: .fallback(channelCount: 6), sampleRate: 48_000, transport: .hdmi)

    func testEveryLabelOrderPreservesTheWholeRoom() throws {
        var output = Destination(device)
        let original = output.map
        let roles = RoomLayout.fiveOne.roles
        let eq = Equalizer([.init(.bell, 1014, 2.5)])
        let filter = EQTarget.channel(output, original.center!)
        output.settings.channelSends.sends = [.init(sourceChannel: original.left!, destinationChannel: original.leftSurround!,
                                                    gainDecibels: -9, highPassHz: 91)]
        output.settings.channelSends.sends[0].equalizer = eq
        output.settings.channelControls.controls[original.right!].gainDecibels = -4
        output.setTiming(.init(delayMS: 300, trimDB: -1), at: original.lfe!)
        let manual = SignalPath(from: source.id, to: output.id, mapping: [
            .init(sourceChannel: 0, destinationChannel: original.leftSurround!)
        ])
        var graph = Field(sources: [source], outputs: [output], paths: [manual])
        filter.write(eq, to: &graph)
        let room = ListeningRoom(layout: .fiveOne, source: source.id,
                                 speakers: roles.map { .init($0, output.id, original[$0]!) })
        let saved = try room.applying(to: graph)
        var doc = StudioDocument(field: saved)
        doc.remember(saved.outputs[0])
        let profile = try XCTUnwrap(doc.profiles.first)
        var testCount = 0
        func check(_ order: [Int]) throws {
            var map = SpeakerChannelMap.unassigned(6)
            for (i, role) in roles.enumerated() { map[role] = order[i] }
            let changed = AudioDeviceSummary(id: UInt32(33 + testCount), uid: device.uid, name: "AVR",
                                             outputChannelCount: 6, speakerMap: map, sampleRate: 44_100)
            let inventory = Inventory(outputs: [changed])
            let reconnected = inventory.resolvingMonitors(in: saved)
            let next = reconnected.outputs[0]
            XCTAssertEqual(next.map, map)
            XCTAssertEqual(next.settings.channelControls.control(for: map.right!)?.gainDecibels, -4)
            XCTAssertEqual(next.settings.channelControls.control(for: map.center!)?.equalizer, eq)
            XCTAssertEqual(filter.equalizer(in: reconnected), eq)
            XCTAssertEqual(next.timing(map.lfe!).delayMS, 300)
            XCTAssertEqual(next.settings.channelSends.sends[0].sourceChannel, map.left)
            XCTAssertEqual(next.settings.channelSends.sends[0].destinationChannel, map.leftSurround)
            XCTAssertEqual(next.settings.channelSends.sends[0].equalizer, eq)
            XCTAssertEqual(next.settings.channelSends.sends[0].highPassHz, 91)
            XCTAssertEqual(reconnected.paths[0].mapping?.first?.destinationChannel, map.leftSurround)
            XCTAssertEqual(reconnected.room?.speakers.map(\.channel), order)
            XCTAssertEqual(reconnected, inventory.resolvingMonitors(in: reconnected))
            let restored = Destination(changed, profile: profile)
            XCTAssertEqual(restored.settings, next.settings)
            XCTAssertEqual(restored.timings, next.timings)
            let links = reconnected.channelMix(for: reconnected.paths[0])
            for role in roles {
                XCTAssertTrue(links.contains { $0.connection == .init(sourceChannel: original[role]!, destinationChannel: map[role]!) })
            }
            XCTAssertEqual(Inventory(outputs: [device]).resolvingMonitors(in: reconnected), saved)
            try reconnected.validate()
            testCount += 1
        }
        func walk(_ chosen: [Int], _ rest: [Int]) throws {
            if rest.isEmpty { try check(chosen); return }
            for n in rest { try walk(chosen + [n], rest.filter { $0 != n }) }
        }
        try walk([], Array(0..<6))
        print("Receiver permutations checked end-to-end in graph and profile:", testCount)
        XCTAssertEqual(testCount, 720)
    }

    func testUnknownAndIncompatibleHardwareRequireReview() throws {
        let out = Destination(device)
        let graph = Field(outputs: [out])
        func inventory(_ width: Int, _ uid: String, labelled: Bool = true) -> Inventory {
            .init(outputs: [.init(id: 11, uid: uid, name: "Theater", outputChannelCount: width,
                                 speakerMap: .fallback(channelCount: width), sampleRate: 48000, labelled: labelled)])
        }
        for missing in [inventory(2, "receiver"), inventory(6, "new"), inventory(6, "receiver", labelled: false),
                        Inventory(outputs: [device, device])] {
            XCTAssertEqual(missing.unavailable(graph), [out.id])
            XCTAssertEqual(missing.resolvingMonitors(in: graph), graph)
        }
        let unknown = inventory(6, "receiver", labelled: false)
        var approved = graph
        approved.confirmChannels(out.id, on: unknown.outputs[0])
        XCTAssertTrue(unknown.unavailable(approved).isEmpty)
    }

    func testInputReorderCarriesManualAndAutomaticMappings() throws {
        var input = FieldSource(name: "Interface", kind: .input("line"), channels: 6)
        input.speakerMap = device.speakerMap
        let out = Destination(device)
        var graph = Field(sources: [input], outputs: [out])
        graph.connect(input.id, to: out.id)
        let bassTarget = EQTarget.channel(input, 2)
        let bassCurve = Equalizer([.init(.lowCut, 30)])
        bassTarget.write(bassCurve, to: &graph)
        graph.paths[0].mapping = [.init(sourceChannel: 3, destinationChannel: 0)]
        let live = InputDevice(id: 9, name: "Interface", uid: "line", channels: 6, rate: 48000, speakerMap: .init(center: 2, lfe: 3))
        var next = Inventory(outputs: [device], inputs: [live]).resolvingMonitors(in: graph)
        XCTAssertEqual(next.paths[0].mapping?.first?.sourceChannel, 2)
        XCTAssertEqual(next.sources[0].channelEQ, [3: bassCurve])
        XCTAssertEqual(bassTarget.equalizer(in: next), bassCurve)
        XCTAssertEqual(EQTarget.channel(next.sources[0], 2).equalizer(in: next), .flat)
        next.paths[0].mapping = nil
        XCTAssertTrue(next.channelMix(for: next.paths[0]).contains(.init(2, 3)))
        let result = try FieldKernel(next).render([input.id: [0,0,0.25,0,0,0]], frames: 1)
        XCTAssertEqual(result[out.id], [0,0,0,0.25,0,0])
    }

    func testMultiOutputRoomAndManualSwapRestorePreviousCable() throws {
        let s = FieldSource(name: "Music", kind: .system)
        let a = Destination(name: "Front", deviceUID: "a")
        let b = Destination(name: "Rear", deviceUID: "b")
        var graph = Field(sources: [s], outputs: [a,b])
        graph.connect(s.id, to: a.id)
        graph.paths[0].mapping = []
        var room = ListeningRoom(layout: .quad, source: s.id, speakers: [
            .init(.left, a.id, 0), .init(.right, a.id, 1), .init(.leftSurround, b.id, 0), .init(.rightSurround, b.id, 1)])
        room.assign(.leftSurround, to: .init(b.id, 1))
        var result = try room.applying(to: graph)
        let sound = try FieldKernel(result).render([s.id: [0.5,0.25]], frames: 1)
        XCTAssertEqual(sound[a.id], [0.5,0.25])
        XCTAssertEqual(sound[b.id], [0.1,0.2])
        XCTAssertEqual(try room.applying(to: result), result)
        result.removeRoom()
        XCTAssertEqual(result, graph)
        room.speakers[0].channel = 1
        XCTAssertThrowsError(try room.applying(to: graph))
    }

    func testDerivedBassStopsHighFrequencies() throws {
        let s = FieldSource(name: "Music", kind: .system)
        let out = Destination(device)
        let room = ListeningRoom(layout: .fiveOne, source: s.id, speakers: RoomLayout.fiveOne.roles.map { .init($0, out.id, out.map[$0]!) })
        let graph = try room.applying(to: Field(sources: [s], outputs: [out]))
        func peak(_ freq: Double) throws -> Float {
            let tone = (0..<48000).flatMap { i -> [Float] in
                let x = Float(0.25 * sin(2 * Double.pi * freq * Double(i) / 48000))
                return [x,x]
            }
            let y = try XCTUnwrap(FieldKernel(graph).render([s.id: tone], frames: 48000)[out.id])
            return stride(from: 6 * 34000 + out.map.lfe!, to: y.count, by: 6).map { abs(y[$0]) }.max()!
        }
        XCTAssertGreaterThan(try peak(40), 0.1)
        XCTAssertLessThan(try peak(1000), 0.0001)
    }
}
