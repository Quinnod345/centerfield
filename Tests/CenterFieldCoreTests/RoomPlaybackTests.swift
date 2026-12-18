import XCTest
import CenterFieldDSP
@testable import CenterFieldCore

final class RoomPlaybackTests: XCTestCase {
    func testGroupRoutingKeepsMutedAppOutOfSystemAndUndoPreservesOldLevels() throws {
        let sys = FieldSource(name: "Mac", kind: .system)
        let a = FieldSource(name: "A", kind: .application("a"))
        let b = FieldSource(name: "B", kind: .application("b"))
        let mic = FieldSource(name: "Mic", kind: .input("mic"))
        let l = Destination(name: "Front", deviceUID: "front")
        let r = Destination(name: "Back", deviceUID: "back")
        var field = Field(sources: [sys,a,b,mic], outputs: [l,r])
        field.connect(a.id, to: l.id, gainDB: -5)
        field.paths[0].muted = true
        field.paths[0].highPassHz = 260
        field.paths[0].equalizer = .init(preampDB: -3)
        let original = field
        var room = RoomMapper.suggest(layout: .everywhere, source: sys.id, outputs: [l,r]).room
        room.useSources([sys.id, a.id, b.id, b.id])
        field = try room.applying(to: field)
        XCTAssertEqual(field.paths.count, 6)
        XCTAssertEqual(field.paths[0], original.paths[0])
        XCTAssertTrue(field.paths.allSatisfy(room.controls))
        XCTAssertFalse(field.paths.contains { $0.from == mic.id })
        let inventory = Inventory(processes: [
            .init(id: 32, pid: 42, name: "First", bundleID: "a", isRunningOutput: true),
            .init(id: 33, pid: 43, name: "Second", bundleID: "b", isRunningOutput: true)])
        XCTAssertEqual(inventory.applicationProcesses(in: field), [a.id: [32], b.id: [33]])
        let kernel = try FieldKernel(field)
        let signal = try kernel.render([sys.id: [0.1,0.08], a.id: [0.3,0.28], b.id: [0.1,0.06]], frames: 1)
        XCTAssertEqual(try XCTUnwrap(signal[l.id]?.first), 0.2, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(signal[r.id]?.first), 0.5, accuracy: 0.0001)
        var clean = try JSONDecoder().decode(Field.self, from: JSONEncoder().encode(field))
        clean.removeRoom()
        XCTAssertEqual(clean, original)
        field.remove(try XCTUnwrap(field.paths.first { $0.from == b.id && $0.to == r.id }).id)
        field = try XCTUnwrap(field.room).applying(to: field)
        XCTAssertFalse(field.paths.contains { $0.from == b.id && $0.to == r.id })
        field.remove(sys.id)
        try field.validate()
        XCTAssertEqual(field.room?.sources, [a.id, b.id])
        field.remove(l.id)
        try field.validate()
        XCTAssertEqual(field.room?.sources, [a.id])
        field.remove(a.id)
        XCTAssertNil(field.room)
    }

    func testManualSubAndCenterSwapAffectsProcessingAndPreservesHardwareEvidence() throws {
        let input = FieldSource(name: "Center", kind: .system)
        var out = Destination(name: "Unlabelled", deviceUID: "x", map: .fallback(channelCount: 6))
        out.settings.centerSend = 0.5
        var room = RoomMapper.suggest(layout: .fiveOne, source: input.id, outputs: [out]).room
        room.assign(.center, to: .init(out.id, 2))
        room.expandStereo = false
        var field = try room.applying(to: .init(sources: [input], outputs: [out]))
        XCTAssertEqual(field.outputs[0].map.center, 3)
        XCTAssertEqual(field.speakerLayout(out).center, 2)
        XCTAssertEqual(field.speakerLayout(out).lfe, 3)
        let data = try XCTUnwrap(FieldKernel(field).render([input.id: [0.2,0.2]], frames: 1)[out.id])
        XCTAssertEqual(data[2], 0.1, accuracy: 0.00001)
        XCTAssertEqual(data[3], 0)
        field.removeRoom()
        XCTAssertEqual(field.speakerLayout(out), out.map)
    }

