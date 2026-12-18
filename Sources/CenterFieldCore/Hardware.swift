import CoreAudio
import CenterFieldDSP
import Foundation

public struct InputDevice: Hashable, Identifiable, Sendable {
    public let id: AudioObjectID
    public let name: String
    public let uid: String
    public let channels: Int
    public let rate: Double
    public let packet: Int
    public let safety: Int
    public var speakerMap: SpeakerChannelMap? = nil

    public init(id: AudioObjectID, name: String, uid: String, channels: Int, rate: Double,
                speakerMap: SpeakerChannelMap? = nil, packet: Int = 1024, safety: Int = 0) {
        self.id = id
        self.name = name
        self.uid = uid
        self.channels = channels
        self.rate = rate
        self.packet = packet
        self.safety = safety
        self.speakerMap = speakerMap
    }
}

public struct Inventory: Sendable {
    public var outputs: [AudioDeviceSummary]
    public var inputs: [InputDevice]
    public var processes: [AudioProcessSummary]
    public var defaultID: UInt32?
    public var receivers: [AirPlayReceiver]
    public init(outputs: [AudioDeviceSummary] = [], inputs: [InputDevice] = [],
                processes: [AudioProcessSummary] = [], defaultID: UInt32? = nil, receivers: [AirPlayReceiver] = []) {
        self.receivers = receivers
        self.outputs = outputs; self.inputs = inputs; self.processes = processes; self.defaultID = defaultID
    }

    public static func read() throws -> Inventory {
        let router = CoreAudioRouter()
        let inputs = try AudioHardwareSystem.shared.devices.compactMap { d -> InputDevice? in
            guard let uid = try? d.uid, !uid.isEmpty, !uid.hasPrefix("dev.centerfield."), (try? d.isAlive) != false,
                  let name = try? d.name, let rate = try? d.nominalSampleRate,
                  let count = try? d.inputStreamConfiguration.reduce(0, { $0 + Int($1.mNumberChannels) }),
                  (1 ... Int(CFMaxChannels)).contains(count) else { return nil }
            return InputDevice(id: d.id, name: name, uid: uid, channels: count, rate: rate,
                               speakerMap: HardwareLayout.read(d.id, count: count, input: true),
                               packet: (try? d.bufferFrameSize) ?? 1024, safety: (try? d.inputSafetyOffset) ?? 0)
        }
        return try Inventory(outputs: router.listOutputDevices().filter { (1 ... Int(CFMaxChannels)).contains($0.outputChannelCount) },
                             inputs: inputs, processes: router.listAudioProcesses().filter { $0.pid != getpid() },
                             defaultID: router.defaultOutputDeviceID(), receivers: AirPlay.discover())
    }

    public func unavailable(_ field: Field) -> Set<UUID> {
        var missing = Set<UUID>()
        for s in field.sources {
            if !sourceMatches(s) { missing.insert(s.id) }
            if s.channels != 2, (s.kind == .system || s.isApp),
               !outputs.contains(where: { $0.id == defaultID && $0.outputChannelCount == s.channels }) {
                missing.insert(s.id)
            }
            switch s.kind {
            case .application(let id) where !processes.contains(where: { $0.bundleID == id }): missing.insert(s.id)
            default: break
            }
        }
        for out in field.monitors where device(for: out) == nil {
            missing.insert(out.id)
        }
        return missing
    }

    /// An app routed to a missing monitor still belongs to its own path.
    /// It must stay out of a system mix being published elsewhere.
    func applicationProcesses(in field: Field) -> [UUID: [AudioObjectID]] {
        var apps = [UUID: [AudioObjectID]]()
        for source in field.sources where field.paths.contains(where: { $0.from == source.id }) {
            guard case let .application(bundle) = source.kind else { continue }
            apps[source.id] = processes.filter { $0.bundleID == bundle }.map(\.id).sorted()
        }
        return apps
    }
}

func audioCheck(_ result: OSStatus, _ operation: String) throws {
    if result != noErr { throw FieldError("\(operation) failed (Core Audio \(result)).") }
}

/// Use the same amount of software buffering for every member, even when a
/// wireless device requests much larger packets than a USB audio interface.
struct RoomClockPolicy: Equatable {
    let buffer: Double

    static func rate(_ device: AudioDeviceSummary) -> Double {
        guard let rate = device.sampleRate, (8000...384000).contains(rate) else { return 48_000 }
        return rate
    }

    static func packet(_ device: AudioDeviceSummary) -> Double {
        Double(max(1, device.bufferFrames ?? 1024)) * 48_000 / rate(device)
    }

