import CenterFieldCore
import XCTest

final class ChannelAutoMappingTests: XCTestCase {
    private func pair(_ source: Int, _ destination: Int) -> ChannelConnection {
        ChannelConnection(sourceChannel: source, destinationChannel: destination)
    }

    // Expected connections cover the channel-group mapping contract,
    // including the original duplicate and physical-number lookup behavior.
    func testEmptySideMakesNoConnections() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [], destinationChannels: [0, 1]), [])
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [0, 1], destinationChannels: []), [])
    }

    func testRawMonoToMonoPreservesDuplicate() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [3], destinationChannels: [4]), [pair(3, 4), pair(3, 4)])
    }

    func testMonoUsesOnlyFirstTwoDestinations() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [3], destinationChannels: [0, 1, 4, 5]), [pair(3, 0), pair(3, 1)])
    }

    func testStereoMergesIntoOneDestination() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [0, 1], destinationChannels: [3]), [pair(0, 3), pair(1, 3)])
    }

    func testPairMapsByPositionWithNonstandardPhysicalChannels() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [0, 1], destinationChannels: [4, 5]), [pair(0, 4), pair(1, 5)])
    }

    func testMultichannelUsesPhysicalNumberInsteadOfZipOrder() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [10, 11, 12], destinationChannels: [4, 0, 2]), [pair(10, 0), pair(12, 2)])
    }

    func testExtraSourcesAreIgnoredForStereoDestination() {
        XCTAssertEqual(ChannelAutoMapping.sourceMappings(sourceChannels: [0, 1, 2, 3], destinationChannels: [4, 5]), [pair(0, 4), pair(1, 5)])
    }

    func testIntegrationDeduplicatesAndSkipsDryIdentity() throws {
        let raw = ChannelAutoMapping.sourceMappings(sourceChannels: [3], destinationChannels: [4])
        let result = try ChannelSendSet().adding(connections: raw + [pair(0, 0)], channelCount: 6)
        XCTAssertEqual(result.sends.count, 1)
        XCTAssertEqual(result.sends.first?.sourceChannel, 3)
        XCTAssertEqual(result.sends.first?.destinationChannel, 4)
    }

    func testExistingRouteKeepsItsIdentityAndSettings() throws {
        let existing = ChannelSend(sourceChannel: 0, destinationChannel: 4, gainDecibels: -7, isEnabled: false, highPassHz: 150)
        let original = ChannelSendSet(sends: [existing])
        let result = try original.adding(connections: [pair(0, 4), pair(1, 5)], channelCount: 6, highPassHz: 100)
        XCTAssertEqual(result.sends[0], existing)
        XCTAssertEqual(result.sends[1].highPassHz, 100)
        XCTAssertEqual(try result.adding(connections: [pair(0, 4), pair(1, 5)], channelCount: 6), result)
    }

    func testCapacityFailureLeavesWholeGroupUnapplied() {
        let pairs = (0..<8).flatMap { source in (0..<8).filter { $0 != source }.map { pair(source, $0) } }
        let original = ChannelSendSet(sends: pairs.prefix(47).map { ChannelSend(sourceChannel: $0.sourceChannel, destinationChannel: $0.destinationChannel) })
        XCTAssertThrowsError(try original.adding(connections: [pairs[47], pairs[48]], channelCount: 8)) { error in
            guard case ChannelRoutingError.capacityExceeded = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(original.sends.count, 47)
    }

    func testInvalidChannelRejectsWholePlan() {
        XCTAssertThrowsError(try ChannelSendSet().adding(connections: [pair(0, 4), pair(1, 6)], channelCount: 6))
    }

    func testStereoPlanDrivesActualMixerSends() throws {
        let sends = try ChannelSendSet().adding(
            connections: ChannelAutoMapping.sourceMappings(sourceChannels: [0, 1], destinationChannels: [4, 5]),
            channelCount: 6,
            gainDecibels: -6
        )
        let settings = CenterMixSettings(centerSend: 0, stereoCenterFocus: 0, hardLimit: false, channelSends: sends)
        let output = CenterMixer.processPlanar(inputChannels: [[1], [0.5], [0], [0], [0], [0]], outputChannelCount: 6, settings: settings)
        XCTAssertEqual(output[0][0], 1, accuracy: 0.00001)
        XCTAssertEqual(output[1][0], 0.5, accuracy: 0.00001)
        XCTAssertEqual(output[4][0], 0.5011872, accuracy: 0.00001)
        XCTAssertEqual(output[5][0], 0.2505936, accuracy: 0.00001)
        let restored = try JSONDecoder().decode(ChannelSendSet.self, from: JSONEncoder().encode(sends))
        XCTAssertEqual(restored, sends)
    }
}