    func testEverywhereFoldsAllFullRangePositionsToStereoAndMonoWithDialogueInBoth() throws {
        var input = FieldSource(name: "Film", kind: .application("cinema"), channels: 12)
        var map = SpeakerChannelMap.unassigned(12)
        for (index, role) in RoomLayout.sevenOneFour.roles.enumerated() { map[role] = 11 - index }
        input.speakerMap = map
        let stereo = Destination(name: "Pair", deviceUID: "pair")
        let mono = Destination(name: "Kitchen", deviceUID: "mono", map: .fallback(channelCount: 1))
        let room = RoomMapper.suggest(layout: .everywhere, source: input.id, outputs: [stereo,mono]).room
        let field = try room.applying(to: .init(sources: [input], outputs: [stereo,mono]))
        let kernel = try FieldKernel(field)
        for role in map.roles {
            var impulse = [Float](repeating: 0, count: 12)
            impulse[try XCTUnwrap(map[role])] = 0.25
            let output = try kernel.render([input.id: impulse], frames: 1)
            let pair = try XCTUnwrap(output[stereo.id])
            let single = try XCTUnwrap(output[mono.id]?.first)
            XCTAssertEqual(single, (pair[0] + pair[1])/2, accuracy: 1e-6, role.displayName)
            if role == .lfe { XCTAssertEqual(single, 0); continue }
            XCTAssertGreaterThan(single, 0, role.displayName)
            if role == .center { XCTAssertEqual(pair[0], pair[1]) }
            else { XCTAssertEqual(min(pair[0], pair[1]), 0, role.displayName) }
        }
    }

    func testPartialPairFoldsOnlyTheMissingSide() throws {
        let input = FieldSource(name: "Film", kind: .system, channels: 6)
        let output = Destination(name: "AVR", deviceUID: "a", map: .init(center: 2, lfe: 3))
        var room = RoomMapper.suggest(layout: .fiveOne, source: input.id, outputs: [output]).room
        room.speakers.removeAll { $0.role == .rightSurround }
        let field = try room.applying(to: .init(sources: [input], outputs: [output]))
        let mix = field.channelMix(for: field.paths[0])
        XCTAssertEqual(mix.filter { $0.connection.sourceChannel == 4 }.map(\.connection.destinationChannel), [4])
        XCTAssertEqual(mix.filter { $0.connection.sourceChannel == 5 }.map(\.connection.destinationChannel), [1])
    }

    func testFiniteAuditionIsBoundedAndIsolatedAcrossNativeRates() throws {
        for rate: Double in [44100, 48000, 96000] {
            let port = try XCTUnwrap(cf_port(12, rate, rate, -1, true))
            defer { cf_port_free(port) }
            XCTAssertFalse(cf_identify(port, 12, rate, 0.02))
            XCTAssertFalse(cf_identify(port, 0, rate, 0.8))
            XCTAssertTrue(cf_identify(port, 9, rate, 0.025))
            var block = [Float](repeating: 0, count: 12 * 512)
            var on = 0, count = 0
            var largest: Float = 0, spill: Float = 0
            var tail: Float = 0
            while count < Int(rate * 1.5) {
                XCTAssertEqual(cf_read(port, &block, 512, true), 512)
                for (index,value) in block.enumerated() {
                    if index % 12 != 9 { spill = max(spill, abs(value)); continue }
                    if count > Int(rate * 1.12) { tail = max(tail, abs(value)) }
                    largest = max(largest, abs(value))
                    if value != 0 { on += 1 }
                }
                count += 512
            }
            XCTAssertEqual(spill, 0)
            XCTAssertEqual(tail, 0)
            XCTAssertGreaterThan(largest, 0.024)
            XCTAssertLessThanOrEqual(largest, 0.025)
            XCTAssertLessThan(Double(on) / rate, 0.73)
            XCTAssertGreaterThan(Double(on) / rate, 0.71)
        }
    }

    func testPlanarAndLiveEQAgreeOnOutputSendAndChannel() throws {
        let s = FieldSource(name: "Track", kind: .system)
        var out = Destination(name: "Desk", deviceUID: "desk")
        var send = ChannelSend(sourceChannel: 0, destinationChannel: 1, gainDecibels: -6)
        send.equalizer = .init([.init(.lowShelf, 90, -4), .init(.bell, 710, 5)])
        out.settings.channelSends.sends = [send]
        out.settings.equalizer = .init([.init(.bell, 900, -6)], preampDB: -2)
        out.settings.channelControls.controls[1].equalizer = .init([.init(.highCut, 3200)])
        var field = Field(sources: [s], outputs: [out])
        field.connect(s.id, to: out.id)
        let signal = (0..<2400).map { Float(0.1 * sin(Double($0) * 0.12)) }
        let interleaved = signal.flatMap { [$0, Float.zero] }
        let live = try XCTUnwrap(FieldKernel(field).render([s.id: interleaved], frames: signal.count)[out.id])
        let manual = CenterMixer.processPlanar(inputChannels: [signal, Array(repeating: 0, count: signal.count)],
                                               outputChannelCount: 2, settings: out.settings)
        for i in 0..<live.count { XCTAssertEqual(manual[i % 2][i/2], live[i], accuracy: 0.000001) }
    }
}