    init(_ members: [AudioDeviceSummary]) throws {
        let largest = members.map(Self.packet).max() ?? 0
        let guardFrames = max(1536, ceil(largest) + 768)
        guard guardFrames <= 12_000, members.allSatisfy({ ($0.bufferFrames ?? 1024) <= 8192 }) else {
            throw FieldError("A speaker’s buffer is too large to sync. Choose a smaller buffer or another output.")
        }
        buffer = guardFrames
    }

    func prepare(_ port: AudioPort, device: AudioDeviceSummary) throws {
        let lead = Self.packet(device) + Double(max(0, device.safetyFrames)) * 48_000 / Self.rate(device)
        guard cf_room_clock(port.raw, buffer, lead) else { throw FieldError("Couldn’t prepare the room clock.") }
    }
}

final class AudioPort {
    let raw: OpaquePointer
    private var driver: OpaquePointer?
    init(_ channels: Int, from: Double, to: Double, descriptor: Int32 = -1, create: Bool = true) throws {
        guard let p = cf_port(Int32(channels), from, to, descriptor, create) else {
            throw FieldError("Couldn’t allocate a \(channels)-channel audio buffer.")
        }
        raw = p
    }

    func start(_ id: AudioObjectID, input: Bool) throws {
        var code: Int32 = 0
        guard driver == nil else { throw FieldError("Audio port is already in use.") }
        let device = AudioHardwareDevice(id: id)
        let streams = try device.streams.filter { try $0.direction == (input ? .input : .output) }
        guard !streams.isEmpty else { throw FieldError("This device stopped reporting audio streams. Reconnect it.") }
        // AUHAL converts our floating-point output to the driver's virtual
        // format. Only the direct input IOProc reads the driver's bytes.
        for stream in streams where input {
            let f = try stream.virtualFormat
            guard f.mFormatID == kAudioFormatLinearPCM, f.mBitsPerChannel == 32,
                  f.mFormatFlags & kAudioFormatFlagIsFloat != 0 else {
                throw FieldError("This device needs 32-bit float PCM in Audio MIDI Setup.")
            }
        }
        driver = cf_driver(raw, id, input, &code)
        try audioCheck(code, input ? "Opening the audio input" : "Opening the monitor")
    }

    func stop() {
        if let driver { cf_driver_stop(driver); self.driver = nil }
    }

    deinit { stop(); cf_port_free(raw) }
}

final class AudioTap {
    let tap: AudioObjectID
    let device: AudioObjectID
    let uid: String
    init(_ description: CATapDescription, name: String, uid: String = "dev.centerfield.tap.\(UUID().uuidString)",
         published: Bool = false) throws {
        var tapID: AudioObjectID = 0
        description.name = published ? uid : name
        description.isPrivate = !published
        try audioCheck(AudioHardwareCreateProcessTap(description, &tapID), "Creating the audio tap for \(name)")
        var aggregate: AudioObjectID = 0
        do {
            let key = try AudioHardwareTap(id: tapID).uid
            var config: [String: Any] = [
                kAudioAggregateDeviceUIDKey: uid,
                kAudioAggregateDeviceNameKey: name,
                kAudioAggregateDeviceIsPrivateKey: !published,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: key, kAudioSubTapDriftCompensationKey: true]]
            ]
            if !published { config[kAudioAggregateDeviceTapAutoStartKey] = true }
            try audioCheck(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), "Opening \(name)")
            let hardware = AudioHardwareDevice(id: aggregate)
            for _ in 0 ..< 100 {
                if let buffers = try? hardware.inputStreamConfiguration, buffers.contains(where: { $0.mNumberChannels > 0 }),
                   let rate = try? hardware.nominalSampleRate, rate > 0 { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            guard try !hardware.inputStreamConfiguration.isEmpty else { throw FieldError("\(name) has no audio input.") }
        } catch {
            if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate) }
            AudioHardwareDestroyProcessTap(tapID)
            throw error
        }
        self.tap = tapID
        self.device = aggregate
        self.uid = uid
    }

    deinit {
        AudioHardwareDestroyAggregateDevice(device)
        AudioHardwareDestroyProcessTap(tap)
    }
}

