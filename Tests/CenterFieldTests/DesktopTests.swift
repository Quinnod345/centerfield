import AppKit
import XCTest
@testable import CenterFieldCore
@testable import CenterField

final class GuideTests: XCTestCase {
    func testEveryTopicHasAnArticleAndReachableNextSteps() throws {
        let guide = Guide.shared
        XCTAssertEqual(guide.articles.count, HelpTopic.allCases.count)
        for topic in HelpTopic.allCases {
            let page = try XCTUnwrap(guide.articles[topic], topic.rawValue)
            XCTAssertEqual(guide.search(topic.rawValue).first, topic)
            XCTAssertGreaterThan(page.lines.count, 4, topic.rawValue)
            XCTAssertTrue(page.lines.contains { $0.hasPrefix("### ") })
            XCTAssertFalse(topic.related.isEmpty)
            XCTAssertTrue(topic.related.allSatisfy { $0 != topic && guide.articles[$0] != nil })
        }
    }

    func testFindByTaskSymptomAndSynonym() {
        let guide = Guide.shared
        XCTAssertEqual(guide.search("   "), HelpTopic.allCases)
        XCTAssertEqual(guide.search("record a mix").first, .recording)
        XCTAssertEqual(guide.search("zoom").first, .calls)
        XCTAssertEqual(guide.search("HIGH-PASS filter").first, .filters)
        XCTAssertEqual(guide.search("cutoff").first, .filters)
        XCTAssertEqual(guide.search("virtual mic").first, .macInput)
        XCTAssertEqual(guide.search("5.1").first, .channels)
        XCTAssertEqual(guide.search("7.1").first, .channels)
        XCTAssertEqual(guide.search("5.1.2").first, .room)
        XCTAssertEqual(guide.search("7.1.4").first, .room)
        XCTAssertTrue(guide.search("5.1").contains(.room))
        XCTAssertEqual(guide.search("echo").first, .echo)
        XCTAssertEqual(guide.search("dropouts").first, .signal)
        XCTAssertEqual(guide.search("HOTKEYS").first, .shortcuts)
        XCTAssertEqual(guide.search("front wash").first, .presets)
        XCTAssertEqual(guide.search("permissions").first, .privacy)
        XCTAssertEqual(guide.search("AirPlay").first, .airPlay)
        XCTAssertEqual(guide.search("HomePod").first, .airPlay)
        XCTAssertEqual(guide.search("AVR").first, .room)
        XCTAssertEqual(guide.search("calibration").first, .measure)
        XCTAssertEqual(guide.search("auto sync").first, .sync)
        XCTAssertEqual(guide.search("parametric EQ").first, .equalizer)
        XCTAssertEqual(guide.search("suggestions").first, .suggestions)
        XCTAssertTrue(guide.search("Zyzzyva987").isEmpty)
    }

    func testSystemHelpIndexRespectsResultLimitAndUsesArticleIdentity() {
        let index = GuideIndex { _, _ in }
        var results = [String]()
        index.searchForItems(withSearch: "mix", resultLimit: 2) { results = $0.compactMap { $0 as? String } }
        XCTAssertEqual(results.count, 2)
        for item in results {
            XCTAssertEqual(index.localizedTitles(forItem: item), ["CenterField Help", item])
        }
        XCTAssertTrue(index.localizedTitles(forItem: "missing").isEmpty)
        index.searchForItems(withSearch: "mix", resultLimit: 0) { XCTAssertTrue($0.isEmpty) }
    }

    @MainActor func testHelpNavigationRemembersSearchAndClearsForwardOnNewPage() async {
        let reader = GuideReader()
        reader.visit(.presets)
        reader.search("Zoom")
        XCTAssertEqual(reader.place.topic, .calls)
        reader.visit(.settings)
        reader.back()
        XCTAssertEqual(reader.place, .init(topic: .calls, query: "Zoom"))
        reader.back()
        XCTAssertEqual(reader.place.topic, .presets)
        reader.forward()
        XCTAssertEqual(reader.place.topic, .calls)
        reader.visit(.levels)
        XCTAssertFalse(reader.canGoForward)
        reader.search("zzzz9")
        XCTAssertNil(reader.place.topic)
        reader.search("")
        XCTAssertEqual(reader.place.topic, .levels)
        reader.move(1)
        XCTAssertEqual(reader.place.topic, .filters)
    }

    func testContextHelpTracksEditedPage() {
        let output = Editor.output(UUID())
        XCTAssertEqual(output.topic(page: .channels), .channels)
        XCTAssertEqual(output.topic(page: .sends), .sends)
        XCTAssertEqual(output.topic(page: .signal), .signal)
        XCTAssertEqual(output.topic(page: .mix), .mix)
        XCTAssertEqual(Editor.input(nil).topic(page: .mix), .macInput)
        XCTAssertEqual(Editor.scenes.topic(page: .mix), .scenes)
        XCTAssertEqual(Editor.listen.topic(page: .mix), .headphones)
    }
}

