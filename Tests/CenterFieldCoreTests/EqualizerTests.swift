import XCTest
@testable import CenterFieldCore

final class EqualizerTests: XCTestCase {
    let input = FieldSource(name: "Desk mic", kind: .input("test"))
    let monitor = Destination(name: "Output", deviceUID: "dev")
    let other = Destination(name: "Untouched", deviceUID: "second")
    let send = ChannelSend(sourceChannel: 0, destinationChannel: 1, gainDecibels: 0)

    func graph() -> Field {
        var result = Field(sources: [input], outputs: [monitor,other])
        result.connect(input.id, to: monitor.id)
        result.connect(input.id, to: other.id)
        result.outputs[0].settings.channelSends.sends = [send]
        return result
    }

    func tone(_ hz: Double, _ frames: Int = 12000) -> [Float] {
        var result = [Float](repeating: 0, count: frames*2)
        for i in 0..<frames { result[i*2] = Float(0.02 * sin(2 * Double.pi * Double(i) * hz / 48000)) }
        return result
    }

    func gain(_ samples: [Float], channel: Int = 0) -> Double {
        var sum = 0.0
        let count = 4800
        for i in (samples.count / 2 - count)..<(samples.count / 2) {
            let x = Double(samples[i * 2 + channel])
            sum += x * x
        }
        return 10 * log10(sum / (Double(count) * 0.0002))
    }

    func testAllSixStagesAndBypass() throws {
        var graph = graph()
        let eq = Equalizer([.init(.bell, 1000, -9, 2)], preampDB: -1.5)
        let targets: [EQTarget] = [.source(input.id), .path(graph.paths[0].id), .output(monitor.id), .send(monitor.id, send.id), .channel(monitor, 0), .channel(input, 0)]
        let unfiltered = tone(1000)
        for (index, target) in targets.enumerated() {
            target.write(eq, to: &graph)
            let copy = try JSONDecoder().decode(Field.self, from: JSONEncoder().encode(graph))
            XCTAssertEqual(target.equalizer(in: copy), eq)
            let result = try FieldKernel(copy).render([input.id: unfiltered], frames: unfiltered.count/2)
            let a = try XCTUnwrap(result[monitor.id])
            let b = try XCTUnwrap(result[other.id])
            XCTAssertEqual(gain(a), index == 3 ? 0 : -10.5, accuracy: 0.01)
            XCTAssertEqual(gain(a, channel: 1), index == 4 ? 0 : -10.5, accuracy: 0.01)
            XCTAssertEqual(gain(b), index == 0 || index == 5 ? -10.5 : 0, accuracy: 0.01)
            var bypass = eq
            bypass.bypassed = true
            target.write(bypass, to: &graph)
            let returned = try FieldKernel(graph).render([input.id: unfiltered], frames: unfiltered.count/2)
            XCTAssertEqual(returned[other.id], unfiltered)
            XCTAssertTrue(returned[monitor.id]!.enumerated().allSatisfy { i, x in x.bitPattern == unfiltered[i - i%2].bitPattern })
            target.write(.flat, to: &graph)
        }
        XCTAssertEqual(graph, self.graphWithSamePaths(graph))
    }

    func graphWithSamePaths(_ source: Field) -> Field {
        var clean = graph()
        clean.paths = source.paths.map { .init(id: $0.id, from: $0.from, to: $0.to) }
        return clean
    }

    func testInputChannelIsolationAndCaptureIdentity() throws {
        var desk = graph()
        let channel = EQTarget.channel(input, 1)
        let eq = Equalizer([.init(.bell, 1000, -9, 2)])
        channel.write(eq, to: &desk)
        XCTAssertEqual(desk.sources[0].captureEndpoint, input)
        let both = tone(1000).enumerated().map { i, value in i%2 == 0 ? value : Float(0.02 * sin(2 * Double.pi * Double(i/2) * 1000 / 48000)) }
        let mix = try XCTUnwrap(FieldKernel(desk).render([input.id: both], frames: both.count/2)[other.id])
        XCTAssertEqual(gain(mix), 0, accuracy: 0.001)
        XCTAssertEqual(gain(mix, channel: 1), -9, accuracy: 0.001)
        desk.sources[0].channelEQ = [2: eq]
        XCTAssertThrowsError(try desk.validate())
    }

