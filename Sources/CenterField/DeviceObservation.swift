import CenterFieldCore
import CoreAudio
import Foundation

/// Owned by AudioRack's control queue. Listen only for changes that can affect
/// identity, channel order or timing. Meter and volume events stay off this path.
final class DeviceObservation {
    struct Property: Hashable {
        let id: AudioObjectID
        let selector: AudioObjectPropertySelector
        let scope: AudioObjectPropertyScope

        var address: AudioObjectPropertyAddress {
            .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        }
    }

    private let queue: DispatchQueue
    private let listener: AudioObjectPropertyListenerBlock
    private(set) var installed = Set<Property>()
    private var desired = Set<Property>()

    init(queue: DispatchQueue, changed: @escaping @Sendable () -> Void) {
        self.queue = queue
        listener = { _, _ in changed() }
    }

    deinit { stop() }

    static func properties(_ inventory: Inventory) -> Set<Property> {
        var result = Set<Property>()
        func add(_ id: AudioObjectID, _ selectors: [AudioObjectPropertySelector],
                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
            for selector in selectors { result.insert(.init(id: id, selector: selector, scope: scope)) }
        }
        add(AudioObjectID(kAudioObjectSystemObject), [
            kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyBoxList, kAudioHardwarePropertyTransportManagerList
        ])
        let inputs = Set(inventory.inputs.map(\.id)), outputs = Set(inventory.outputs.map(\.id))
        for id in inputs.union(outputs) {
            add(id, [kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyName,
                     kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyBufferFrameSize])
            let streamProperties = [kAudioDevicePropertyDataSource, kAudioDevicePropertyStreamConfiguration,
                                    kAudioDevicePropertyPreferredChannelLayout, kAudioDevicePropertyPreferredChannelsForStereo,
                                    kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset]
            if inputs.contains(id) { add(id, streamProperties, scope: kAudioObjectPropertyScopeInput) }
            if outputs.contains(id) { add(id, streamProperties, scope: kAudioObjectPropertyScopeOutput) }
        }
        return result
    }

    func update(_ inventory: Inventory) {
        let next = Self.properties(inventory)
        guard desired != next else { return }
        desired = next
        for item in installed.subtracting(next) { remove(item) }
        for item in next.subtracting(installed) {
            var address = item.address
            if AudioObjectHasProperty(item.id, &address),
               AudioObjectAddPropertyListenerBlock(item.id, &address, queue, listener) == noErr {
                installed.insert(item)
            }
        }
    }

    private func remove(_ item: Property) {
        var address = item.address
        AudioObjectRemovePropertyListenerBlock(item.id, &address, queue, listener)
        installed.remove(item)
    }

    func stop() {
        for item in installed { remove(item) }
        desired.removeAll()
    }
}
