import XCTest
@testable import CenterFieldCore

final class SpeakerTimingTests: XCTestCase {
    func testCheckUsesActualSpreadAndRejectsUncertainOrEstimatedEvidence() throws {
        let device = UUID()
        let first = SpeakerAddress(device, 0), last = SpeakerAddress(device, 1)
        let correction = SpeakerTiming(delayMS: 13, trimDB: -4, basis: .device, arrivalMS: 23)
        let read = SpeakerTiming(basis: .microphone, arrivalMS: 35.875, levelDB: -25, confidence: 0.99)
        let late = SpeakerTiming(basis: .microphone, arrivalMS: 39.5, levelDB: -24, confidence: 0.97)
        let verify = try RoomVerification(readings: [first: read, last: late])
        XCTAssertEqual(verify.spreadMS, 3.625)
        let chart = try XCTUnwrap(verify.observed(first, with: correction))
        XCTAssertEqual(chart.arrivalMS, 22.875)
        XCTAssertEqual(chart.delayMS, 13)
        XCTAssertEqual(chart.levelDB, -25)
        XCTAssertNil(try RoomVerification(readings: [last: late]).spreadMS)
        XCTAssertThrowsError(try RoomVerification(readings: [first: correction, last: late]))
        var weak = late
        weak.confidence = 0.6
        XCTAssertThrowsError(try RoomVerification(readings: [first: read, last: weak]))
    }

    let src = FieldSource(name: "Program", kind: .system)
    let a = Destination(name: "Local", deviceUID: "built-in")
    let b = Destination(name: "AirPlay", deviceUID: "receiver")
    func graph() -> Field {
        var graph = Field(sources: [src], outputs: [a,b])
        graph.connect(src.id, to: a.id)
        graph.connect(src.id, to: b.id)
        return graph
    }

    func testAlignFourChannelsIncludingWirelessAndDifferentLevels() throws {
        let arrivals = [171, 250, 98103, 98117]
        let amplitudes = [-15.0,-16,-20,-21]
        let addresses = [SpeakerAddress(a.id, 0), .init(a.id, 1), .init(b.id, 0), .init(b.id, 1)]
        var reports = [SpeakerAddress: SpeakerTiming]()
        for i in addresses.indices {
            reports[addresses[i]] = .init(basis: .microphone, arrivalMS: Double(arrivals[i])/48, levelDB: amplitudes[i])
        }
        let timing = try TimingPlan(arrivals: reports)
        let engine = try FieldKernel(timing.applying(to: graph()))
        let rendered = try engine.render([src.id: [1,1]], frames: 1)
        let tail = try engine.render([:], frames: 100000)
        var errors: [Int] = []
        for (i, id) in addresses.enumerated() {
            let samples = rendered[id.output]! + tail[id.output]!
            let indices = stride(from: id.channel, to: samples.count, by: 2).filter { samples[$0] != 0 }
            XCTAssertEqual(indices.count, 1)
            let peak = try XCTUnwrap(indices.first)
            errors.append(abs(peak/2 + arrivals[i] - 98117))
            XCTAssertEqual(20 * log10(Double(samples[peak])) + amplitudes[i], -21, accuracy: 0.001)
        }
        print("4 channels over 2.04 seconds apart, maximum residual \(errors.max()!) frames")
        XCTAssertEqual(errors.max(), 0)
    }

    func testPendingSoundDoesNotSurviveMuteRemoveOrReassign() throws {
        for action in 0..<4 {
            var graph = graph()
            graph.outputs[0].setTiming(.init(delayMS: 50), at: 0)
            let kernel = try FieldKernel(graph)
            _ = try kernel.render([src.id: [1,0]], frames: 1)
            switch action {
            case 0: graph.paths[0].muted = true
            case 1: graph.remove(graph.paths[0].id)
            case 2: graph.paths[0].mapping = [.init(sourceChannel: 1, destinationChannel: 0)]
            default: graph.outputs[0].settings.channelControls.controls[0].isMuted = true
            }
            try kernel.apply(graph)
            let result = try kernel.render([:], frames: 4800)
            XCTAssertEqual(result[a.id]!.map(abs).max(), 0)
        }
    }

    func testIncompleteOrImplausibleMeasurementsDoNotApply() {
        XCTAssertThrowsError(try TimingPlan(arrivals: [:]))
        XCTAssertThrowsError(try TimingPlan(arrivals: [.init(a.id,0): .init()]))
        XCTAssertThrowsError(try TimingPlan(arrivals: [.init(a.id,0): .init(arrivalMS: 3), .init(b.id,0): .init(arrivalMS: 5005)]))
    }
}
