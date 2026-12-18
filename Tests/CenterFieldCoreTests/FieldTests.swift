import CenterFieldDSP
import CoreAudio
import XCTest
@testable import CenterFieldCore

final class FieldTests: XCTestCase {
    let a = FieldSource(name: "A", kind: .application("source.a"))
    let b = FieldSource(name: "B", kind: .application("source.b"))
    let mix = Destination(name: "On air")
    let phones = Destination(name: "Headphones", deviceUID: "device.phones")
    func field() -> Field {
        var f = Field(sources: [a, b], outputs: [phones, mix], headphoneID: phones.id, cueGainDB: 0)
        f.connect(a.id, to: mix.id)
        f.connect(b.id, to: phones.id)
        return f
    }

    func sine(_ hz: Double, frames: Int = 48000, channels: Int = 2, amplitude: Float = 0.25) -> [Float] {
        (0 ..< (frames * channels)).map { amplitude * Float(sin(2 * Double.pi * hz * Double($0 / channels) / 48000)) }
    }

    func rms(_ samples: [Float]) -> Double {
        sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
    }

    func level(_ samples: [Float], hz: Double) -> Double {
        var x = 0.0, y = 0.0
        for i in 0 ..< (samples.count / 2) {
            let angle = 2 * Double.pi * hz * Double(i) / 48000
            x += Double(samples[2 * i]) * sin(angle)
            y += Double(samples[2 * i]) * cos(angle)
        }
        return 4 * hypot(x, y) / Double(samples.count)
    }

    func testTwoIndependentSourcesAndPathGain() throws {
        var f = field()
        f.paths[0].gainDB = -9
        let k = try FieldKernel(f)
        let result = try k.render([a.id: sine(750), b.id: sine(1500)], frames: 48000)
        for (id, hz, other, gain) in [(mix.id, 750.0, 1500.0, f.paths[0].linearGain), (phones.id, 1500, 750, 1)] {
            let signal = try XCTUnwrap(result[id])
            let wanted = level(signal, hz: hz)
            XCTAssertEqual(wanted, 0.25 * Double(gain), accuracy: 1e-6)
            let db = 20 * log10(max(1e-12, level(signal, hz: other)) / wanted)
            print("Independent path \(hz) Hz at \(wanted), leakage \(db) dB")
            XCTAssertLessThan(db, -60)
        }
        f.paths[0].muted = true
        try k.apply(f)
        let muted = try k.render([a.id: [1, 1], b.id: [0.1, 0.1]], frames: 1)
        XCTAssertEqual(muted[mix.id], [0, 0])
        XCTAssertEqual(muted[phones.id], [0.1, 0.1])
    }

    func testSixChannelIsolationEveryPairAndChannelMeter() throws {
        let surround = Destination(name: "Cinema", deviceUID: "six", map: .fallback(channelCount: 6))
        let source = FieldSource(name: "6 ch", kind: .system, channels: 6)
        var f = Field(sources: [source], outputs: [surround])
        f.connect(source.id, to: surround.id)
        let k = try FieldKernel(f)
        var leak: Float = 0
        for ch in 0 ..< 6 {
            let signal: [Float] = (0 ..< (6 * 1027)).map { $0 % 6 == ch ? 0.25 : 0 }
            let result = try XCTUnwrap(k.render([source.id: signal], frames: 1027)[surround.id])
            XCTAssertEqual(signal, result)
            let meters = try XCTUnwrap(k.levels().channels[surround.id])
            XCTAssertEqual(meters[ch], 0.25)
            for i in 0 ..< 6 where i != ch { leak = max(leak, meters[i]) }
        }
        print("Six channels, 30 off-diagonal pairs, maximum leakage \(leak) relative to 0.25")
        XCTAssertLessThan(leak / 0.25, 0.001)
    }

