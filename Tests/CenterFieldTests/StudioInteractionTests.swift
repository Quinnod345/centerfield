import XCTest
@testable import CenterFieldCore
@testable import CenterField

@MainActor final class StudioInteractionTests: XCTestCase {
    private func document() -> StudioDocument {
        let a = FieldSource(name: "A", kind: .tone(750))
        let b = FieldSource(name: "B", kind: .tone(1500))
        let virtual = Destination(name: "Presentation")
        let hardware = Destination(name: "Local", deviceUID: "outputs.1")
        var field = Field(sources: [a, b], outputs: [hardware, virtual], headphoneID: hardware.id)
        field.connect(a.id, to: virtual.id)
        field.connect(virtual.id, to: hardware.id)
        return StudioDocument(field: field)
    }

    private func fixture() throws -> (ConfigurationStore, CenterFieldViewModel) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        try StudioStore(beside: legacy).write(document())
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (legacy, CenterFieldViewModel(store: legacy, observeLifecycle: false))
    }

    func testCreateEditUndoRecallAndRelaunch() throws {
        let (disk, m) = try fixture()
        let b = m.field.sources[1].id
        let hardware = m.field.outputs[0].id
        m.beginConnection(b)
        m.select(.output(hardware))
        let new = try XCTUnwrap(m.selectedPath)
        XCTAssertEqual(m.field.paths.count, 3)
        XCTAssertEqual(new.from, b)
        XCTAssertEqual(new.to, hardware)
        m.changePath(new.id, key: "fader") { $0.gainDB = -9 }
        m.changePath(new.id, key: "fader") { $0.gainDB = -10 }
        m.undo()
        XCTAssertEqual(m.selectedPath?.gainDB, 0)
        m.redo()
        m.changePath(new.id) { $0.highPassHz = 120; $0.mapping = [.init(sourceChannel: 0, destinationChannel: 1)] }
        m.saveScene(named: "Tracked")
        let scene = try XCTUnwrap(m.document.scenes.first)
        m.remove(b)
        XCTAssertEqual(m.field.paths.count, 2)
        XCTAssertTrue(m.dirty)
        m.recall(scene)
        XCTAssertEqual(m.field, scene.field)
        XCTAssertFalse(m.dirty)
        m.flushSave()
        let again = CenterFieldViewModel(store: disk, observeLifecycle: false)
        XCTAssertEqual(again.field, scene.field)
        XCTAssertEqual(again.field.path(new.id)?.gainDB, -10)
        XCTAssertEqual(again.field.path(new.id)?.highPassHz, 120)
        XCTAssertEqual(again.title, "Tracked")
        XCTAssertNil(again.listening)
        XCTAssertNil(again.activeRoute)
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.url.path))
    }

    func testSavedSurroundMixSurvivesStereoEdit() throws {
        let (_, m) = try fixture()
        let out = m.field.outputs[0].id
        m.select(.output(out))
        var mix = CenterMixSettings(centerSend: 3.4, channelControls: .init(channelCount: 6))
        mix.channelSends.append(.init(sourceChannel: 0, destinationChannel: 5, highPassHz: 120), channelCount: 6)
        let scene = SavedScene(name: "Surround", channelCount: 6, settings: mix)
        m.applyMix(scene)
        XCTAssertEqual(m.settings.channelControls.controls.count, 2)
        XCTAssertEqual(m.settings.channelSends.sends.count, 0)
        XCTAssertEqual(scene.settings.channelSends.sends.count, 1)
        XCTAssertEqual(scene.settings.channelControls.controls.count, 6)
        XCTAssertEqual(m.document.profiles.first?.channelCount, 2)
        m.applyPreset(.flat)
        XCTAssertEqual(m.settings.stereoCenterFocus, 0)
        XCTAssertEqual(m.settings.centerSend, 0)
    }

    func testCorruptLayoutDoesNotGetOverwritten() throws {
        let (old, _) = try fixture()
        let path = StudioStore(beside: old).url
        let sample = Data("newer document".utf8)
        try sample.write(to: path)
        let m = CenterFieldViewModel(store: old, observeLifecycle: false)
        XCTAssertNotNil(m.saveError)
        m.selectSystemMix()
        m.flushSave()
        XCTAssertEqual(try Data(contentsOf: path), sample)
    }

    func testKeyboardEditingAndNoImplicitListen() throws {
        let (_, m) = try fixture()
        // Tab chooses the first cable. Until then the keys have no cable to act on.
        XCTAssertTrue(m.handle(key: 48, characters: "\t", reverse: false))
        let id = try XCTUnwrap(m.selectedPath?.id)
        XCTAssertEqual(id, m.field.paths.first?.id)
        XCTAssertTrue(m.handle(key: 125, characters: nil, reverse: false))
        XCTAssertEqual(m.selectedPath?.gainDB, -1)
        XCTAssertTrue(m.handle(key: 46, characters: "m", reverse: false))
        XCTAssertEqual(m.selectedPath?.muted, true)
        XCTAssertTrue(m.handle(key: 48, characters: "\t", reverse: false))
        XCTAssertNotEqual(m.selectedPath?.id, id)
        XCTAssertTrue(m.handle(key: 48, characters: "\t", reverse: true))
        XCTAssertEqual(m.selectedPath?.id, id)
        XCTAssertTrue(m.handle(key: 37, characters: "l", reverse: false))
        XCTAssertNil(m.listening)
        XCTAssertTrue(m.handle(key: 51, characters: nil, reverse: false))
        XCTAssertNil(m.field.path(id))
        m.undo()
        XCTAssertNotNil(m.field.path(id))
    }

    func testGeometryMatchesMagnetTraceAndProbe() throws {
        let graph = document().field
        for size in [CGSize(width: 920, height: 395), CGSize(width: 1280, height: 595)] {
            let desk = DeskLayout(size: size, field: graph, shortcuts: [])
            let first = graph.sources[0].id
            let second = graph.sources[1].id
            let hardware = graph.outputs[0].id
            let virtual = graph.outputs[1].id
            let point = try XCTUnwrap(desk.outputPoints[hardware])
            let near = CGPoint(x: point.x - 19, y: point.y + 11)
            XCTAssertEqual(desk.drop(at: near, from: second), .output(hardware))
            XCTAssertNil(desk.drop(at: CGPoint(x: point.x - 118, y: point.y + 99), from: second))
            XCTAssertNil(desk.drop(at: point, from: virtual))
            XCTAssertEqual(desk.listenPoint(at: point), .output(hardware))
            XCTAssertEqual(desk.listenPoint(at: try XCTUnwrap(desk.sourcePoints[first])), .source(first))
            for path in graph.paths {
                let cable = try XCTUnwrap(desk.cables[path.id])
                XCTAssertEqual(desk.listenPoint(at: cable.middle), .path(path.id))
                XCTAssertTrue((desk.leftX ... desk.rightX).contains(cable.middle.x))
            }
        }
    }

    func testFivePathsKeepLabelsOnTheirCablesAndClearOfTheFader() throws {
        let system = FieldSource(name: "System audio", kind: .system)
        let music = FieldSource(name: "Music", kind: .application("com.apple.Music"))
        let safari = FieldSource(name: "Safari", kind: .application("com.apple.Safari"))
        let monitor = Destination(name: "Speakers", deviceUID: "built-in")
        let bus = Destination(name: "Studio feed")
        var graph = Field(sources: [system, music, safari], outputs: [monitor, bus])
        graph.connect(system.id, to: monitor.id)
        graph.connect(music.id, to: bus.id)
        graph.connect(safari.id, to: bus.id)
        graph.connect(system.id, to: bus.id)
        graph.connect(music.id, to: monitor.id)
        let incoming = graph.incoming(bus.id)
        XCTAssertEqual(incoming.count, 3)
        XCTAssertEqual(graph.upstream(bus.id), Set(incoming.flatMap { [$0.id, $0.from] } + [bus.id]))
        for size in [CGSize(width: 920, height: 395), CGSize(width: 1120, height: 495), CGSize(width: 1280, height: 595)] {
            let desk = DeskLayout(size: size, field: graph, shortcuts: [])
            XCTAssertEqual(desk.tags(editing: nil).count, 5)
            for path in graph.paths {
                let editor = try XCTUnwrap(desk.editorCenter(path.id))
                var boxes = [CGRect(x: editor.x - desk.inlineWidth / 2, y: editor.y - 48,
                                    width: desk.inlineWidth, height: 96)]
                let tags = desk.tags(editing: path.id)
                XCTAssertEqual(tags.count, 4, "Width \(size.width), from \(graph.name(path.from)) to \(graph.name(path.to))")
                XCTAssertNil(tags[path.id])
                for (id, point) in tags {
                    let cable = try XCTUnwrap(desk.cables[id])
                    XCTAssertLessThan(cable.distance(to: point), 10)
                    let rect = CGRect(x: point.x - 42, y: point.y - 14, width: 84, height: 28)
                    XCTAssertFalse(boxes.contains { $0.intersects(rect) })
                    XCTAssertGreaterThan(rect.minX, desk.leftX)
                    XCTAssertLessThan(rect.maxX, desk.rightX)
                    boxes.append(rect)
                }
            }
        }
    }

    func testSceneNamesAndNewInputValidation() throws {
        let (_, m) = try fixture()
        let first = m.field.sources[0].id
        XCTAssertFalse(m.addInput(" PRESENTATION  ", from: first))
        XCTAssertFalse(m.addInput("   "))
        XCTAssertTrue(m.addInput(" Call ", from: first))
        let added = try XCTUnwrap(m.field.outputs.last)
        XCTAssertEqual(added.name, "Call")
        XCTAssertTrue(added.isVirtual)
        XCTAssertEqual(m.selectedPath?.to, added.id)
        m.saveScene(named: " Version 1 ")
        let scene = try XCTUnwrap(m.document.scenes.first)
        m.deleteScene(scene.id)
        XCTAssertTrue(m.document.scenes.isEmpty)
        m.undo()
        XCTAssertEqual(m.document.scenes.first, scene)
        m.undo()
        XCTAssertEqual(m.title, "Current mix")
        XCTAssertFalse(m.dirty)
    }

    func testTheDeskOpensWithNothingChosen() throws {
        let (_, m) = try fixture()
        // A chosen cable has its level editor open. Opening the desk or
        // recalling a scene is not a hand choosing a cable.
        XCTAssertFalse(m.field.paths.isEmpty)
        XCTAssertNil(m.selection, "the desk opened with a cable chosen")
        let levels = m.field.paths.map(\.gainDB)
        XCTAssertFalse(m.handle(key: 125, characters: nil, reverse: false), "an arrow key acted with nothing chosen")
        XCTAssertFalse(m.handle(key: 51, characters: nil, reverse: false), "Delete acted with nothing chosen")
        XCTAssertEqual(m.field.paths.map(\.gainDB), levels)
        m.select(m.field.paths.first.map { .path($0.id) })
        m.saveScene(named: "Kept")
        m.recall(try XCTUnwrap(m.document.scenes.first))
        XCTAssertNil(m.selection, "recalling a scene chose a cable")
    }

    func testACableThatGoesLeavesNothingSelected() throws {
        let (_, m) = try fixture()
        let b = m.field.sources[1].id
        let hardware = m.field.outputs[0].id
        let kept = m.field.paths.map(\.id)
        // A selected cable has its level editor open on the desk. When that
        // cable goes, no other cable's editor opens in its place.
        m.connect(b, to: hardware)
        let made = try XCTUnwrap(m.selectedPath)
        m.remove(made.id)
        XCTAssertEqual(m.field.paths.map(\.id), kept)
        XCTAssertNil(m.selection, "disconnecting a cable chose another one")
        m.undo()
        XCTAssertNotNil(m.field.path(made.id))
        XCTAssertNil(m.selection, "bringing the cable back does not choose it")
        m.select(.path(made.id))
        m.undo()
        XCTAssertEqual(m.field.paths.map(\.id), kept)
        XCTAssertNil(m.selection, "undoing a connection chose another cable")
        // A cable that stays keeps its selection through an unrelated change.
        m.select(.path(kept[0]))
        m.redo()
        XCTAssertEqual(m.selection, .path(kept[0]))
    }

    func testSavedLayoutRefreshesSpeakerRolesWhenTheReceiverReturns() throws {
        let (disk, _) = try fixture()
        let physical = AudioDeviceSummary(id: 7, uid: "mock.avr", name: "Living room",
                                          outputChannelCount: 6,
                                          speakerMap: .init(center: 2, lfe: 3), sampleRate: 48000)
        var output = Destination(physical)
        output.name = "Saved output"
        output.map = .init(left: nil, right: nil, center: nil, lfe: nil,
                           leftSurround: nil, rightSurround: nil, channelCount: physical.outputChannelCount)
        output.settings.dryGain = 0.6
        let field = Field(outputs: [output])
        let scene = FieldScene(name: "Receiver", field: field)
        try StudioStore(beside: disk).write(.init(field: field, scenes: [scene]))
        let model = CenterFieldViewModel(store: disk, observeLifecycle: false, devices: .init(outputs: [physical]))
        XCTAssertEqual(model.currentSpeakerMap, physical.speakerMap)
        XCTAssertEqual(model.selectedOutput?.name, physical.name)
        XCTAssertEqual(model.settings.dryGain, 0.6)
        XCTAssertEqual(model.title, "Receiver")
        XCTAssertEqual(model.field.outputs.first?.id, output.id)
    }
}
