import XCTest
@testable import CenterFieldCore

final class ContinuityTests: XCTestCase {
    private func monitor(_ id: UInt32, _ latency: Double?, map: SpeakerChannelMap = .fallback(channelCount: 2),
                         labelled: Bool = true, transport: AudioTransport = .usb) -> AudioDeviceSummary {
        .init(id: id, uid: "device-\(id)", name: "Speaker \(id)", outputChannelCount: map.channelCount,
              speakerMap: map, sampleRate: 48000, transport: transport, latencyMS: latency, labelled: labelled)
    }

    func testNeverPermuteANumberedAVROrInventMissingStereoLabels() {
        let initial = monitor(10, 25, map: .fallback(channelCount: 6), labelled: false)
        let labelled = monitor(10, 25, map: .init(center: 2, lfe: 3))
        let receiver = Destination(initial)
        var saved = Field(outputs: [receiver])
        saved.outputs[0].setTiming(.init(delayMS: 8), at: 2)
        let current = Inventory(outputs: [labelled])
        XCTAssertEqual(current.unavailable(saved), [receiver.id])
        XCTAssertEqual(current.resolvingMonitors(in: saved), saved)
        saved.confirmChannels(receiver.id, on: labelled)
        XCTAssertTrue(current.unavailable(saved).isEmpty)
        XCTAssertEqual(saved.outputs[0].timing(2).delayMS, 8)
        var pair = SpeakerChannelMap.unassigned(2)
        pair.left = 1
        pair.right = 0
        let reverse = Destination(monitor(1, 12, map: pair))
        let previous = Field(outputs: [reverse])
        let missing = Inventory(outputs: [monitor(1, 12, labelled: false)])
        XCTAssertEqual(missing.unavailable(previous), [reverse.id])
        XCTAssertEqual(missing.resolvingMonitors(in: previous), previous)
    }

    func testInputAmbiguityAndMissingLabelsFailClosed() throws {
        let line = FieldSource(name: "Line", kind: .input("interface"))
        let input = InputDevice(id: 1, name: "Line", uid: "interface", channels: 2, rate: 48000)
        let other = InputDevice(id: 2, name: "Other", uid: "interface", channels: 4, rate: 48000)
        let ambiguous = Inventory(inputs: [input, other])
        let clean = Field(sources: [line])
        XCTAssertEqual(ambiguous.unavailable(clean), [line.id])
        XCTAssertEqual(ambiguous.resolvingMonitors(in: clean), clean)
        var reverse = input
        var pair = SpeakerChannelMap.unassigned(2)
        pair.left = 1
        pair.right = 0
        reverse.speakerMap = pair
        let reversed = Inventory(inputs: [reverse])
        let numbered = Inventory(inputs: [input])
        let saved = numbered.resolvingMonitors(in: clean)
        let labelled = reversed.resolvingMonitors(in: clean)
        XCTAssertTrue(numbered.unavailable(saved).isEmpty)
        XCTAssertEqual(reversed.unavailable(saved), [line.id])
        XCTAssertEqual(numbered.unavailable(labelled), [line.id])
        XCTAssertEqual(numbered.resolvingMonitors(in: labelled), labelled)
    }

    func testDeviceTimingFollowsLatencyOnlyWhenAllMembersAgree() throws {
        let fast = monitor(1, 4.5)
        let slow = monitor(2, 1250, transport: .airPlay)
        let a = Destination(fast), b = Destination(slow)
        let music = FieldSource(name: "Music", kind: .system)
        let group = ListeningRoom(layout: .everywhere, source: music.id, speakers: [
            .init(.left, a.id, 0), .init(.right, a.id, 1),
            .init(.left, b.id, 0), .init(.right, b.id, 1)
        ])
        var mix = try group.applying(to: Field(sources: [music], outputs: [a, b]))
        mix.outputs[0].setTiming(.init(trimDB: -2.5), at: 1)
        let before = Inventory(outputs: [fast, slow])
        let saved = try TimingPlan.estimated(for: group, in: mix, inventory: before).applying(to: mix)
        XCTAssertEqual(saved.outputs[0].timing(1).delayMS, 1245.5)
        let now = Inventory(outputs: [monitor(2, 1960, transport: .airPlay), monitor(1, 5)])
        let refreshed = now.resolvingMonitors(in: saved)
        XCTAssertEqual(refreshed.outputs[0].timing(1).delayMS, 1955)
        XCTAssertEqual(refreshed.outputs[0].timing(1).trimDB, -2.5)
        XCTAssertEqual(refreshed.outputs[1].timing(1).delayMS, 0)
        XCTAssertEqual(now.resolvingMonitors(in: refreshed), refreshed)
        XCTAssertEqual(before.resolvingMonitors(in: refreshed), saved)
        for devices in [[monitor(1, 8)], [monitor(1, 8), monitor(2, 2, transport: .airPlay)], [monitor(1, nil), slow]] {
            XCTAssertEqual(Inventory(outputs: devices).resolvingMonitors(in: saved), saved)
        }
        for basis in [SpeakerTiming.Basis.manual, .microphone] {
            var mixed = saved
            mixed.outputs[1].setTiming(.init(delayMS: 1.5, basis: basis), at: 0)
            XCTAssertEqual(now.resolvingMonitors(in: mixed), mixed)
        }
    }
}
