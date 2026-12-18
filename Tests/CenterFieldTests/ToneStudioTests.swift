import XCTest
@testable import CenterField
@testable import CenterFieldCore

@MainActor final class ToneStudioTests: XCTestCase {
    private func fixture() throws -> (CenterFieldViewModel, ConfigurationStore, UserDefaults) {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let store = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        let source = FieldSource(name: "Narration", kind: .input("mic"))
        var receiver = Destination(name: "Main", deviceUID: "main", map: .fallback(channelCount: 6))
        receiver.settings.channelSends.sends = [ChannelSend(sourceChannel: 0, destinationChannel: 4, highPassHz: 145)]
        var field = Field(sources: [source], outputs: [receiver])
        field.connect(source.id, to: receiver.id)
        field.paths[0].highPassHz = 74
        try StudioStore(beside: store).write(StudioDocument(field: field))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        return (CenterFieldViewModel(store: store, observeLifecycle: false, preferenceStore: defaults), store, defaults)
    }

    func testCompletePresetSceneAndCurveRoundTrip() throws {
        let (model, store, defaults) = try fixture()
        let output = model.field.outputs[0]
        let send = output.settings.channelSends.sends[0]
        let endpoints: [EQTarget] = [.source(model.field.sources[0].id), .path(model.field.paths[0].id),
                                     .output(output.id), .channel(output, 3), .send(output.id, send.id), .channel(model.field.sources[0], 0)]
        let sequence = ["host", "chest", "screen", "soft-center", "height", "dialog"]
        for (target, key) in zip(endpoints, sequence) {
            let preset = try XCTUnwrap(SoundPreset.named(key))
            model.applySound(preset, to: target)
            XCTAssertEqual(target.equalizer(in: model.field), preset.eq)
        }
        let captured = model.field
        XCTAssertEqual(captured.outputs[0].settings.channelSends.sends[0].highPassHz, 145)
        XCTAssertEqual(captured.paths[0].highPassHz, 74)
        XCTAssertTrue(model.storeSound(" My voice ", for: endpoints[0]))
        XCTAssertFalse(model.storeSound("my VOICE", for: endpoints[1]))
        XCTAssertTrue(model.storeOutputMix("Projector", output: output.id))
        XCTAssertFalse(model.storeOutputMix("PROJECTOR", output: output.id))
        model.saveScene(named: "Cinema")
        for target in endpoints { model.changeEQ(target) { $0 = .flat } }
        let mix = try XCTUnwrap(model.document.mixes.first)
        model.applyMix(mix)
        XCTAssertEqual(model.field.outputs[0].settings, captured.outputs[0].settings)
        XCTAssertNil(model.field.sources[0].equalizer)
        model.recall(try XCTUnwrap(model.document.scenes.first))
        XCTAssertEqual(model.field, captured)
        model.flushSave()
        let again = CenterFieldViewModel(store: store, observeLifecycle: false, preferenceStore: defaults)
        XCTAssertEqual(again.field, captured)
        XCTAssertEqual(again.document.mixes.first, mix)
        XCTAssertEqual(again.toneHistory.count, endpoints.count)
        XCTAssertEqual(again.document.tones?.saved.first?.eq, captured.sources[0].equalizer)
        let saved = try XCTUnwrap(again.document.tones?.saved.first)
        again.deleteTone(saved.id)
        XCTAssertEqual(again.document.tones?.saved.count, 0)
        again.undo()
        XCTAssertEqual(again.document.tones?.saved, [saved])
    }

    func testPersonalizationToggleOldPreferencesAndNoRewriteOnLaunch() throws {
        let (model, store, defaults) = try fixture()
        defaults.set(Data(#"{"showStatusItem":false,"keepPlaying":true,"quickAdd":false,"animatedCables":true,"showGrid":false,"step":"fine"}"#.utf8),
                     forKey: "CenterField.DeskPreferences.v1")
        let file = StudioStore(beside: store).url
        var originalData = try Data(contentsOf: file)
        originalData.append(contentsOf: "\n \n".utf8)
        try originalData.write(to: file)
        let actual = CenterFieldViewModel(store: store, observeLifecycle: false, preferenceStore: defaults)
        actual.flushSave()
        XCTAssertEqual(try Data(contentsOf: file), originalData)
        XCTAssertFalse(actual.preferences.showStatusItem)
        XCTAssertEqual(actual.preferences.step, .fine)
        XCTAssertTrue(actual.preferences.learnPresets)
        let target = EQTarget.source(model.field.sources[0].id)
        actual.applySound(try XCTUnwrap(SoundPreset.named("host")), to: target)
        XCTAssertEqual(actual.toneHistory.count, 1)
        actual.preferences.learnPresets = false
        actual.preferences.suggestOnly = true
        actual.applySound(try XCTUnwrap(SoundPreset.named("spoken")), to: target)
        XCTAssertTrue(actual.toneHistory.isEmpty)
        XCTAssertEqual(actual.document.tones?.choices.count, 1)
        XCTAssertTrue(actual.storeSound("Clean", for: target))
        actual.forgetToneChoices()
        actual.flushSave()
        let again = CenterFieldViewModel(store: store, observeLifecycle: false, preferenceStore: defaults)
        XCTAssertFalse(again.preferences.learnPresets)
        XCTAssertTrue(again.preferences.suggestOnly)
        XCTAssertTrue(again.document.tones?.choices.isEmpty == true)
        XCTAssertEqual(again.document.tones?.saved.first?.name, "Clean")
    }

    func testEveryPresetAndCoincidentFilterIsAddressableAtMinimumGraphSize() {
        let plot = EQPlot(size: CGSize(width: 514, height: 188))
        let extremes = [20.0, 200, 20_000].flatMap { f in
            [-18.0, 0, 18].map { gain in Equalizer(Array(repeating: EQBand(.bell, f, gain), count: 8)) }
        }
        for eq in SoundPreset.all.map(\.eq) + extremes {
            let grips = plot.handles(eq)
            for (i, p) in grips.enumerated() {
                XCTAssertEqual(plot.near(p, in: eq, selected: 0), i)
                XCTAssertTrue(plot.box.insetBy(dx: -1, dy: -1).contains(p))
                for j in (i + 1)..<grips.count { XCTAssertGreaterThan(hypot(p.x - grips[j].x, p.y - grips[j].y), 21) }
            }
        }
    }
}
