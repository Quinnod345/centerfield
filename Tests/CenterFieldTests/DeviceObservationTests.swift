import CenterFieldCore
import CoreAudio
import XCTest
@testable import CenterField

final class DeviceObservationTests: XCTestCase {
    func testWatchIdentityLabelsBufferAndSpeedOnBothDirections() {
        let receiver = AudioDeviceSummary(id: 211, uid: "avr", name: "Receiver", outputChannelCount: 6,
                                          speakerMap: .fallback(channelCount: 6), sampleRate: 48000)
        let mic = InputDevice(id: 211, name: "Line", uid: "avr", channels: 6, rate: 48000)
        let events = DeviceObservation.properties(Inventory(outputs: [receiver], inputs: [mic]))
        for selector in [kAudioDevicePropertyPreferredChannelLayout, kAudioDevicePropertyDataSource, kAudioDevicePropertyLatency] {
            for scope in [kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput] {
                XCTAssertTrue(events.contains(.init(id: receiver.id, selector: selector, scope: scope)))
            }
        }
        for global in [kAudioDevicePropertyBufferFrameSize, kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyDeviceIsAlive] {
            XCTAssertTrue(events.contains(.init(id: receiver.id, selector: global, scope: kAudioObjectPropertyScopeGlobal)))
        }
    }

    func testRealHALObserversAreIdempotentAndTearDown() throws {
        let inventory = try Inventory.read()
        let queue = DispatchQueue(label: "dev.centerfield.test.observe")
        queue.sync {
            let observer = DeviceObservation(queue: queue) {}
            let system = DeviceObservation.Property(id: AudioObjectID(kAudioObjectSystemObject),
                                                    selector: kAudioHardwarePropertyDevices,
                                                    scope: kAudioObjectPropertyScopeGlobal)
            for _ in 0..<3 {
                observer.update(inventory)
                let installed = observer.installed
                XCTAssertTrue(installed.contains(system))
                XCTAssertTrue(installed.isSubset(of: DeviceObservation.properties(inventory)))
                observer.update(inventory)
                XCTAssertEqual(observer.installed, installed)
                observer.update(Inventory())
                XCTAssertTrue(observer.installed.contains(system))
                XCTAssertTrue(observer.installed.allSatisfy { $0.id == system.id })
                observer.stop()
                XCTAssertTrue(observer.installed.isEmpty)
            }
        }
        XCTAssertEqual(try Inventory.read().defaultID, inventory.defaultID)
    }
}
