import XCTest
import CenterFieldDSP
@testable import CenterFieldCore

/// One virtual seat hears a six-channel receiver and a late stereo pair.
/// The program builder, sweep generator, microphone selector, DSP buffers,
/// measurement, delay and level correction are the same ones used by the app.
/// Replacing the drivers with a causal sample loop keeps this test silent.
final class CalibrationLoopTests: XCTestCase {
    let devices = [
        AudioDeviceSummary(id: 1, uid: "wired", name: "Receiver", outputChannelCount: 6,
                           speakerMap: .init(center: 2, lfe: 3), sampleRate: 48000, transport: .hdmi, latencyMS: 24),
        AudioDeviceSummary(id: 2, uid: "later", name: "Ceiling pair", outputChannelCount: 2,
                           speakerMap: .fallback(channelCount: 2), sampleRate: 44100, transport: .airPlay, latencyMS: 1960)
    ]
    let delays = [3101, 3317, 3491, 4180, 5121, 5670, 98301, 98517]
    let strengths: [Float] = [0.215, 0.408, 0.24, 0.31, 0.49, 0.26, 0.37, 0.283]
    let microphone = InputDevice(id: 5, name: "Seat", uid: "capture", channels: 2, rate: 48000)

    private func take(_ field: Field, corrected: Bool) throws -> [SpeakerAddress: SpeakerTiming] {
        let engine = try XCTUnwrap(cf_studio())
        let plan = try XCTUnwrap(cf_plan())
        defer { cf_free(engine); cf_plan_free(plan) }
        // Commit the channel layout before adding any segments. The driverless
        // input supplies samples directly through cf_in_buffer below.
        cf_attach(plan, true, 0, nil)
        let segments = try RoomMeasurement.prepare(engine, plan: plan, field: field, input: microphone, channel: 1,
                                                   monitors: field.monitors, devices: devices, corrected: corrected)
        let frames = Int(cf_probe_length(engine))
        let room = try XCTUnwrap(field.room)
        let duration = try XCTUnwrap(RoomMeasurement.duration(of: room, outputs: field.monitors,
                                                              inventory: Inventory(outputs: devices), corrected: corrected))
        XCTAssertEqual(duration * Double(CFSampleRate), Double(frames), accuracy: 0.001)
        XCTAssertNil(RoomMeasurement.duration(of: room, outputs: field.monitors,
                                              inventory: Inventory(outputs: [devices[0]]), corrected: corrected))
        let input = try XCTUnwrap(cf_in_buffer(engine, 0))
        let box = try XCTUnwrap(cf_out_buffer(engine, 0)), heights = try XCTUnwrap(cf_out_buffer(engine, 1))
        var mic = [Float](repeating: 0, count: frames + delays.max()! + 2048)
        var count = [Int](repeating: 0, count: 8)
        var time = 0, overlap = 0
        var maximum: Float = 0
        while time < frames {
            let n = min(frames-time, Int(CFBlock))
            for sample in 0..<n {
                input[2*sample] = 0.37 // A hot second microphone must never leak to the outputs.
                input[2*sample + 1] = mic[time + sample]
            }
            cf_render(engine, Int32(n))
            for sample in 0..<n {
                var active = 0
                for i in 0..<8 {
                    let x = i < 6 ? box[6*sample + i] : heights[2*sample + i - 6]
                    if x == 0 { continue }
                    active += 1
                    count[i] += 1
                    maximum = max(maximum, abs(x))
                    let arrival = time + sample + delays[i]
                    let gain = strengths[i]
                    mic[arrival] += x * gain
                    if i != 3 {
                        mic[arrival + 319 + 17*i] += x * gain * 0.12
                        mic[arrival + 723 - 11*i] -= x * gain * 0.08
                    }
                }
                if active > 1 { overlap += 1 }
            }
            time += n
        }
        XCTAssertEqual(Int(cf_probe_position(engine)), frames)
        XCTAssertTrue(count.allSatisfy { $0 > 10000 })
        XCTAssertEqual(overlap, 0)
        XCTAssertLessThanOrEqual(maximum, 0.02401)
        return try RoomMeasurement.analyze(engine, segments: segments, field: field, corrected: corrected).readings
    }

    private enum Fault { case delayedClose, microphoneOverflow, outputUnderrun }