/// The relay owns only its own process tap. Its muted output is the clock for
/// a public, input-only aggregate. It never changes system audio preferences.
public enum RelayService {
    public static func serve(name: String, uid: String, clockUID: String, parent: pid_t, token: UUID) throws {
        guard parent == getppid(), uid.hasPrefix("dev.centerfield.input.\(getuid())."),
              UUID(uuidString: String(uid.split(separator: ".").last ?? "")) != nil else {
            throw FieldError("Run this helper through CenterField.")
        }
        let system = AudioHardwareSystem.shared
        // HAL object IDs are local to the calling process. A second publisher
        // can see a different number for the same device as soon as the first
        // aggregate has been created. Only pass stable UIDs across processes.
        guard let output = try system.devices.first(where: { (try? $0.uid) == clockUID }) else {
            throw FieldError("The output clock for \(name) disconnected.")
        }
        // A newly spawned publisher can appear after the hardware inventory.
        // Never create a tap until the HAL has registered this exact process.
        guard let own = processID(for: getpid()) else {
            throw FieldError("Core Audio did not register the publisher for \(name).")
        }
        let port = try AudioPort(2, from: 48_000, to: output.nominalSampleRate, descriptor: STDIN_FILENO, create: false)
        do {
            let selfTap = CATapDescription(stereoMixdownOfProcesses: [own])
            selfTap.uuid = token
            selfTap.muteBehavior = .muted
            let bus = try AudioTap(selfTap, name: name, uid: uid, published: true)
            try withExtendedLifetime(bus) {
                try port.start(output.id, input: false)
                defer { port.stop() }
                if cf_ready(port.raw) < 0 { return }
                cf_set_ready(port.raw, 1)
                while parent == getppid(), cf_ready(port.raw) > 0 {
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        } catch {
            cf_set_ready(port.raw, -2)
            throw error
        }
    }

    static func processID(for pid: pid_t) -> AudioObjectID? {
        for _ in 0 ..< 100 {
            if let p = try? AudioHardwareSystem.shared.process(for: pid), (try? p.pid) == pid { return p.id }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return nil
    }
}

final class Relay {
    let process = Process()
    let port: AudioPort
    let objectID: AudioObjectID
    private var closed = false
    let uid: String
    private let token = UUID()
    init(_ destination: Destination, carrier: AudioObjectID, helper: URL) throws {
        uid = destination.uid
        let clockUID = try AudioHardwareDevice(id: carrier).uid
        var filename = Array((NSTemporaryDirectory() + "/CenterField.XXXXXXXX").utf8CString)
        let fd = mkstemp(&filename)
        guard fd >= 0 else { throw FieldError("Couldn’t open a shared audio buffer.") }
        unlink(&filename)
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        port = try AudioPort(2, from: 48_000, to: 48_000, descriptor: fd)
        process.executableURL = helper
        process.arguments = [destination.name, uid, clockUID, String(getpid()), token.uuidString]
        process.standardInput = file
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let until = Date().addingTimeInterval(6)
        while process.isRunning && cf_ready(port.raw) == 0 && Date() < until {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let state = cf_ready(port.raw)
        guard state > 0, process.isRunning, let publisher = RelayService.processID(for: process.processIdentifier) else {
            cf_set_ready(port.raw, -1)
            if process.isRunning && state == 0 { process.terminate() }
            process.waitUntilExit()
            Self.reclaim(uid: uid, token: token)
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw FieldError(message.isEmpty ? "Can’t publish \(destination.name). Check device access in Privacy & Security and try again." : message)
        }
        objectID = publisher
    }

    // A public aggregate can outlive its process. Match this launch's unique
    // tap UUID and stable device UID in the parent's own HAL namespace.
    static func ownsAggregate(_ info: [String: Any], token: UUID) -> Bool {
        guard let taps = info[kAudioAggregateDeviceTapListKey] as? [[String: Any]], taps.count == 1,
              let id = taps.first?[kAudioSubTapUIDKey] as? String else { return false }
        return UUID(uuidString: id) == token
    }

    private static func reclaim(uid: String, token: UUID) {
        let system = AudioHardwareSystem.shared
        if let d = try? system.devices.first(where: { (try? $0.uid) == uid }),
           let info = try? AudioHardwareAggregateDevice(id: d.id).composition,
           ownsAggregate(info, token: token) {
            AudioHardwareDestroyAggregateDevice(d.id)
        }
        if let tap = try? system.taps.first(where: { (try? $0.name) == uid && (try? UUID(uuidString: $0.uid)) == token }) {
            AudioHardwareDestroyProcessTap(tap.id)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        cf_set_ready(port.raw, -1)
        let until = Date().addingTimeInterval(2)
        while process.isRunning && Date() < until { Thread.sleep(forTimeInterval: 0.01) }
        if process.isRunning { process.terminate(); process.waitUntilExit() }
        if process.terminationStatus != 0 { Self.reclaim(uid: uid, token: token) }
    }

    deinit { close() }
}
