import CoreAudio
import CryptoKit
import Foundation

public enum AudioTransport: String, Hashable, Codable, Sendable {
    case airPlay, hdmi, bluetooth, speakers, usb, virtual, other

    init(_ code: UInt32) {
        switch code {
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: self = .hdmi
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeBuiltIn: self = .speakers
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: self = .virtual
        default: self = .other
        }
    }

    public var label: String {
        switch self {
        case .airPlay: "AirPlay"
        case .hdmi: "Display audio"
        case .bluetooth: "Bluetooth"
        case .speakers: "Built-in"
        case .usb: "USB"
        case .virtual: "Virtual"
        case .other: "Monitor"
        }
    }
}

/// The HAL can publish a routable device, a box awaiting acquisition, or a
/// transport endpoint. Discovery is read-only. A click is required to connect.
public struct AirPlayReceiver: Identifiable, Equatable, Sendable {
    enum Address: Equatable, Sendable {
        case box(AudioObjectID)
        case endpoint(manager: AudioObjectID, object: AudioObjectID, channels: Int)
    }
    public let id: String
    public let name: String
    public let needsPairing: Bool
    let address: Address
}

public enum AirPlay {
    private static let privatePrefix = "dev.centerfield.airplay."
    private static let session = UUID().uuidString

    static func key(for string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // Some devices reuse one HAL UID for different rooms. A change of the
    // receiver must disconnect the old route, even if the object ID survives.
    static func routeUID(hardwareUID: String, name: String, object: AudioObjectID, source: UInt32?) -> String {
        if hardwareUID.hasPrefix(privatePrefix) { return hardwareUID }
        var evidence = hardwareUID + "\u{0}" + name
        if let source, source != 0 {
            evidence += "\u{0}source-\(source)"
        } else if let route = systemRoute(hardwareUID) {
            // Newer systems publish one AirPlay output, for the receiver chosen
            // in Control Center, and give it a new UID on every connection. It
            // names no receiver, so it is saved as this Mac's AirPlay output.
            evidence = route + "\u{0}system-route"
        } else if ["", "airplay", "airplay output", "airplay audio", "airplay device", hardwareUID.lowercased()]
            .contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            // A generic output with no receiver identifier is safe only for
            // this open app and device. Never revive it in a different room.
            evidence += "\u{0}session-\(session)-\(object)"
        }
        return "airplay:" + key(for: evidence)
    }

    /// The part of a system AirPlay route's UID that stays the same between
    /// connections: "<sender UUID>-<connection number>-Audio" gives the UUID.
    static func systemRoute(_ hardwareUID: String) -> String? {
        let parts = hardwareUID.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 7, parts[6] == "Audio", !parts[5].isEmpty, parts[5].allSatisfy(\.isNumber),
              let sender = UUID(uuidString: parts[0 ..< 5].joined(separator: "-")) else { return nil }
        return sender.uuidString
    }

    static func receiverName(_ id: AudioObjectID, source sourceID: UInt32?, fallback: String) -> String {
        let scope = kAudioObjectPropertyScopeOutput
        guard var source = sourceID else { return fallback }
        var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDataSourceNameForIDCFString,
                                                  mScope: scope, mElement: 0)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &source) { input in
            withUnsafeMutablePointer(to: &value) { output in
                var data = AudioValueTranslation(mInputData: input, mInputDataSize: 4, mOutputData: output,
                                                 mOutputDataSize: UInt32(MemoryLayout.size(ofValue: output)))
                var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                return AudioObjectGetPropertyData(id, &property, 0, nil, &size, &data)
            }
        }
        guard status == noErr, let name = value?.takeRetainedValue() as String?, !name.isEmpty,
              name.caseInsensitiveCompare("AirPlay") != .orderedSame else { return fallback }
        return name
    }

    static func words(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(id, &address),
              AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size > 0, size % 4 == 0, size <= 65_536 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size) / 4)
        let status = values.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(values.prefix(Int(size) / 4)) : []
    }

    public static func discover() -> [AirPlayReceiver] {
        let hardware = AudioHardwareSystem.shared
        var receivers = [AirPlayReceiver]()
        for box in (try? hardware.boxes) ?? [] {
            guard (try? box.transportType) == kAudioDeviceTransportTypeAirPlay,
                  (try? box.hasAudio) == true, (try? box.enabled) == false,
                  let uid = try? box.uid, let name = try? box.name else { continue }
            receivers.append(.init(id: uid, name: name, needsPairing: (try? box.isProtected) ?? false,
                                   address: .box(box.id)))
        }
        for manager in words(hardware.id, kAudioHardwarePropertyTransportManagerList) {
            guard words(manager, kAudioTransportManagerPropertyTransportType).first == kAudioDeviceTransportTypeAirPlay else { continue }
            for id in words(manager, kAudioTransportManagerPropertyEndPointList) {
                let endpoint = AudioHardwareDevice(id: id)
                guard let uid = try? endpoint.uid, let name = try? endpoint.name,
                      !receivers.contains(where: { $0.id == uid }),
                      let channels = try? endpoint.outputStreamConfiguration.reduce(0, { $0 + Int($1.mNumberChannels) }),
                      (1...32).contains(channels) else { continue }
                receivers.append(.init(id: uid, name: name, needsPairing: false,
                                       address: .endpoint(manager: manager, object: id, channels: channels)))
            }
        }
        return receivers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Ask macOS for a driver. Only a subsequent, live output with that driver's
    /// identity may be added. We never move the default device to initiate this.
    public static func request(_ receiver: AirPlayReceiver) throws -> [AudioObjectID] {
        guard !receiver.needsPairing, discover().contains(receiver) else {
            throw FieldError("Choose \(receiver.name) in Control Center → Sound, then select the connected output here.")
        }
        switch receiver.address {
        case .box(let id):
            let box = AudioHardwareBox(id: id)
            try box.enable()
            return (try? box.devices.map(\.id)) ?? []
        case .endpoint(let manager, _, let channels):
            let uid = privatePrefix + key(for: receiver.id)
            if let match = try AudioHardwareSystem.shared.devices.first(where: { (try? $0.uid) == uid }) {
                return [match.id]
            }
            // A private endpoint device dies with the process. Its UID is
            // derived from the receiver, so reconnecting reuses the saved mix.
            let endpoint: [String: Any] = [kAudioEndPointUIDKey: receiver.id, kAudioEndPointNameKey: receiver.name,
                                          kAudioEndPointOutputChannelsKey: channels, kAudioEndPointInputChannelsKey: 0]
            let spec: [String: Any] = [kAudioEndPointDeviceUIDKey: uid, kAudioEndPointDeviceNameKey: receiver.name,
                                      kAudioEndPointDeviceEndPointListKey: [endpoint],
                                      kAudioEndPointDeviceMainEndPointKey: receiver.id, kAudioEndPointDeviceIsPrivateKey: 1]
            var description = spec as CFDictionary
            var address = AudioObjectPropertyAddress(mSelector: kAudioTransportManagerCreateEndPointDevice,
                                                     mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            var size: UInt32 = 4, result: AudioObjectID = 0
            let status = withUnsafePointer(to: &description) {
                AudioObjectGetPropertyData(manager, &address, UInt32(MemoryLayout<CFDictionary>.size), $0, &size, &result)
            }
            guard status == noErr, result != 0 else {
                throw FieldError("macOS couldn’t connect \(receiver.name). Choose it in Control Center → Sound first.")
            }
            return [result]
        }
    }
}
