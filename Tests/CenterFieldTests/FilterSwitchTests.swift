import AppKit
import SwiftUI
import XCTest
@testable import CenterFieldCore
@testable import CenterField

/// A filter switching in or out. The curve keeps its cutoff and only its depth
/// moves, so a spring that runs past either end has nothing new to draw.
@MainActor final class FilterSwitchTests: XCTestCase {
    private let scale = FilterScale(maximum: 2000)
    private let size = CGSize(width: 345, height: 151)
    /// Bouncier than anything on the desk, so both ends are overrun on purpose.
    private let spring = Spring(duration: 0.25, bounce: 0.35)

    private struct Frame: Equatable {
        let pixels: [UInt8]
        /// How orange the picture is: red over blue, summed across it.
        var warmth: Int {
            pixels.withUnsafeBufferPointer { p in
                var sum = 0, i = 0
                while i < p.count { sum += max(0, Int(p[i]) - Int(p[i + 2])); i += 4 }
                return sum
            }
        }
        /// How far apart two pictures are. Drawing one picture twice can differ
        /// by a level of rounding in places, so the first two levels count as none.
        func distance(_ other: Frame) -> Int {
            pixels.withUnsafeBufferPointer { a in
                other.pixels.withUnsafeBufferPointer { b in
                    var sum = 0, i = 0
                    while i < a.count { sum += max(0, abs(Int(a[i]) - Int(b[i])) - 2); i += 1 }
                    return sum
                }
            }
        }
    }

    private func draw(_ trace: FilterTrace) throws -> Frame {
        let renderer = ImageRenderer(content: trace.frame(width: size.width, height: size.height))
        let image = try XCTUnwrap(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Frame(pixels: pixels)
    }

    private func trace(_ hz: Float) -> FilterTrace {
        FilterTrace(hz: Double(hz), scale: scale, expansion: 1, bypassHint: 100)
    }

    /// Every frame of one change at 120 a second, beside how far the spring has gone.
    private func frames(from: FilterTrace, to: FilterTrace) throws -> [(part: Double, frame: Frame)] {
        let start = from.animatableData, end = to.animatableData
        return try (0 ... 84).map { step in
            let part = spring.value(target: 1.0, initialVelocity: 0, time: Double(step) / 120)
            var moving = to
            moving.animatableData = .init(start.first + (end.first - start.first) * part,
                                          start.second + (end.second - start.second) * part)
            return (part, try draw(moving))
        }
    }

    private func fixture() throws -> CenterFieldViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let store = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        let music = FieldSource(name: "Music", kind: .application("example.music"))
        let call = Destination(name: "Call")
        var graph = Field(sources: [music], outputs: [call])
        graph.connect(music.id, to: call.id)
        try StudioStore(beside: store).write(.init(field: graph))
        let model = CenterFieldViewModel(store: store, observeLifecycle: false, review: true)
        addTeardownBlock { @MainActor in model.shutdown() }
        return model
    }

    func testASwitchLeavesTheCutoffWhereItIs() throws {
        let model = try fixture()
        let target = FilterTarget.path(model.field.paths[0].id)
        func drawn() -> AnimatablePair<Double, Double> {
            FilterTrace(hz: Double(target.value(in: model.field) ?? -1), scale: target.scale,
                        bypassHint: model.restingCutoff(target)).animatableData
        }
        // A filter that has never been on waits at its starting cutoff.
        XCTAssertEqual(drawn(), .init(Double(target.initial), 0))
        model.setFilter(target, to: 140)
        XCTAssertEqual(drawn(), .init(140, 1))
        model.toggleFilter(target)
        XCTAssertEqual(target.value(in: model.field), 0)
        XCTAssertEqual(drawn(), .init(140, 0))
        model.toggleFilter(target)
        XCTAssertEqual(drawn(), .init(140, 1))
        model.setFilter(target, to: 0)
        XCTAssertEqual(drawn(), .init(140, 0))
        model.undo()
        XCTAssertEqual(drawn(), .init(140, 1))
    }

    func testSwitchingNeverFlashes() throws {
        let on = trace(100), off = trace(0)
        let lit = try draw(on), dark = try draw(off)
        let whole = lit.distance(dark)
        XCTAssertGreaterThan(lit.warmth, 100 * max(1, dark.warmth))
        let slack = lit.warmth / 100
        for (start, end, run) in [(lit, dark, try frames(from: on, to: off)), (dark, lit, try frames(from: off, to: on))] {
            XCTAssertEqual(run[0].frame.distance(start), 0, "the first frame is where it started")
            XCTAssertLessThan(run[run.count - 1].frame.distance(end), whole / 100, "the last frame has settled")
            let falling = end == dark
            var past = 0, between = 0
            for (i, step) in run.enumerated() {
                let warmth = step.frame.warmth
                // Past the end is the end, outline and all.
                if step.part >= 1 { XCTAssertEqual(step.frame.distance(end), 0, "frame \(i) is past the end"); past += 1 }
                XCTAssertLessThanOrEqual(warmth, lit.warmth + slack, "frame \(i) is more orange than the filter switched on")
                if warmth > dark.warmth + slack && warmth < lit.warmth - slack { between += 1 }
                guard i > 0 else { continue }
                let before = run[i - 1].frame
                XCTAssertLessThan(step.frame.distance(before), whole / 2, "frame \(i) jumps")
                if falling { XCTAssertLessThanOrEqual(warmth, before.warmth + slack, "frame \(i) lights back up") }
                else { XCTAssertGreaterThanOrEqual(warmth, before.warmth - slack, "frame \(i) goes out again") }
            }
            XCTAssertGreaterThan(past, 10, "the spring should overrun its end in this test")
            XCTAssertGreaterThan(between, 3, "the change should take more than a frame")
        }
    }

    func testACutoffCarriedPastTheWallStaysTheLowestCutoff() throws {
        var low = trace(1)
        let rest = try draw(low)
        XCTAssertGreaterThan(rest.warmth, 0)
        low.animatableData = .init(-0.6, 1.02)
        XCTAssertEqual(try draw(low).distance(rest), 0)
    }

    func testHalfWayInIsHalfTheCut() {
        let plot = FilterPlot(size: size, scale: scale, expansion: 1)
        let full = plot.line(100).boundingRect, half = plot.line(100, depth: 0.5).boundingRect
        let flat = plot.line(100, depth: 0).boundingRect
        XCTAssertEqual(flat.height, 0, accuracy: 0.001)
        XCTAssertEqual(flat.minX, plot.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(plot.line(100, depth: 1), plot.line(100))
        XCTAssertEqual(plot.line(100, depth: 0), plot.line(0))
        // The same depth is reached an octave and a half lower: 36 dB at 24 dB an octave.
        XCTAssertLessThan(half.minX, full.minX)
        XCTAssertEqual(half.maxY, plot.bounds.maxY, accuracy: 0.001)
        // Nearly out, the left end has left the floor and stands clear of the wall's foot.
        let nearly = plot.line(100, depth: 0.05).boundingRect
        XCTAssertLessThan(nearly.maxY, plot.bounds.maxY - 1)
        XCTAssertLessThan(nearly.minX, plot.bounds.minX + 2)
    }
}