@MainActor final class DesktopTests: XCTestCase {
    private func fixture(preferences: UserDefaults? = nil, mixes: [SavedScene] = []) throws -> CenterFieldViewModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = ConfigurationStore(url: url.appendingPathComponent("configuration.json"))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let source = FieldSource(name: "Tone", kind: .tone(750))
        let monitor = Destination(name: "Reference", deviceUID: "reference", map: .fallback(channelCount: 6))
        let bus = Destination(name: "Call")
        var field = Field(sources: [source], outputs: [monitor, bus])
        field.connect(source.id, to: monitor.id)
        try StudioStore(beside: file).write(.init(field: field, mixes: mixes))
        return CenterFieldViewModel(store: file, observeLifecycle: false, review: true, preferenceStore: preferences)
    }

    func testSixOriginalFactoryPresetsKeepTheirLevelsAndSends() throws {
        let m = try fixture()
        let rows: [(MixPreset, Float, Float, Float, Float, [Float], [Float])] = [
            (.flat, 1, 0, 0, 0, [0, 0, 0, 0], []),
            (.centerBoost, 0.9, 3.4, 0.35, 140, [-3, 4, 0, 0], []),
            (.dialogue, 0.95, 1.4, 0.25, 120, [-2, 3, -1.5, -1.5], []),
            (.night, 0.85, 1, 0.2, 160, [-10, 2, -4, -4], []),
            (.rearAir, 1, 0.75, 0.15, 100, [-2, 1, 3, 3], [-20, -20, -28, -28]),
            (.frontWash, 1, 0.65, 0.15, 110, [0, 0, 0, 0], [-14, -14, -24, -24])
        ]
        XCTAssertEqual(rows.map { $0.0 }, Array(MixPreset.allCases.prefix(6)))
        XCTAssertEqual(MixPreset.allCases.count, 18)
        for (preset, front, center, focus, cut, gains, sends) in rows {
            m.applyPreset(preset)
            let value = m.settings
            XCTAssertEqual(value.dryGain, front)
            XCTAssertEqual(value.centerSend, center)
            XCTAssertEqual(value.stereoCenterFocus, focus)
            XCTAssertEqual(value.centerBassGuardHz, cut)
            XCTAssertEqual(value.channelControls.controls.map(\.gainDecibels), [0, 0] + gains)
            XCTAssertEqual(value.channelSends.sends.map(\.gainDecibels), sends)
            XCTAssertTrue(value.hardLimit && value.preserveExistingCenter)
            XCTAssertTrue(value.matches(preset.settings(for: m.currentSpeakerMap)))
            let stereo = preset.settings(for: .fallback(channelCount: 2))
            XCTAssertTrue(stereo.channelSends.sends.isEmpty)
            XCTAssertEqual(stereo.channelControls.controls.count, 2)
            XCTAssertTrue(stereo.presetDetail(for: .fallback(channelCount: 2)).contains("Dialogue"))
        }
    }

    func testSameSoundKeepsTheChosenNameAndEditsClearTheCheckmark() throws {
        let night = MixPreset.night.settings(for: .fallback(channelCount: 6))
        let first = SavedScene(name: "Evening", channelCount: 6, settings: night)
        let second = SavedScene(name: "Quiet", channelCount: 6, settings: night)
        let m = try fixture(mixes: [first, second])
        func choice() throws -> OutputMixChoice? { m.matchingMix(for: try XCTUnwrap(m.selectedOutput)) }
        m.applyMix(first)
        XCTAssertEqual(try choice(), .saved(first.id))
        m.applyMix(second)
        XCTAssertEqual(try choice(), .saved(second.id))
        m.settings.dryGain = 0.42
        XCTAssertNil(try choice())
        m.undo()
        XCTAssertEqual(try choice(), .saved(second.id))
        m.applyPreset(.night)
        XCTAssertEqual(try choice(), .factory(.night))
    }

    func testMatchIgnoresOnlyGeneratedSendIDs() {
        let map = SpeakerChannelMap()
        let applied = MixPreset.rearAir.settings(for: map)
        var other = MixPreset.rearAir.settings(for: map)
        XCTAssertNotEqual(applied, other)
        XCTAssertTrue(applied.matches(other))
        other.channelSends.sends[0].highPassHz = 50
        XCTAssertFalse(applied.matches(other))
        other = applied
        other.channelSends.sends[0].isEnabled = false
        XCTAssertFalse(applied.matches(other))
        other = applied
        other.channelControls.controls[0].isMuted = true
        XCTAssertFalse(applied.matches(other))
    }

    func testPresetUndoStopsAtEachChoiceAndOnlyAffectsSelectedDestination() throws {
        let m = try fixture()
        let previous = m.document
        let untouched = m.field.inputs[0]
        m.applyPreset(.night)
        let night = m.document
        m.applyPreset(.rearAir)
        XCTAssertEqual(m.field.inputs[0], untouched)
        m.undo()
        XCTAssertEqual(m.document, night)
        m.undo()
        XCTAssertEqual(m.document, previous)
        m.redo()
        XCTAssertEqual(m.document, night)
    }

    func testEditingMonitorNeverCompletesAnUnfinishedCable() throws {
        let model = try fixture()
        let original = model.document
        let id = original.field.inputs[0].id
        model.beginConnection(model.field.sources[0].id)
        model.editOutput(id, page: .signal)
        XCTAssertNil(model.pendingSource)
        XCTAssertEqual(model.editor, .output(id))
        XCTAssertEqual(model.outputPage, .signal)
        XCTAssertEqual(model.selectedOutput?.id, id)
        XCTAssertEqual(model.document, original)
        model.editor = nil
        XCTAssertEqual(model.outputPage, .mix)
    }

    func testMacPreferencesRoundTripSeparatelyFromTheDeskAndScenes() throws {
        let domain = "dev.centerfield.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = try fixture(preferences: defaults)
        let original = model.document
        var notifications = 0
        model.statusVisibilityChanged = { notifications += 1 }
        XCTAssertEqual(model.preferences, DeskPreferences())
        model.preferences = .init(showStatusItem: false, keepPlaying: false, quickAdd: false, animatedCables: false,
                                  showGrid: false, step: .fine)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(model.document, original)
        model.saveScene(named: "For sharing")
        let next = try fixture(preferences: defaults)
        XCTAssertEqual(next.preferences, model.preferences)
        next.preferences = DeskPreferences()
        XCTAssertEqual(try fixture(preferences: defaults).preferences, DeskPreferences())
        XCTAssertEqual(model.field, original.field)
        XCTAssertTrue(model.preferences.keepPlaying == false)
    }

    func testArrowKeysUseKeyboardStepAndRespectBothStops() throws {
        let model = try fixture()
        model.select(model.field.paths.first.map { .path($0.id) })
        let id = try XCTUnwrap(model.selectedPath?.id)
        model.preferences.step = .fine
        XCTAssertTrue(model.handle(key: 126, characters: nil, reverse: false))
        XCTAssertEqual(model.selectedPath?.gainDB, 0.5)
        model.preferences.step = .coarse
        XCTAssertTrue(model.handle(key: 125, characters: nil, reverse: false))
        XCTAssertEqual(model.selectedPath?.gainDB, -1.5)
        model.changePath(id) { $0.gainDB = -59.5 }
        model.adjustSelectedPath(-1)
        XCTAssertEqual(model.selectedPath?.gainDB, -60)
        model.changePath(id) { $0.gainDB = 11 }
        model.adjustSelectedPath(1)
        XCTAssertEqual(model.selectedPath?.gainDB, 12)
    }

    func testSelectingHeadphonesPreservesThePatchAndCueLevel() throws {
        let m = try fixture()
        let d = AudioDeviceSummary(id: 4, uid: "phones", name: "Studio", outputChannelCount: 2, speakerMap: .fallback(channelCount: 2), sampleRate: 48_000)
        let original = m.field
        m.beginConnection(m.field.sources[0].id)
        let before = m.selection
        let pending = m.pendingSource
        m.setHeadphones(d)
        let id = try XCTUnwrap(m.field.headphoneID)
        XCTAssertEqual(m.field.output(id)?.uid, "phones")
        XCTAssertEqual(m.field.paths, original.paths)
        XCTAssertEqual(m.pendingSource, pending)
        XCTAssertEqual(m.selection, before)
        m.setHeadphones(d)
        XCTAssertEqual(m.field.monitors.count, 2)
        m.setHeadphones(nil)
        XCTAssertNil(m.field.headphoneID)
        XCTAssertEqual(m.field.monitors.count, 2)
        XCTAssertEqual(m.field.cueGainDB, original.cueGainDB)
    }

    func testResetPathIsAnUndoableSingleEdit() throws {
        let m = try fixture()
        m.select(m.field.paths.first.map { .path($0.id) })
        let path = try XCTUnwrap(m.selectedPath)
        m.changePath(path.id) { $0.gainDB = -15; $0.muted = true; $0.mapping = []; $0.highPassHz = 160 }
        let before = m.selectedPath
        m.resetPath(path.id)
        XCTAssertEqual(m.selectedPath, path)
        m.undo()
        XCTAssertEqual(m.selectedPath, before)
    }
}