    func testAuditionBeforeAfterAndSumDoesNotChangeAnyProgramSample() throws {
        var f = field()
        f.paths[0].gainDB = -6
        f.paths[0].highPassHz = 250
        f.connect(b.id, to: mix.id, gainDB: -12)
        let copy = try FieldKernel(f)
        let reference = try FieldKernel(f)
        let n = 12000
        let input = [a.id: sine(50, frames: n), b.id: sine(900, frames: n)]
        var checked = 0
        for point: ListenPoint? in [.source(a.id), .path(f.paths[0].id), .output(mix.id), nil] {
            try copy.apply(f, listening: point)
            let actual = try copy.render(input, frames: n)
            let expected = try reference.render(input, frames: n)
            let program = try XCTUnwrap(actual[mix.id])
            let cue = try XCTUnwrap(actual[phones.id])
            XCTAssertEqual(program.map(\.bitPattern), expected[mix.id]?.map(\.bitPattern))
            checked += program.count
            switch point {
            case .source: XCTAssertEqual(cue, input[a.id])
            case .path:
                XCTAssertGreaterThan(rms(cue), 0.00001)
                XCTAssertLessThan(rms(cue), 0.001)
            case .output: XCTAssertEqual(cue, program)
            case nil: XCTAssertEqual(cue, input[b.id])
            }
        }
        print("Cue changes and return, \(checked) program samples compared bit for bit")
    }

    func testFilteringAndBlockHistory() throws {
        var f = field()
        f.paths[0].highPassHz = 200
        let k = try FieldKernel(f)
        let signal = zip(sine(25), sine(2000)).map(+)
        let result = try XCTUnwrap(k.render([a.id: signal], frames: 48000)[mix.id])
        let settled = Array(result.suffix(48000))
        let low = level(settled, hz: 25)
        let high = level(settled, hz: 2000)
        XCTAssertLessThan(low, 0.0005)
        XCTAssertEqual(high, 0.25, accuracy: 0.0005)
        let k2 = try FieldKernel(f)
        let half = try XCTUnwrap(k2.render([a.id: Array(signal.prefix(9174))], frames: 4587)[mix.id])
        let rest = try XCTUnwrap(k2.render([a.id: Array(signal.dropFirst(9174))], frames: 48000 - 4587)[mix.id])
        XCTAssertEqual(half + rest, result)
    }

    func testVirtualBusMonitoringUsesPostMixAndIndependentTrim() throws {
        var f = field()
        f.paths.removeLast()
        f.connect(b.id, to: mix.id)
        f.connect(mix.id, to: phones.id, gainDB: -6)
        f.outputs[1].settings.channelControls.controls[1].isMuted = true
        let result = try FieldKernel(f).render([a.id: [0.2, 0.2], b.id: [0.4, 0.4]], frames: 1)
        XCTAssertEqual(result[mix.id], [0.6, 0])
        XCTAssertEqual(result[phones.id], [0.6 * f.paths[2].linearGain, 0])
        XCTAssertEqual(f.upstream(phones.id), Set(f.paths.map(\.id) + [phones.id, mix.id, a.id, b.id]))
    }

    func testManualMappingMonoPairAutomaticAndSilence() throws {
        var f = field()
        f.sources[0].channels = 1
        let k = try FieldKernel(f)
        XCTAssertEqual(try k.render([a.id: [0.4]], frames: 1)[mix.id], [0.4, 0.4])
        f.paths[0].mapping = [.init(sourceChannel: 0, destinationChannel: 1)]
        try k.apply(f)
        XCTAssertEqual(try k.render([a.id: [0.4]], frames: 1)[mix.id], [0, 0.4])
        f.paths[0].mapping = []
        try k.apply(f)
        XCTAssertEqual(try k.render([a.id: [0.4]], frames: 1)[mix.id], [0, 0])
        XCTAssertEqual(k.levels().peaks[f.paths[0].id], 0)
        f.paths[0].mapping = [.init(sourceChannel: 1, destinationChannel: 0)]
        XCTAssertThrowsError(try k.apply(f))
    }

