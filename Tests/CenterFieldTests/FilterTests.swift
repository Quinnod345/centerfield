import Foundation
import XCTest
@testable import CenterFieldCore
@testable import CenterField

final class FilterTests: XCTestCase {
    func testRulerAndInverseForEveryIntegerCutoff() {
        for maximum: Float in [250, 300, 2000] {
            let ruler = FilterScale(maximum: maximum)
            for hz in 0 ... Int(maximum) {
                let x = ruler.fraction(Double(hz))
                XCTAssertGreaterThanOrEqual(x, 0)
                XCTAssertLessThan(x, 1)
                XCTAssertEqual(ruler.cutoff(x), Float(hz))
            }
            XCTAssertEqual(ruler.cutoff(-1), 0)
            XCTAssertEqual(ruler.cutoff(2), maximum)
        }
    }

    func testPlottedResponseMatchesRenderedAudio() throws {
        // Drive three independent stages with the same four sine waves. The source
        // has signal only on L, R and center. L feeds a send to the left surround,
        // R feeds a second output by cable and the guard acts on the original center.
        let source = FieldSource(name: "In", kind: .system, channels: 6)
        let speakers = Destination(name: "Surround", deviceUID: "test", map: .fallback(channelCount: 6))
        let cable = Destination(name: "Stereo")
        let center = try XCTUnwrap(speakers.map.center)
        var field = Field(sources: [source], outputs: [speakers, cable])
        field.connect(source.id, to: speakers.id)
        field.connect(source.id, to: cable.id)
        field.outputs[0].settings.centerSend = 0
        field.outputs[0].settings.preserveExistingCenter = true
        field.outputs[1].settings.stereoCenterFocus = 0
        let rate = 48_000
        let frames = rate * 3 / 2
        let amplitude = 0.12
        var worst = 0.0
        var count = 0
        for cutoff: Float in [0, 20, 40, 60, 80, 100, 120, 160, 200, 250, 300, 2000] {
            let knee = Double(cutoff == 0 ? 100 : cutoff)
            let tones = [knee / 2, knee, knee * 2, knee * 4].map { 2 * Double.pi * $0 / Double(rate) }
            let samples = (0 ..< frames).map { i -> Float in
                var sample = 0.0
                for angular in tones { sample += amplitude * sin(Double(i) * angular) }
                return Float(sample)
            }
            var input = [Float](repeating: 0, count: frames * 6)
            for i in samples.indices {
                input[6 * i] = samples[i]
                input[6 * i + 1] = samples[i]
                input[6 * i + center] = samples[i]
            }
            field.paths[1].highPassHz = cutoff
            field.outputs[0].settings.centerBassGuardHz = min(cutoff, 300)
            field.outputs[0].settings.channelSends = .init(sends: [
                .init(sourceChannel: 0, destinationChannel: 4, gainDecibels: 0, highPassHz: cutoff)
            ])
            let result = try FieldKernel(field).render([source.id: input], frames: frames)
            let bus = try XCTUnwrap(result[cable.id])
            let monitor = try XCTUnwrap(result[speakers.id])
            let curve = HighPassResponse(cutoff: cutoff)
            var channels = [(bus, 2, 1)]
            if cutoff <= 300 { channels.append((monitor, 6, center)) }
            if cutoff <= 250 { channels.append((monitor, 6, 4)) }
            for (buffer, width, channel) in channels {
                for omega in tones {
                    var re = 0.0, im = 0.0
                    for i in (frames - rate) ..< frames {
                        let sample = Double(buffer[i * width + channel])
                        re += sample * cos(Double(i) * omega)
                        im += sample * sin(Double(i) * omega)
                    }
                    let db = 20 * log10(2 * hypot(re, im) / Double(rate) / amplitude)
                    let hz = omega * Double(rate) / (2 * .pi)
                    let predicted = curve.decibels(at: hz)
                    XCTAssertEqual(db, predicted, accuracy: 0.15, "\(cutoff) Hz cutoff at \(hz) Hz, channel \(channel)")
                    worst = max(worst, abs(predicted - db))
                    count += 1
                }
            }
        }
        XCTAssertEqual(count, 132)
        print("Filter plot vs live kernel, \(count) points, max error \(worst) dB")
    }

    @MainActor func testFilterIsolationByIDContinuousUndoBypassAndRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = ConfigurationStore(url: root.appendingPathComponent("configuration.json"))
        let source = FieldSource(name: "In", kind: .system)
        var out = Destination(name: "Test", deviceUID: "test", map: .fallback(channelCount: 6))
        let a = ChannelSend(sourceChannel: 0, destinationChannel: 4, highPassHz: 100)
        let b = ChannelSend(sourceChannel: 1, destinationChannel: 5, highPassHz: 100)
        out.settings.channelSends = .init(sends: [a, b])
        var field = Field(sources: [source], outputs: [out])
        field.connect(source.id, to: out.id)
        try StudioStore(beside: file).write(.init(field: field))
        let model = CenterFieldViewModel(store: file, observeLifecycle: false, review: true)
        let first = FilterTarget.send(output: out.id, id: a.id)
        let second = FilterTarget.send(output: out.id, id: b.id)
        let center = FilterTarget.center(out.id)
        let path = FilterTarget.path(field.paths[0].id)
        model.editOutput(out.id, page: .sends)
        model.expandedFilter = second
        let drag = UUID()
        for hz in 101 ... 151 { model.setFilter(second, to: Float(hz), gesture: drag) }
        XCTAssertEqual(second.value(in: model.field), 151)
        XCTAssertEqual(first.value(in: model.field), 100)
        XCTAssertEqual(path.value(in: model.field), 0)
        model.undo()
        XCTAssertEqual(model.field, field)
        model.redo()
        model.toggleFilter(second)
        XCTAssertEqual(second.value(in: model.field), 0)
        model.toggleFilter(second)
        XCTAssertEqual(second.value(in: model.field), 151)
        model.setFilter(center, to: 310)
        model.setFilter(path, to: 2321)
        model.setFilter(first, to: 368)
        model.setFilter(second, to: .nan)
        XCTAssertEqual(center.value(in: model.field), 300)
        XCTAssertEqual(first.value(in: model.field), 250)
        XCTAssertEqual(path.value(in: model.field), 2000)
        XCTAssertEqual(second.value(in: model.field), 151)
        model.changeOutput(out.id) { $0.settings.channelSends.sends.reverse() }
        model.setFilter(second, to: 72)
        XCTAssertEqual(second.value(in: model.field), 72)
        XCTAssertEqual(first.value(in: model.field), 250)
        model.changeOutput(out.id) { $0.settings.channelSends.remove(id: b.id) }
        XCTAssertNil(model.expandedFilter)
        model.setFilter(second, to: 196)
        XCTAssertEqual(first.value(in: model.field), 250)
        model.expandedFilter = first
        model.outputPage = .mix
        XCTAssertNil(model.expandedFilter)
        model.flushSave()
        XCTAssertEqual(try StudioStore(beside: file).read()?.field, model.field)
    }
}
