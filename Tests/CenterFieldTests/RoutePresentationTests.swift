import CenterFieldCore
import XCTest
@testable import CenterField

@MainActor
final class RoutePresentationTests: XCTestCase {
    private func makeModel(configuration: PersistedConfiguration = .init()) throws -> CenterFieldViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConfigurationStore(url: directory.appendingPathComponent("configuration.json"))
        XCTAssertTrue(store.save(configuration))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return CenterFieldViewModel(store: store, observeLifecycle: false)
    }

    func testMissingSavedAppsStayAppScoped() async throws {
        let model = try makeModel(configuration: .init(captureUsesSystemMix: false, captureBundleIDs: ["test.player"]))
        XCTAssertTrue(model.selectedProcessIDs.isEmpty)
        XCTAssertFalse(model.captureUsesSystemMix)
        XCTAssertEqual(model.captureName, "Saved apps unavailable")
        await model.startRoute()
        XCTAssertNil(model.activeRoute)
        XCTAssertEqual(model.status, "Open a saved source app or choose another source.")
    }

    func testExplicitSystemMixWorksWhenNoAppIDsAreResolved() throws {
        let model = try makeModel(configuration: .init(captureUsesSystemMix: false, captureBundleIDs: ["test.player"]))
        model.selectSystemMix()
        XCTAssertTrue(model.captureUsesSystemMix)
        XCTAssertFalse(model.captureSelectionUnavailable)
        XCTAssertEqual(model.captureName, "System mix")
    }

    func testCaptureSummaryUsesAppNames() throws {
        let model = try makeModel()
        model.processes = [.init(id: 42, pid: 100, name: "Music", bundleID: "test.music", isRunningOutput: true)]
        model.selectedProcessIDs = [42]
        XCTAssertEqual(model.captureName, "Music")
        XCTAssertFalse(model.captureUsesSystemMix)
        XCTAssertFalse(model.captureSelectionUnavailable)
    }

    func testMissingOutputIsExplicitAndDoesNotStart() async throws {
        let model = try makeModel(configuration: .init(preferredOutputDeviceUID: "disconnected.output"))
        XCTAssertEqual(model.outputName, "Output unavailable")
        await model.startRoute()
        XCTAssertNil(model.activeRoute)
        XCTAssertEqual(model.status, "Connect your output device or choose another output.")
    }

    func testEmptyRoutesStillDescribeDialogueAndLimiter() throws {
        let model = try makeModel()
        model.settings.channelControls = ChannelControlSet(channelCount: 6)
        XCTAssertTrue(model.settings.channelSends.sends.isEmpty)
        XCTAssertTrue(model.processingSummary.contains("Dialogue to center"))
        XCTAssertTrue(model.processingSummary.contains("Center bass filter 120 Hz"))
        XCTAssertTrue(model.processingSummary.contains("Limiter on"))
    }

    func testDisabledRoutesAreNotCountedAsActive() throws {
        let model = try makeModel()
        model.settings.channelSends = .init(sends: [
            ChannelSend(sourceChannel: 0, destinationChannel: 1, gainDecibels: -10, isEnabled: false)
        ])
        XCTAssertTrue(model.processingSummary.contains("0 added routes"))
        model.settings.channelSends.sends[0].isEnabled = true
        XCTAssertTrue(model.processingSummary.contains("1 added route"))
    }

    func testGroupedRouteUsesRolesAndPreservesPreviousSettings() throws {
        let model = try makeModel()
        model.settings.channelControls = ChannelControlSet(channelCount: 6)
        let existing = ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -9, highPassHz: 140)
        model.settings.channelSends = ChannelSendSet(sends: [existing])
        let suggestion = try XCTUnwrap(model.groupRouteSuggestions.first { $0.id == "front-surround" })
        model.addGroupRoute(suggestion)
        XCTAssertEqual(model.settings.channelSends.sends.count, 2)
        XCTAssertEqual(model.settings.channelSends.sends[0], existing)
        XCTAssertEqual(model.settings.channelSends.sends[1].sourceChannel, 1)
        XCTAssertEqual(model.settings.channelSends.sends[1].destinationChannel, 5)
        XCTAssertEqual(model.settings.channelSends.sends[1].highPassHz, 100)
        model.addGroupRoute(suggestion)
        XCTAssertEqual(model.settings.channelSends.sends.count, 2)
    }

    func testStereoDeviceHasNoSurroundGroupSuggestion() throws {
        let model = try makeModel()
        model.settings.channelControls = ChannelControlSet(channelCount: 2)
        XCTAssertTrue(model.groupRouteSuggestions.isEmpty)
    }
}