    func testDesignMatchesActualDSPAtSevenFrequenciesForEveryShape() throws {
        var maxError = 0.0
        for shape in EQShape.allCases {
            let equalizer = Equalizer([.init(shape, 860, 6, 1.05)])
            var field = graph()
            field.sources[0].equalizer = equalizer
            let response = equalizer.response()
            for frequency in [40.0, 120, 450, 770, 1200, 5200, 15000] {
                let output = try FieldKernel(field).render([input.id: tone(frequency)], frames: 12000)
                let db = gain(output[monitor.id]!)
                let expected = response.decibels(at: frequency)
                maxError = max(maxError, abs(db - expected))
                XCTAssertEqual(db, expected, accuracy: 0.05, "\(shape) at \(frequency) Hz")
            }
        }
        print("49 measured EQ responses, maximum absolute error \(maxError) dB")
    }

    func testLiveEditsAreSmoothAndDoNotCarryIntoAnotherSlot() throws {
        var graph = graph()
        let engine = try FieldKernel(graph)
        let constant = [Float](repeating: 0.04, count: 256*2)
        _ = try engine.render([input.id: constant], frames: 256)
        graph.outputs[0].settings.equalizer = .init(preampDB: -20)
        try engine.apply(graph)
        let changed = try engine.render([input.id: constant], frames: 256)[monitor.id]!
        XCTAssertEqual(changed[0], 0.04, accuracy: 0.001)
        XCTAssertEqual(changed[510], 0.004, accuracy: 0.0001)
        graph.outputs[0].settings.equalizer = Equalizer([.init(.lowCut, 20, 0, 16)])
        try engine.apply(graph)
        _ = try engine.render([input.id: constant], frames: 256)
        graph.remove(input.id)
        try engine.apply(graph)
        let cleaned = try engine.render([:], frames: 1024)[monitor.id]!
        XCTAssertEqual(cleaned.map(abs).max(), 0)
    }

    func testSpectrumFollowsOnlyItsOwnStage() throws {
        let graph = graph()
        let engine = try FieldKernel(graph)
        let targets: [EQTarget] = [.source(input.id), .path(graph.paths[0].id), .output(monitor.id),
                                   .send(monitor.id, send.id), .channel(monitor, 0), .channel(input, 0)]
        for target in targets {
            XCTAssertNil(engine.spectrum(at: target))
            _ = try engine.render([input.id: tone(1500, 4500)], frames: 4500)
            let bins = try XCTUnwrap(engine.spectrum(at: target))
            let peak = try XCTUnwrap(bins.max())
            let index = try XCTUnwrap(bins.firstIndex(of: peak))
            XCTAssertEqual(20 * pow(1000, Double(index) / 143), 1500, accuracy: 80)
            XCTAssertEqual(peak, 20 * log10(Float(0.02)), accuracy: 0.02)
        }
        XCTAssertNil(engine.spectrum(at: nil))
        _ = try engine.render([input.id: tone(750, 4500)], frames: 4500)
        XCTAssertNil(engine.spectrum(at: targets[0]))
    }

    func testRejectInvalidSettingsAndKeepLegacySend() throws {
        var field = graph()
        field.outputs[0].settings.channelSends.sends[0].highPassHz = 135
        let data = try JSONEncoder().encode(field)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("equalizer"))
        let legacy = try JSONDecoder().decode(Field.self, from: data)
        XCTAssertEqual(legacy.outputs[0].settings.channelSends.sends[0].highPassHz, 135)
        var invalid = Equalizer.flat
        invalid.bands[1].q = 0
        field.paths[0].equalizer = invalid
        XCTAssertThrowsError(try field.validate())
    }
}