    func testLimiterSoloSendsAndCenterMatchLegacyMix() throws {
        var mixSettings = CenterMixSettings(centerSend: 1.8, dryGain: 0.8, centerBassGuardHz: 150,
                                            preserveExistingCenter: false, channelControls: .init(channelCount: 6))
        mixSettings.channelSends = .init(sends: [
            .init(sourceChannel: 0, destinationChannel: 5, gainDecibels: -12, highPassHz: 120),
            .init(sourceChannel: 5, destinationChannel: 2, gainDecibels: -6)
        ])
        mixSettings.channelControls.controls[1].isMuted = true
        mixSettings.channelControls.controls[3].gainDecibels = 6
        let source = FieldSource(name: "Six", kind: .system, channels: 6)
        let dest = Destination(name: "Cinema", deviceUID: "AVR", map: .fallback(channelCount: 6), settings: mixSettings)
        var f = Field(sources: [source], outputs: [dest])
        f.connect(source.id, to: dest.id)
        let planar = (0 ..< 6).map { sine(750 + Double($0 * 250), frames: 2048, channels: 1, amplitude: 0.7) }
        let interleaved = (0 ..< (2048 * 6)).map { planar[$0 % 6][$0 / 6] }
        let reference = CenterMixer.processPlanar(inputChannels: planar, outputChannelCount: 6, settings: mixSettings)
        let output = try XCTUnwrap(FieldKernel(f).render([source.id: interleaved], frames: 2048)[dest.id])
        let error = output.enumerated().map { abs($0.element - reference[$0.offset % 6][$0.offset / 6]) }.max()!
        print("Legacy 5.1 mix vs live kernel max absolute error \(error)")
        XCTAssertLessThan(error, 0.001)
        XCTAssertEqual(output.max(), 1)
        f.outputs[0].settings.channelControls.controls[0].isSoloed = true
        let solo = try XCTUnwrap(FieldKernel(f).render([source.id: interleaved], frames: 2048)[dest.id])
        XCTAssertTrue(solo.indices.allSatisfy { $0 % 6 == 0 || solo[$0] == 0 })
    }

    func testNoFeedbackDuplicateOrCueIntoProgram() throws {
        var f = field()
        XCTAssertNil(f.connect(mix.id, to: mix.id))
        XCTAssertNil(f.connect(phones.id, to: mix.id))
        XCTAssertNil(f.connect(a.id, to: mix.id))
        f.headphoneID = mix.id
        XCTAssertThrowsError(try FieldKernel(f))
        f.headphoneID = phones.id
        f.sources[0].kind = .input(mix.uid)
        XCTAssertThrowsError(try FieldKernel(f))
        f.sources[0].kind = .input(phones.uid)
        XCTAssertNil(f.connect(a.id, to: phones.id))
        f.remove(a.id)
        XCTAssertEqual(f.paths.map(\.from), [b.id])
    }

    func testVirtualReturnRejectsDuplexFeedbackInEitherConnectionOrder() throws {
        let input = FieldSource(name: "Loopback input", kind: .input(phones.uid))
        var graph = Field(sources: [input], outputs: [mix, phones])
        let intoMix = try XCTUnwrap(graph.connect(input.id, to: mix.id))
        XCTAssertTrue(graph.containsInputDevice(mix.id))
        XCTAssertNil(graph.connect(mix.id, to: phones.id))
        graph.remove(intoMix)
        XCTAssertNotNil(graph.connect(mix.id, to: phones.id))
        XCTAssertNil(graph.connect(input.id, to: mix.id))
        graph.paths.append(.init(from: input.id, to: mix.id))
        XCTAssertThrowsError(try graph.validate())
    }

    func testLegacyImportNoFallbackAndStudioRoundtrip() throws {
        let old = PersistedConfiguration(preferredOutputDeviceUID: "missing", captureUsesSystemMix: false,
                                         captureBundleIDs: ["com.test.offline"], deviceProfiles: [2, 6].map {
                                             .init(deviceUID: $0 == 6 ? "missing" : "two", deviceName: "Device \($0)", channelCount: $0,
                                                   settings: CenterMixSettings().aligned(channelCount: $0), updatedAt: .distantPast)
                                         }, scenes: (1 ... 3).map { .init(name: "Scene \($0)", channelCount: 2, settings: .init()) })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = ConfigurationStore(url: root.appendingPathComponent("configuration.json"))
        XCTAssertTrue(file.save(old))
        let original = try Data(contentsOf: file.url)
        var doc = StudioDocument(importing: file.load(), devices: [], defaultID: nil, processes: [])
        XCTAssertEqual(doc.field.sources.map(\.kind), [.application("com.test.offline")])
        XCTAssertEqual(doc.field.monitors.first?.uid, "missing")
        XCTAssertEqual(doc.field.monitors.first?.channels, 6)
        XCTAssertEqual(doc.mixes.count, 3)
        XCTAssertEqual(doc.profiles.count, 2)
        doc.scenes.append(.init(name: "Full mix", field: field()))
        let store = StudioStore(beside: file)
        try store.write(doc)
        XCTAssertEqual(try store.read(), doc)
        XCTAssertEqual(try Data(contentsOf: file.url), original)
        try Data("invalid".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.read())
    }

