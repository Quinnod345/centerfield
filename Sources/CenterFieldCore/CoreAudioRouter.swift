import AppKit
import AudioToolbox
import CoreAudio
import Foundation

public struct AudioProcessSummary: Identifiable, Hashable, Sendable {
    public let id: AudioObjectID
    public let pid: pid_t
    public let name: String
    public let bundleID: String?
    public let isRunningOutput: Bool

    public init(
        id: AudioObjectID,
        pid: pid_t,
        name: String,
        bundleID: String?,
        isRunningOutput: Bool
    ) {
        self.id = id
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
        self.isRunningOutput = isRunningOutput
    }
}

public struct AudioDeviceSummary: Identifiable, Hashable, Sendable {
    public let id: AudioObjectID
    public let uid: String
    public let name: String
    public let outputChannelCount: Int
    public let speakerMap: SpeakerChannelMap
    public let sampleRate: Double?
    public let hardwareUID: String
    public let transport: AudioTransport
    public let latencyMS: Double?
    public let labelled: Bool
    public let bufferFrames: Int?
    public let safetyFrames: Int

    public init(id: AudioObjectID, uid: String, name: String, outputChannelCount: Int,
                speakerMap: SpeakerChannelMap, sampleRate: Double?, transport: AudioTransport = .other,
                latencyMS: Double? = nil, labelled: Bool = true, bufferFrames: Int? = nil, safetyFrames: Int = 0,
                dataSource: UInt32? = nil) {
        self.id = id
        hardwareUID = uid
        self.uid = transport == .airPlay ? AirPlay.routeUID(hardwareUID: uid, name: name, object: id, source: dataSource) : uid
        self.name = name
        self.outputChannelCount = outputChannelCount
        self.speakerMap = speakerMap
        self.sampleRate = sampleRate
        self.transport = transport
        self.latencyMS = latencyMS
        self.labelled = labelled
        self.bufferFrames = bufferFrames
        self.safetyFrames = safetyFrames
    }

    public var isAirPlay: Bool { transport == .airPlay }

    public func isCurrent(in devices: [AudioDeviceSummary]) -> Bool {
        let matches = devices.filter { $0.uid == uid }
        guard matches.count == 1, let live = matches.first else { return false }
        return live.id == id && live.transport == transport && live.outputChannelCount == outputChannelCount &&
            live.speakerMap == speakerMap && live.labelled == labelled && live.sampleRate == sampleRate
    }

    public var hasHardwareCenterChannel: Bool {
        speakerMap.hasHardwareCenterChannel
    }
}

public enum CoreAudioRouterError: Error, LocalizedError {
    case unsupportedOS

    public var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            "This build needs macOS 15 or newer for the public Swift CoreAudio hardware wrappers."
        }
    }
}

public final class CoreAudioRouter {
    public init() {}

    public func listAudioProcesses() throws -> [AudioProcessSummary] {
        guard #available(macOS 15.0, *) else {
            throw CoreAudioRouterError.unsupportedOS
        }

        return try AudioHardwareSystem.shared.processes.compactMap { process in
            let pid = (try? process.pid) ?? 0
            let app = NSRunningApplication(processIdentifier: pid)
            let bundleID = (try? process.bundleID) ?? app?.bundleIdentifier
            let objectName = try? process.name
            let name = app?.localizedName
                ?? objectName
                ?? bundleID
                ?? "PID \(pid)"
            let isRunningOutput = (try? process.isRunningOutput) ?? false

            return AudioProcessSummary(
                id: process.id,
                pid: pid,
                name: name,
                bundleID: bundleID,
                isRunningOutput: isRunningOutput
            )
        }
        .sorted { lhs, rhs in
            if lhs.isRunningOutput != rhs.isRunningOutput {
                return lhs.isRunningOutput && !rhs.isRunningOutput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func listOutputDevices() throws -> [AudioDeviceSummary] {
        guard #available(macOS 15.0, *) else {
            throw CoreAudioRouterError.unsupportedOS
        }

        return try AudioHardwareSystem.shared.devices.compactMap { device in
            guard let uid = try? device.uid, !uid.isEmpty,
                  (try? device.isAlive) != false else { return nil }
            let transport = uid.hasPrefix("dev.centerfield.airplay.") ? AudioTransport.airPlay :
                AudioTransport((try? device.transportType) ?? 0)
            guard Self.canRoute(transport, isDefaultCandidate: (try? device.canBeDefaultOutputDevice) == true,
                                hidden: (try? device.isHidden) == true) else { return nil }
            let displayName = (try? device.name) ?? uid
            let source = transport == .airPlay ? AirPlay.words(device.id, kAudioDevicePropertyDataSource,
                                                               scope: kAudioObjectPropertyScopeOutput).first : nil
            let name = transport == .airPlay ? AirPlay.receiverName(device.id, source: source, fallback: displayName) : displayName
            let channelCount = (try? device.outputStreamConfiguration.reduce(0) { total, buffer in
                total + Int(buffer.mNumberChannels)
            }) ?? 0
            guard (1...32).contains(channelCount) else { return nil }
            let layout = HardwareLayout.read(device.id, count: channelCount)
            let sampleRate = try? device.nominalSampleRate
            let latency = Self.latency(device, rate: sampleRate)
            return AudioDeviceSummary(id: device.id, uid: uid, name: name, outputChannelCount: channelCount,
                                      speakerMap: layout ?? .fallback(channelCount: channelCount),
                                      sampleRate: sampleRate, transport: transport, latencyMS: latency,
                                      labelled: layout?.isComplete == true,
                                      bufferFrames: try? device.bufferFrameSize, safetyFrames: (try? device.outputSafetyOffset) ?? 0,
                                      dataSource: source)
        }
        .sorted { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func defaultOutputDeviceID() throws -> AudioObjectID? {
        guard #available(macOS 15.0, *) else {
            throw CoreAudioRouterError.unsupportedOS
        }

        return try AudioHardwareSystem.shared.defaultOutputDevice?.id
    }

    static func canRoute(_ transport: AudioTransport, isDefaultCandidate: Bool, hidden: Bool) -> Bool {
        if transport == .airPlay { return true }
        return !hidden && (isDefaultCandidate || transport == .hdmi || transport == .usb)
    }

    private static func latency(_ device: AudioHardwareDevice, rate: Double?) -> Double? {
        guard let rate, rate.isFinite, rate > 0, let base = try? device.outputLatency else { return nil }
        let safety = (try? device.outputSafetyOffset) ?? 0
        let buffer = (try? device.bufferFrameSize) ?? 0
        let streams = (try? device.streams) ?? []
        let stream = streams.compactMap { s -> Int? in
            guard (try? s.direction) == .output else { return nil }
            return try? s.latency
        }.max() ?? 0
        return Double(base + safety + buffer + stream) * 1000 / rate
    }
}
