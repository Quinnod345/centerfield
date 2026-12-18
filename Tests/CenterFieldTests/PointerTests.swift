import AppKit
import XCTest
@testable import CenterFieldCore
@testable import CenterField

@MainActor final class PointerTests: XCTestCase {
    private let mic = FieldSource(name: "Mic", kind: .input("interface"))
    private let music = FieldSource(name: "Music", kind: .application("example.music"))
    private let quick = FieldSource(name: "Chat", kind: .application("example.chat"))
    private let speakers = Destination(name: "Speakers", deviceUID: "interface")
    private let bus = Destination(name: "Call")
    private let size = CGSize(width: 920, height: 395)
    private var graph: Field {
        var f = Field(sources: [mic, music], outputs: [speakers, bus])
        f.connect(music.id, to: bus.id)
        f.connect(bus.id, to: speakers.id)
        return f
    }

    private func desk(_ f: Field) -> DeskLayout { DeskLayout(size: size, field: f, shortcuts: [quick]) }

    private func fixture() throws -> CenterFieldViewModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigurationStore(url: dir.appendingPathComponent("configuration.json"))
        try StudioStore(beside: store).write(.init(field: graph))
        let model = CenterFieldViewModel(store: store, observeLifecycle: false, review: true)
        addTeardownBlock { @MainActor in model.shutdown() }
        return model
    }

    func testTraceIncludesReturnWithoutPickingUpUnrelatedRoutes() throws {
        var f = graph
        let path = try XCTUnwrap(f.paths.first)
        let known: Set<UUID> = [music.id, bus.id, speakers.id, path.id, f.paths[1].id]
        f.outputs.append(Destination(name: "Isolated"))
        f.connect(mic.id, to: f.outputs[2].id)
        XCTAssertEqual(DeskHit.source(music.id).trace(in: f), known)
        XCTAssertEqual(DeskHit.output(speakers.id).trace(in: f), known)
        XCTAssertEqual(DeskHit.output(bus.id).trace(in: f), [music.id, path.id, bus.id])
        XCTAssertEqual(DeskHit.cable(path.id).trace(in: f), [music.id, path.id, bus.id])
        XCTAssertNil(DeskHit.shortcut(quick.id).trace(in: f))
        XCTAssertNil(DeskHit.gain(UUID()).trace(in: f))
    }

    func testFastCrossingIsSilentAndDwellNeverEditsOrListens() async throws {
        let model = try fixture()
        let start = model.document
        let selection = model.selection
        let hand = model.pointer
        let path = start.field.paths[0]
        hand.move(to: nil, position: .zero, time: 0)
        hand.move(to: .source(music.id), position: CGPoint(x: 100, y: 0), time: 0.01)
        hand.move(to: .cable(path.id), position: CGPoint(x: 180, y: 0), time: 0.02)
        hand.clear()
        try await Task.sleep(for: .milliseconds(190))
        XCTAssertNil(hand.near)
        XCTAssertNil(hand.detail)
        hand.move(to: .cable(path.id), position: CGPoint(x: 100, y: 0), time: 2)
        try await Task.sleep(for: .milliseconds(115))
        XCTAssertEqual(hand.near, .cable(path.id))
        XCTAssertNil(hand.detail)
        hand.move(to: .gain(path.id), position: CGPoint(x: 160, y: 0), time: 2.01)
        XCTAssertEqual(hand.near, .gain(path.id))
        try await Task.sleep(for: .milliseconds(410))
        XCTAssertEqual(hand.detail, .gain(path.id))
        XCTAssertEqual(model.document, start)
        XCTAssertEqual(selection, model.selection)
        XCTAssertNil(model.listening)
        XCTAssertFalse(model.canUndo)
        model.editor = .source
        XCTAssertNil(hand.detail)
        XCTAssertNil(hand.near)
    }

    func testOffersUseGraphValidationForFeedbackDuplicatesAndReturns() {
        let f = graph
        let d = desk(f)
        for origin in [music.id, mic.id, bus.id, speakers.id, UUID()] {
            for output in f.outputs {
                XCTAssertEqual(d.rejection(from: origin, to: .output(output.id)) == nil, f.canConnect(origin, to: output.id))
            }
        }
        XCTAssertEqual(d.rejection(from: music.id, to: .output(bus.id)), "Already connected")
        XCTAssertEqual(d.rejection(from: bus.id, to: .output(bus.id)), "A Mac input can’t feed itself")
        XCTAssertTrue(d.rejection(from: mic.id, to: .output(bus.id))?.contains("feed") == true)
        XCTAssertNil(d.rejection(from: music.id, to: .output(speakers.id)), "An offline monitor can keep saved routes")
        XCTAssertNotNil(d.rejection(from: bus.id, to: .newInput))
        XCTAssertNil(d.rejection(from: quick.id, to: .newInput))
        XCTAssertNil(d.rejection(from: quick.id, to: .output(bus.id)))
    }

    func testSocketHysteresisExcludesEdgesAndHiddenInput() throws {
        var f = graph
        let d = desk(f)
        let p = try XCTUnwrap(d.outputPoints[speakers.id])
        let edge = CGPoint(x: p.x - 53, y: p.y)
        let target = DropTarget.output(speakers.id)
        XCTAssertNil(d.destination(at: edge))
        XCTAssertEqual(d.destination(at: edge, holding: target), target)
        XCTAssertNil(d.destination(at: CGPoint(x: p.x - 57, y: p.y), holding: target))
        XCTAssertNil(d.destination(at: CGPoint(x: d.width + 1, y: p.y), holding: target))
        XCTAssertEqual(d.destination(at: d.newInput), .newInput)
        for i in 0 ..< 6 { f.outputs.append(Destination(name: "Mix \(i)")) }
        let full = desk(f)
        XCTAssertFalse(full.canAddInput)
        XCTAssertNil(full.destination(at: full.newInput, holding: .newInput))
        XCTAssertEqual(full.rejection(from: music.id, to: .newInput), "Output limit reached")
    }

    func testStableHitRegionsAtBothSizesAndNoTraceThroughEditor() throws {
        let f = graph
        for width in [920.0, 1280.0] {
            let d = DeskLayout(size: .init(width: width, height: width / 2 - 50), field: f, shortcuts: [quick])
            let id = f.paths[0].id
            let tag = try XCTUnwrap(d.tags(editing: nil)[id])
            let s = try XCTUnwrap(d.sourcePoints[music.id])
            let output = try XCTUnwrap(d.outputPoints[bus.id])
            let editor = try XCTUnwrap(d.editorCenter(id))
            XCTAssertNil(d.hit(editor, tags: [:], editing: id))
            XCTAssertEqual(d.hit(tag, tags: d.tags(editing: nil), editing: nil), .gain(id))
            XCTAssertEqual(d.hit(s, tags: [:], editing: nil), .sourceJack(music.id))
            XCTAssertEqual(d.hit(output, tags: [:], editing: nil), .outputJack(bus.id))
            XCTAssertNil(d.hit(CGPoint(x: output.x + d.nodeWidth - 17, y: output.y - 7.5), tags: [:], editing: nil))
            XCTAssertEqual(d.hit(CGPoint(x: d.newInput.x + 55, y: d.newInput.y), tags: [:], editing: nil), .newInput)
        }
    }

    func testHeldCableSurvivesCrossingThenYieldsToClearerPath() throws {
        let other = Destination(name: "Second")
        var f = Field(sources: [mic, music], outputs: [other, bus])
        let a = try XCTUnwrap(f.connect(mic.id, to: bus.id))
        let b = try XCTUnwrap(f.connect(music.id, to: other.id))
        let d = desk(f)
        let first = try XCTUnwrap(d.cables[a])
        let second = try XCTUnwrap(d.cables[b])
        let crossing = try XCTUnwrap((0 ... 120).map { first.point(at: CGFloat($0) / 120) }
            .min { second.distance(to: $0) < second.distance(to: $1) })
        XCTAssertLessThan(second.distance(to: crossing), 8)
        XCTAssertEqual(d.nearestCable(at: crossing, radius: 12, holding: a), a)
        XCTAssertEqual(d.nearestCable(at: crossing, radius: 12, holding: b), b)
        XCTAssertEqual(d.listenPoint(at: crossing, holding: .path(b)), .path(b))
        XCTAssertEqual(d.nearestCable(at: second.point(at: 0.2), radius: 12, holding: a), b)
    }

    func testQuickAddIsAtomicForCancelledInvalidAndCompletedDrops() throws {
        let model = try fixture()
        let start = model.document
        model.dropShortcut(quick, on: .output(UUID()))
        XCTAssertEqual(model.document, start)
        model.dropShortcut(quick, on: .newInput)
        XCTAssertEqual(model.draftSource, quick)
        XCTAssertFalse(model.addInput("Call", from: quick.id))
        model.cancel()
        XCTAssertNil(model.draftSource)
        XCTAssertEqual(model.document, start)
        XCTAssertFalse(model.canUndo)
        model.dropShortcut(quick, on: .newInput)
        XCTAssertTrue(model.addInput("Stream", from: quick.id))
        model.editor = nil
        XCTAssertEqual(model.field.sources.count, 3)
        XCTAssertEqual(model.field.outputs.count, 3)
        XCTAssertEqual(model.field.paths.last?.from, quick.id)
        model.undo()
        XCTAssertEqual(model.document, start)
        XCTAssertFalse(model.canUndo)
        model.dropShortcut(quick, on: .output(speakers.id))
        XCTAssertEqual(model.field.paths.last?.from, quick.id)
        XCTAssertEqual(model.field.paths.last?.to, speakers.id)
        model.undo()
        XCTAssertEqual(model.document, start)
        XCTAssertFalse(model.canUndo)
    }

    func testLongAndAdjacentGesturesHaveDistinctUndoSteps() async throws {
        let model = try fixture()
        let id = model.field.paths[0].id
        model.beginPointerEdit()
        model.changePath(id, key: "gain") { $0.gainDB = -3 }
        try await Task.sleep(for: .milliseconds(525))
        model.changePath(id, key: "gain") { $0.gainDB = -6 }
        model.finishPointerEdit(cancelled: false)
        model.beginPointerEdit()
        model.changePath(id, key: "gain") { $0.gainDB = -9 }
        model.finishPointerEdit(cancelled: false)
        model.undo()
        XCTAssertEqual(model.field.path(id)?.gainDB, -6)
        model.undo()
        XCTAssertEqual(model.field.path(id)?.gainDB, 0)
        XCTAssertFalse(model.canUndo)
    }

    func testCancelAndReturningToStartPreserveUndoRedoAndBypassMemory() throws {
        let model = try fixture()
        let id = model.field.paths[0].id
        let target = FilterTarget.path(id)
        model.setFilter(target, to: 70)
        model.setFilter(target, to: 100)
        model.undo()
        let initial = model.document
        for cancel in [true, false] {
            model.beginPointerEdit()
            model.setFilter(target, to: 190)
            model.setFilter(target, to: 0)
            if !cancel { model.setFilter(target, to: 70) }
            model.finishPointerEdit(cancelled: cancel)
            XCTAssertEqual(model.document, initial)
            XCTAssertNil(model.lastCutoff[target])
            XCTAssertTrue(model.canUndo)
            XCTAssertTrue(model.canRedo)
        }
        model.redo()
        XCTAssertEqual(target.value(in: model.field), 100)
    }

    func testPresetPreviewComparesAgainstTheCurrentOutputWithoutApplyingIt() throws {
        let map = SpeakerChannelMap.fallback(channelCount: 6)
        let base = MixPreset.flat.settings(for: map)
        let air = MixPreset.rearAir.settings(for: map)
        let count = air.channelSends.sends.count
        XCTAssertGreaterThan(count, 0)
        XCTAssertTrue(base.preview(replacing: air).hasPrefix("Removes \(count)"))
        XCTAssertTrue(air.preview(replacing: base).hasPrefix("Adds \(count)"))
        XCTAssertEqual(air.preview(replacing: MixPreset.rearAir.settings(for: map)), "Matches the current mix")
        XCTAssertTrue(air.matches(MixPreset.rearAir.settings(for: map)))
    }

    func testQuickRouteOfferCountsOnlyMissingPairsAndRespectsCapacity() throws {
        let route = GroupRouteSuggestion(id: "pair", title: "Pair", sources: [0, 1], destinations: [4, 5], highPassHz: 100)
        let one = ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -7, highPassHz: 72)
        let existing = ChannelSendSet(sends: [one])
        XCTAssertTrue(route.offer(in: existing).enabled)
        XCTAssertTrue(route.offer(in: existing).detail.contains("1 new send"))
        let both = try existing.adding(connections: route.connections, channelCount: 6)
        XCTAssertFalse(route.offer(in: both).enabled)
        XCTAssertEqual(both.sends.first, one)
        var full = [ChannelSend]()
        for from in 0 ..< 8 {
            for to in 0 ..< 8 where from != to && to != 4 && to != 5 {
                full.append(ChannelSend(sourceChannel: from, destinationChannel: to))
            }
        }
        for to in [4, 5] {
            for from in 2 ... 6 where from != to {
                full.append(ChannelSend(sourceChannel: from, destinationChannel: to))
            }
        }
        let limited = ChannelSendSet(sends: Array(full.prefix(ChannelSendSet.maxSendCount - 1)))
        XCTAssertFalse(route.offer(in: limited).enabled)
        XCTAssertThrowsError(try limited.adding(connections: route.connections, channelCount: 8))
    }

    func testSilentFilterTargetsStayEditableWithoutUnmuting() {
        var f = graph
        let send = ChannelSend(sourceChannel: 0, destinationChannel: 1, isEnabled: false)
        f.outputs[0].settings.channelSends = .init(sends: [send])
        let filter = FilterTarget.send(output: speakers.id, id: send.id)
        filter.write(107, in: &f)
        XCTAssertTrue(filter.isSilent(in: f))
        XCTAssertEqual(filter.value(in: f), 107)
        f.outputs[0].settings.channelSends.sends[0].isEnabled = true
        XCTAssertFalse(filter.isSilent(in: f))
        let cable = FilterTarget.path(f.paths[0].id)
        f.paths[0].muted = true
        cable.write(95, in: &f)
        XCTAssertTrue(cable.isSilent(in: f))
        XCTAssertTrue(f.paths[0].muted)
        f.paths[0].muted = false
        f.paths[0].mapping = []
        XCTAssertTrue(cable.isSilent(in: f))
        f.paths[0].mapping = nil
        XCTAssertFalse(cable.isSilent(in: f))
    }

    func testCableExplanationReportsCauseOfSilenceBeforeLevel() {
        var f = graph
        let hit = DeskHit.cable(f.paths[0].id)
        func hint(missing: Set<UUID> = []) -> String {
            hit.explanation(in: f, missing: missing, quick: []) ?? ""
        }
        f.paths[0].highPassHz = 120
        XCTAssertTrue(hint().contains("120 Hz"))
        XCTAssertTrue(hint(missing: [music.id]).contains("Waiting for audio"))
        f.paths[0].gainDB = -60
        XCTAssertTrue(hint().contains("Fader down"))
        f.paths[0].mapping = []
        XCTAssertTrue(hint().contains("No channels mapped"))
        f.paths[0].muted = true
        XCTAssertTrue(hint().contains("Muted"))
        f.paths.removeFirst()
        XCTAssertEqual(hint(), "")
    }

    func testCutoffGrabOffsetAndFineDragUseSameRuleAtEverySize() {
        for width in [120.0, 540.0] {
            let plot = FilterPlot(size: .init(width: width, height: 90), scale: .init(maximum: 250), expansion: 1)
            func contact(_ delta: CGFloat) -> Contact {
                Contact(local: CGPoint(x: plot.x(100) + 4 + delta, y: 0), window: .zero,
                        translation: .init(width: delta, height: 0), modifiers: [], clicks: 1)
            }
            XCTAssertEqual(plot.adjustedCutoff(at: contact(0), from: 100, fine: false), 100)
            XCTAssertEqual(plot.adjustedCutoff(at: contact(-60), from: 100, fine: true), 80)
            XCTAssertEqual(plot.adjustedCutoff(at: contact(900), from: 100, fine: true), 250)
            XCTAssertEqual(plot.adjustedCutoff(at: contact(-900), from: 100, fine: true), 0)
        }
    }
}