    func testEqualRateBurstyCallbacksPreserveOriginalSamples() throws {
        let port = try XCTUnwrap(cf_port(2, 48000, 48000, -1, true))
        defer { cf_port_free(port) }
        let reference = sine(750, frames: 256)
        let packet = Array(repeating: reference, count: 4).flatMap { $0 }
        var out = [Float](repeating: 0, count: 512)
        XCTAssertEqual(cf_write(port, packet, 1024), 1024)
        XCTAssertEqual(cf_read(port, &out, 256, true), 256)
        // Four mixer blocks arrive together from a perfectly matched source.
        // A callback boundary is not evidence of a different sample clock.
        var peakError: Float = 0
        for _ in 0 ..< 96 {
            XCTAssertEqual(cf_write(port, packet, 1024), 1024)
            for _ in 0 ..< 4 {
                XCTAssertEqual(cf_read(port, &out, 256, true), 256)
                for i in out.indices { peakError = max(peakError, abs(out[i] - reference[i])) }
            }
        }
        print("Matched clocks, 1024-frame input to 256-frame reads, max sample error \(peakError)")
        XCTAssertEqual(peakError, 0)
        XCTAssertEqual(cf_underruns(port), 0)
        XCTAssertEqual(cf_overruns(port), 0)
    }

    func testPortTracksSustainedIndependentClockDrift() throws {
        // Simulate six minutes at ±250 ppm. A fixed rate drifts by 4320 frames.
        for direction in [-1, 1] {
            let port = try XCTUnwrap(cf_port(1, 48000, 48000, -1, true))
            defer { cf_port_free(port) }
            let samples = [Float](repeating: 0.25, count: 1024)
            var out = [Float](repeating: 0, count: 256)
            XCTAssertEqual(cf_write(port, samples, 1024), 1024)
            for i in 0 ..< 67500 {
                if cf_read(port, &out, 256, true) != 256 { return XCTFail("Clock lost at block \(i)") }
                let n = Int32(256 + ((i + 1) * 256 / 4000 - i * 256 / 4000) * direction)
                if cf_write(port, samples, n) != n { return XCTFail("Clock overflow at block \(i)") }
            }
            XCTAssertEqual(cf_underruns(port), 0)
            XCTAssertEqual(cf_overruns(port), 0)
            XCTAssertEqual(out.max(), 0.25)
        }
    }

    func testEveryPhaseOfMatchedInputCallbacksLeavesPitchAlone() throws {
        let block = sine(750, frames: 256, channels: 1)
        let initial = Array(repeating: block, count: 4).flatMap { $0 }
        for period in [1, 2, 4] {
            let packet = Array(initial.prefix(period * 256))
            for phase in 0 ..< period {
                let port = try XCTUnwrap(cf_port(1, 48000, 48000, -1, true))
                defer { cf_port_free(port) }
                XCTAssertEqual(cf_write(port, initial, 1024), 1024)
                var received = [Float](repeating: 0, count: 256)
                var worst: Float = 0
                for i in 0 ..< 2048 {
                    XCTAssertEqual(cf_read(port, &received, 256, true), 256)
                    for j in block.indices { worst = max(worst, abs(block[j] - received[j])) }
                    if i % period == phase {
                        XCTAssertEqual(cf_write(port, packet, Int32(packet.count)), Int32(packet.count))
                    }
                }
                XCTAssertEqual(worst, 0, "period \(period * 256), phase \(phase)")
                XCTAssertEqual(cf_underruns(port) + cf_overruns(port), 0)
            }
        }
    }