    private func checkCapture(_ fault: Fault) throws {
        let engine = try XCTUnwrap(cf_studio()), plan = try XCTUnwrap(cf_plan())
        let mic = try AudioPort(2, from: 48000, to: 48000)
        let ports = try devices.map { try AudioPort($0.outputChannelCount, from: 48000, to: 48000) }
        defer {
            cf_free(engine)
            cf_plan_free(plan)
            withExtendedLifetime((mic, ports)) {}
        }
        let monitors = devices.map { Destination($0) }
        cf_input(plan, 0, 2, 0, 0)
        cf_attach(plan, true, 0, mic.raw)
        for (i, port) in ports.enumerated() {
            cf_output(plan, Int32(i), UInt64(i + 1), Int32(devices[i].outputChannelCount), -1,-1,-1, 1,0,0,true,true)
            cf_attach(plan, false, Int32(i), port.raw)
        }
        XCTAssertTrue(cf_commit(engine, plan))
        XCTAssertTrue(cf_probe_segment(engine, 1, 0, 0, [0.02], 1, 1))
        // Stop one frame short. Even the last sample must be covered.
        var left = cf_probe_length(engine) - 1
        while left > 0 {
            let frames = min(left, Int32(CFBlock))
            cf_render(engine, frames)
            left -= frames
        }
        XCTAssertThrowsError(try RoomMeasurement.checkBuffers(engine, input: microphone, monitors: monitors))
        let packet = [Float](repeating: 0, count: 2048)
        func drainOutput() {
            var out = [Float](repeating: 0, count: 512)
            XCTAssertEqual(cf_write(ports[1].raw, packet, 1024), 1024)
            for _ in 0..<5 { _ = cf_read(ports[1].raw, &out, 256, true) }
            XCTAssertEqual(cf_underruns(ports[1].raw), 1)
        }
        func fillInput() {
            for _ in 0..<64 {
                if cf_write(mic.raw, packet, 1024) == 0 { break }
            }
            XCTAssertEqual(cf_overruns(mic.raw), 1)
        }
        if fault == .outputUnderrun { drainOutput() }
        if fault == .microphoneOverflow { fillInput() }
        cf_render(engine, 1)
        if fault == .delayedClose {
            drainOutput()
            fillInput()
            // A second mixer tick after completion must not replace the snapshot.
            cf_render(engine, Int32(CFBlock))
        }
        XCTAssertNil(cf_probe_health(engine, true, 1))
        XCTAssertNil(cf_probe_health(engine, false, 2))
        try RoomMeasurement.checkBuffers(engine, input: microphone, monitors: monitors)
    }

    func testDelayedDriverCloseCannotInvalidateACompleteRecording() throws {
        try checkCapture(.delayedClose)
    }

    func testLastFrameMicrophoneOverflowRejectsRecording() {
        XCTAssertThrowsError(try checkCapture(.microphoneOverflow)) {
            XCTAssertTrue($0.localizedDescription.contains("Seat input dropped 1 audio buffer"))
        }
    }

    func testLastFrameOutputUnderrunIdentifiesAffectedSpeaker() {
        XCTAssertThrowsError(try checkCapture(.outputUnderrun)) {
            XCTAssertTrue($0.localizedDescription.contains("Ceiling pair output dropped 1 audio buffer"))
        }
    }

    func testMeasureApplyRemeasureAndPlayDiscreteTracks() throws {
        let outputs = devices.map { Destination($0) }
        var source = FieldSource(name: "Movie", kind: .system, channels: 8)
        var channels = SpeakerChannelMap.unassigned(8)
        for (i, role) in RoomLayout.fiveOneTwo.roles.enumerated() { channels[role] = i }
        source.speakerMap = channels
        let seats = RoomMapper.suggest(layout: .fiveOneTwo, source: source.id, outputs: outputs).room
        XCTAssertEqual(seats.speakers.count, 8)
        let session = try seats.applying(to: Field(sources: [source], outputs: outputs))
        let start = try take(session, corrected: false)
        let sub = SpeakerAddress(outputs[0].id, 3)
        let timing = try TimingPlan(arrivals: start, subwoofers: [sub])
        XCTAssertEqual(timing.corrections[sub]?.trimDB, 0)
        let final = try timing.applying(to: session)
        let readings = try take(final, corrected: true)
        let verified = try RoomVerification(readings: readings)
        let spread = try XCTUnwrap(verified.spreadMS)
        let full = readings.filter { $0.key != sub }.compactMap(\.value.levelDB)
        let levelSpan = try XCTUnwrap(full.max()) - XCTUnwrap(full.min())
        XCTAssertLessThanOrEqual(spread * 48, 1.01)
        XCTAssertLessThanOrEqual(levelSpan, 0.1)
        let sound = try FieldKernel(final)
        let first = try sound.render([source.id: Array(repeating: 0.2, count: 8)], frames: 1)
        let tail = try sound.render([:], frames: delays.max()!)
        var heard = [Int]()
        var gains = [Double]()
        for (index, output) in outputs.enumerated() {
            let data = first[output.id]! + tail[output.id]!
            for channel in 0..<output.channels {
                let i = (index == 0 ? 0 : 6) + channel
                let offset = try XCTUnwrap(stride(from: channel, to: data.count, by: output.channels).first { abs(data[$0]) > 0.01 })
                heard.append(offset/output.channels + delays[i])
                if i != 3 { gains.append(20 * log10(Double(abs(data[offset]) * strengths[i]))) }
            }
        }
        let residual = heard.max()! - heard.min()!
        XCTAssertLessThanOrEqual(residual, 1)
        XCTAssertLessThan(gains.max()! - gains.min()!, 0.1)
        print(String(format: "Eight-channel calibration, prior %.3f ms, checked %.4f ms, level spread %.4f dB, program residual %d frames",
                     timing.maxDelay, spread, levelSpan, residual))
    }
}