    func testChangingPortsRetiresTheOldWriterAtTheCommitBoundary() throws {
        let first = try XCTUnwrap(cf_port(2, 48000, 48000, -1, true))
        defer { cf_port_free(first) }
        let second = try XCTUnwrap(cf_port(2, 48000, 48000, -1, true))
        defer { cf_port_free(second) }
        let tone = FieldSource(name: "Calibration", kind: .tone(750))
        var f = Field(sources: [tone], outputs: [mix])
        f.connect(tone.id, to: mix.id)
        let k = try FieldKernel(f)
        func route(to port: OpaquePointer) throws {
            try k.commit(f, listening: nil) { cf_attach($0, false, 0, port) }
        }
        func waitForAudio() throws {
            let goal = cf_blocks(k.raw) + 4
            let deadline = ContinuousClock.now + .seconds(1)
            while cf_blocks(k.raw) < goal {
                guard ContinuousClock.now < deadline else { throw FieldError("Mixer clock stalled.") }
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
        try route(to: first)
        cf_run(k.raw)
        defer { cf_halt(k.raw) }
        try waitForAudio()
        try route(to: second)
        var buffer = [Float](repeating: 0, count: 32768)
        XCTAssertGreaterThan(cf_read(first, &buffer, 16384, false), 0)
        XCTAssertGreaterThan(buffer.max()!, 0.015)
        try k.apply(f)
        try waitForAudio()
        XCTAssertEqual(cf_read(first, &buffer, 16384, false), 0)
        XCTAssertGreaterThan(cf_read(second, &buffer, 16384, false), 0)
        XCTAssertGreaterThan(buffer.max()!, 0.015)
    }

    func testPortWrapRateConversionAndUnderflowRecovery() throws {
        let port = try XCTUnwrap(cf_port(2, 96000, 48000, -1, true))
        defer { cf_port_free(port) }
        var out = [Float](repeating: -1, count: 512)
        let samples = (0 ..< 1024).map(Float.init)
        for _ in 0 ..< 45 {
            XCTAssertEqual(cf_write(port, samples, 512), 512)
            XCTAssertEqual(cf_read(port, &out, 256, false), 256)
            XCTAssertEqual(out[2], 4)
            XCTAssertEqual(out[511], 1021)
        }
        for _ in 0 ..< 3 { _ = cf_write(port, samples, 512) }
        XCTAssertEqual(cf_read(port, &out, 256, true), 256)
        _ = cf_read(port, &out, 256, true)
        _ = cf_read(port, &out, 256, true)
        XCTAssertGreaterThan(cf_underruns(port), 0)
        for _ in 0 ..< 3 { _ = cf_write(port, samples, 512) }
        XCTAssertEqual(cf_read(port, &out, 256, true), 256)
        XCTAssertGreaterThan(out.max()!, 0)
    }

    func testDisconnectedPreferredDeviceAndNativeSurroundImport() throws {
        let builtIn = AudioDeviceSummary(id: 1, uid: "built-in", name: "Laptop", outputChannelCount: 2,
                                         speakerMap: .fallback(channelCount: 2), sampleRate: 48_000)
        let avr = AudioDeviceSummary(id: 2, uid: "avr", name: "Receiver", outputChannelCount: 6,
                                     speakerMap: .fallback(channelCount: 6), sampleRate: 48_000)
        let config = PersistedConfiguration(preferredOutputDeviceUID: avr.uid, deviceProfiles: [
            DeviceProfile(deviceUID: avr.uid, deviceName: avr.name, channelCount: 6,
                          settings: .init(centerSend: 2), updatedAt: .distantPast)
        ])
        let offline = StudioDocument(importing: config, devices: [builtIn], defaultID: builtIn.id, processes: [])
        let speakers = try XCTUnwrap(offline.field.outputs.first)
        XCTAssertEqual(speakers.uid, avr.uid)
        XCTAssertEqual(speakers.channels, 6)
        let laptop = Inventory(outputs: [builtIn], defaultID: builtIn.id)
        XCTAssertEqual(laptop.unavailable(offline.field), [speakers.id])
        let on = StudioDocument(importing: config, devices: [builtIn, avr], defaultID: avr.id, processes: [])
        let systemSource = try XCTUnwrap(on.field.sources.first)
        XCTAssertEqual(systemSource.channels, 6)
        XCTAssertEqual(on.field.monitors.first?.settings.centerSend, 2)
        XCTAssertTrue(Inventory(outputs: [builtIn, avr], defaultID: avr.id).unavailable(on.field).isEmpty)
        XCTAssertTrue(laptop.unavailable(on.field).contains(systemSource.id))
    }

    func testSwappingReceiverDoesNotCarryOldCenterFilterIntoNewMix() throws {
        let map = SpeakerChannelMap.fallback(channelCount: 6)
        let center = try XCTUnwrap(map.center)
        let source = FieldSource(name: "Cinema", kind: .system, channels: 6)
        let settings = CenterMixSettings(centerSend: 0, centerBassGuardHz: 120)
        let old = Destination(name: "First", deviceUID: "old", map: map, settings: settings)
        let next = Destination(name: "Second", deviceUID: "new", map: map, settings: settings)
        var graph = Field(sources: [source], outputs: [old])
        graph.connect(source.id, to: old.id)
        let k = try FieldKernel(graph)
        var impulse = [Float](repeating: 0, count: 6)
        impulse[center] = 0.9
        let input = try XCTUnwrap(k.render([source.id: impulse], frames: 1)[old.id])
        XCTAssertGreaterThan(input[center], 0.8)
        graph.remove(old.id)
        graph.outputs.append(next)
        graph.connect(source.id, to: next.id)
        try k.apply(graph)
        let result = try XCTUnwrap(k.render([:], frames: 256)[next.id])
        XCTAssertEqual(result.map(abs).max(), 0)
    }

    func testMissingMonitorDoesNotLeakItsApplicationIntoTheSystemMix() throws {
        let system = FieldSource(name: "System", kind: .system)
        var graph = Field(sources: [system, a, b], outputs: [mix, phones])
        graph.connect(system.id, to: mix.id)
        graph.connect(a.id, to: phones.id)
        let inventory = Inventory(processes: [
            .init(id: 17, pid: 22, name: "A", bundleID: "source.a", isRunningOutput: true),
            .init(id: 10, pid: 26, name: "A", bundleID: "source.a", isRunningOutput: false),
            .init(id: 37, pid: 42, name: "B", bundleID: "source.b", isRunningOutput: true)
        ])
        XCTAssertEqual(inventory.unavailable(graph), [phones.id])
        XCTAssertEqual(inventory.applicationProcesses(in: graph), [a.id: [10, 17]])
        graph.remove(phones.id)
        XCTAssertTrue(inventory.applicationProcesses(in: graph).isEmpty)
    }

    func testOnlyReclaimAnAggregateWithThisPublishersSoleTap() {
        let token = UUID()
        let ourTap = [kAudioSubTapUIDKey: token.uuidString]
        let other = [kAudioSubTapUIDKey: UUID().uuidString]
        XCTAssertTrue(Relay.ownsAggregate([kAudioAggregateDeviceTapListKey: [ourTap]], token: token))
        XCTAssertFalse(Relay.ownsAggregate([kAudioAggregateDeviceTapListKey: [other]], token: token))
        XCTAssertFalse(Relay.ownsAggregate([kAudioAggregateDeviceTapListKey: [ourTap, other]], token: token))
        XCTAssertFalse(Relay.ownsAggregate([:], token: token))
        XCTAssertFalse(Relay.ownsAggregate([kAudioAggregateDeviceTapListKey: [[:]]], token: token))
    }

    func testUnlabelledStereoStillCarriesCueAndDialogueFocus() throws {
        let unknown = SpeakerChannelMap(left: nil, right: nil, center: nil, lfe: nil,
                                        leftSurround: nil, rightSurround: nil, channelCount: 2)
        XCTAssertEqual(unknown.resolvingUnlabelledChannels, .fallback(channelCount: 2))
        var reversed = unknown
        reversed.right = 0
        XCTAssertEqual(reversed.resolvingUnlabelledChannels.left, 1)
        var f = field()
        f.outputs[0].map = unknown
        f.outputs[0].settings.stereoCenterFocus = 0.5
        let k = try FieldKernel(f)
        XCTAssertEqual(try k.render([b.id: [0.4, 0]], frames: 1)[phones.id], [0.5, 0.1])
        try k.apply(f, listening: .source(a.id))
        XCTAssertEqual(try k.render([a.id: [0.7, 0.2]], frames: 1)[phones.id], [0.7, 0.2])
    }
}
