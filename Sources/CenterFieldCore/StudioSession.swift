import CenterFieldDSP
import CoreAudio
import Foundation

private struct CaptureSpec: Equatable {
    var source: FieldSource
    var processes: [AudioObjectID]
    var muteOriginal: Bool
    var device: AudioObjectID?
    var deviceUID: String?
    var rate: Double?
    var input: InputDevice?
}

private final class Recording {
    let spec: CaptureSpec
    let tap: AudioTap?
    let port: AudioPort
    init(_ spec: CaptureSpec) throws {
        self.spec = spec
        let source = spec.source
        if case .input = source.kind, let id = spec.device, let rate = spec.rate {
            tap = nil
            port = try AudioPort(source.channels, from: rate, to: 48_000)
            try port.start(id, input: true)
            return
        }
        let description: CATapDescription
        if case .system = source.kind {
            if let uid = spec.deviceUID {
                description = CATapDescription(excludingProcesses: spec.processes, deviceUID: uid, stream: 0)
            } else {
                description = CATapDescription(stereoGlobalTapButExcludeProcesses: spec.processes)
            }
        } else {
            guard !spec.processes.isEmpty else { throw FieldError("Open \(source.name) to capture its audio.") }
            if let uid = spec.deviceUID {
                description = CATapDescription(processes: spec.processes, deviceUID: uid, stream: 0)
            } else {
                description = CATapDescription(stereoMixdownOfProcesses: spec.processes)
            }
        }
        description.muteBehavior = spec.muteOriginal ? .mutedWhenTapped : .unmuted
        let owned = try AudioTap(description, name: "CenterField · \(source.name)")
        let aggregate = AudioHardwareDevice(id: owned.device)
        let count = try aggregate.inputStreamConfiguration.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard count == source.channels else {
            throw FieldError("\(source.name) reports \(count) channels. Select its current layout.")
        }
        tap = owned
        port = try AudioPort(count, from: aggregate.nominalSampleRate, to: 48_000)
        try port.start(owned.device, input: true)
    }

    deinit { port.stop() }
}

private final class Monitor {
    let device: AudioDeviceSummary
    let port: AudioPort
    let clock: RoomClockPolicy?
    init(_ device: AudioDeviceSummary, clock: RoomClockPolicy?) throws {
        self.device = device
        self.clock = clock
        port = try AudioPort(device.outputChannelCount, from: 48_000, to: device.sampleRate ?? 48_000)
        try clock?.prepare(port, device: device)
        try port.start(device.id, input: false)
    }
}

/// Own this on a single control queue. Core Audio callbacks access only their
/// dedicated ports. Changes to levels, paths and cues commit at a block boundary.
public final class StudioSession {
    private let mixer: FieldKernel
    private var inputs = [UUID: Recording]()
    private var monitors = [UUID: Monitor]()
    private var relays = [UUID: Relay]()
    private var clock: AudioObjectID?
    private var clockRate: Double?
    private let carrier: AudioObjectID?
    private let helper: URL
    private var active = false
    private var lastRecovery: ContinuousClock.Instant?
    private var currentCue: ListenPoint?
    private var delays = [UUID: Double]()
    public private(set) var unavailable = Set<UUID>()
    public var field: Field { mixer.field }

    public static var helperURL: URL {
        let bin = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let dir = bin.deletingLastPathComponent()
        let embedded = dir.deletingLastPathComponent().appendingPathComponent("Helpers/CenterFieldRelay")
        if FileManager.default.isExecutableFile(atPath: embedded.path) { return embedded }
        return dir.appendingPathComponent("CenterFieldRelay")
    }

    public init(_ field: Field, inventory: Inventory, carrier: AudioObjectID? = nil, helper: URL? = nil) throws {
        self.mixer = try FieldKernel(field)
        self.carrier = carrier
        self.helper = helper ?? Self.helperURL
        try reconcile(field, inventory: inventory)
    }

    deinit { stop() }
    public func stop() {
        cf_halt(mixer.raw)
        active = false
        inputs.removeAll()
        monitors.removeAll()
        relays.removeAll()
    }

    public func publisherPID(_ id: UUID) -> pid_t? {
        guard let relay = relays[id], relay.process.isRunning else { return nil }
        return relay.process.processIdentifier
    }

    public var healthy: Bool {
        active && relays.values.allSatisfy { $0.process.isRunning && cf_ready($0.port.raw) > 0 }
    }

    /// A failed publisher can usually be replaced in place. Stop on a second
    /// fault in quick succession, rather than continually launching helpers.
    @discardableResult
    public func recoverPublisherIfNeeded(discover: () throws -> Inventory = Inventory.read) throws -> Bool {
        guard active, !healthy else { return false }
        let now = ContinuousClock.now
        if let lastRecovery, now - lastRecovery < .seconds(15) {
            throw FieldError("A Mac input stopped repeatedly. Check device access and restart audio.")
        }
        lastRecovery = now
        try reconcile(field, inventory: discover(), listening: currentCue)
        guard healthy else { throw FieldError("The Mac input couldn’t restart.") }
        return true
    }

    /// Fader edits and momentary listening cannot tear down a device.
    public func adjust(_ field: Field, listening: ListenPoint? = nil) throws {
        guard active, field.sources.map(\.captureEndpoint) == mixer.field.sources.map(\.captureEndpoint),
              field.room?.outputIDs == mixer.field.room?.outputIDs,
              field.renderOrder.map(\.id) == mixer.field.renderOrder.map(\.id),
              field.renderOrder.map(\.channels) == mixer.field.renderOrder.map(\.channels),
              field.renderOrder.map(\.uid) == mixer.field.renderOrder.map(\.uid) else {
            throw FieldError("Audio endpoints changed. Refresh the session first.")
        }
        if listening != nil, let id = field.headphoneID, monitors[id] == nil {
            throw FieldError("Reconnect your headphone output to listen.")
        }
        let delays = delays, missing = unavailable
        try mixer.apply(field, listening: listening) { path in
            guard !missing.contains(path.to), !missing.contains(path.from) else { return nil }
            return delays[path.to].map { ($0, false) }
        }
        currentCue = listening
    }

    public func reconcile(_ field: Field, inventory: Inventory, listening: ListenPoint? = nil) throws {
        try field.validate()
        let field = inventory.resolvingMonitors(in: field)
        let newClock = carrier ?? inventory.defaultID
        let rate = inventory.outputs.first { $0.id == newClock }?.sampleRate
        let nextOutputs = field.renderOrder
        var missing = inventory.unavailable(field)
        var connected = field.sources.filter { s in field.paths.contains { $0.from == s.id && !missing.contains($0.to) } }
        guard active || connected.contains(where: { !missing.contains($0.id) }) else {
            throw FieldError("Connect an available source to an output to start.")
        }
        if !field.inputs.isEmpty && newClock == nil {
            if !active { throw FieldError("Connect an audio output to publish a Mac input.") }
            missing.formUnion(field.inputs.map(\.id))
            connected = []
        }
        // Keep every active port alive until a whole new graph has taken
        // effect at a block boundary, or the clock has stopped on failure.
        let previous = (inputs, monitors, relays)
        defer { withExtendedLifetime(previous) {} }
        do {
            for (id, relay) in relays where newClock != clock || rate != clockRate ||
                !relay.process.isRunning || cf_ready(relay.port.raw) <= 0 ||
                field.output(id)?.name != mixer.field.output(id)?.name || field.output(id)?.isVirtual != true {
                relay.close()
                relays.removeValue(forKey: id)
            }
            clock = newClock
            clockRate = rate
            if let newClock {
                for bus in field.inputs where relays[bus.id] == nil {
                    relays[bus.id] = try Relay(bus, carrier: newClock, helper: helper)
                }
            }
            var desired = [UUID: AudioDeviceSummary]()
            for out in field.monitors where !missing.contains(out.id) {
                desired[out.id] = inventory.device(for: out)
            }
            let group = field.room?.outputIDs ?? []
            let members = desired.filter { group.contains($0.key) }.map(\.value)
            let policy = members.isEmpty ? nil : try RoomClockPolicy(members)
            func timing(_ id: UUID) -> RoomClockPolicy? { group.contains(id) ? policy : nil }
            for (id, existing) in monitors where desired[id] != existing.device || existing.clock != timing(id) {
                monitors.removeValue(forKey: id)
            }
            // Opening publishers or taps can take time. A numeric HAL object
            // ID may have been reassigned between discovery and opening AUHAL.
            let opening = desired.filter { monitors[$0.key] == nil }
            let specs = try captureSpecs(connected, field: field, inventory: inventory, missing: missing)
            let newCaptures = specs.filter { inputs[$0.key]?.spec != $0.value }
            let checksDevices = !opening.isEmpty || newCaptures.values.contains { $0.input != nil || $0.deviceUID != nil }
            let live = checksDevices ? try Inventory.read() : nil
            for (id, device) in opening {
                guard device.isCurrent(in: live?.outputs ?? []) else {
                    throw FieldError("\(device.name) changed while connecting. Check the output and start audio again.")
                }
                monitors[id] = try Monitor(device, clock: timing(id))
            }
            for (id, capture) in inputs where capture.spec != specs[id] {
                inputs.removeValue(forKey: id)
            }
            for (id, spec) in newCaptures {
                if let expected = spec.input, live?.input(withUID: expected.uid) != expected {
                    throw FieldError("\(expected.name) changed. Check the input and start audio again.")
                }
                if spec.deviceUID != nil {
                    guard let live, let expected = inventory.outputs.first(where: { $0.id == inventory.defaultID }),
                          live.defaultID == expected.id, expected.isCurrent(in: live.outputs) else {
                        throw FieldError("The multichannel source changed. Check the default output and start audio again.")
                    }
                }
                inputs[id] = try Recording(spec)
            }
            let cue = field.headphoneID.map { !missing.contains($0) } == true ? listening : nil
            // An output that was missing and now opens seats its cables again.
            let returned = Set(opening.keys).intersection(unavailable)
            let reach = Dictionary(uniqueKeysWithValues: nextOutputs.map { ($0.id, inventory.outputDelay($0, in: field)) })
            delays = reach
            try mixer.commit(field, listening: cue, reach: { path in
                guard !missing.contains(path.to), !missing.contains(path.from), let delay = reach[path.to] else { return nil }
                return (delay, returned.contains(path.to))
            }) { plan in
                for i in 0 ..< Int(CFMaxInputs) {
                    let port = i < field.sources.count ? inputs[field.sources[i].id]?.port.raw : nil
                    cf_attach(plan, true, Int32(i), port)
                }
                for i in 0 ..< Int(CFMaxOutputs) {
                    let id = i < nextOutputs.count ? nextOutputs[i].id : nil
                    let port = id.flatMap { (monitors[$0]?.port ?? relays[$0]?.port)?.raw }
                    cf_attach(plan, false, Int32(i), port)
                }
            }
            currentCue = cue
            cf_run(mixer.raw)
            active = true
            unavailable = missing
        } catch {
            stop()
            throw error
        }
    }

    private func captureSpecs(_ connected: [FieldSource], field: Field, inventory: Inventory,
                              missing: Set<UUID>) throws -> [UUID: CaptureSpec] {
        var specs = [UUID: CaptureSpec]()
        var excluded = Set(relays.values.map(\.objectID))
        if let own = try AudioHardwareSystem.shared.process(for: getpid()) { excluded.insert(own.id) }
        let apps = inventory.applicationProcesses(in: field)
        for ids in apps.values { excluded.formUnion(ids) }
        let defaultDevice = inventory.outputs.first { $0.id == inventory.defaultID }
        let monitored = field.monitors.filter { !missing.contains($0.id) }.reduce(into: Set<UUID>()) {
            $0.formUnion(field.upstream($1.id))
        }
        for s in connected where !missing.contains(s.id) {
            var spec = CaptureSpec(source: s.captureEndpoint, processes: [], muteOriginal: monitored.contains(s.id))
            switch s.kind {
            case .tone: continue
            case .input(let uid):
                guard let device = inventory.input(withUID: uid) else { continue }
                spec.input = device
                spec.device = device.id
                spec.rate = device.rate
            case .application, .system:
                spec.processes = s.kind == .system ? excluded.sorted() : apps[s.id] ?? []
                if s.channels != 2 {
                    guard let device = defaultDevice, device.outputChannelCount == s.channels else {
                        throw FieldError("Set a \(s.channels)-channel default output or switch \(s.name) to stereo.")
                    }
                    spec.deviceUID = device.hardwareUID
                    spec.rate = device.sampleRate
                }
            }
            specs[s.id] = spec
        }
        return specs
    }

    public func levels(analyzing target: EQTarget? = nil) -> Levels {
        var result = mixer.levels()
        result.spectrum = mixer.spectrum(at: target)
        result.realtime = cf_realtime(mixer.raw)
        func count(_ port: AudioPort, id: UUID) {
            result.consumed[id] = cf_frames(port.raw)
            let under = cf_underruns(port.raw), over = cf_overruns(port.raw)
            result.underruns += under
            result.overruns += over
            if under + over > 0 { result.streamFaults[id] = under + over }
        }
        for (id, s) in inputs { count(s.port, id: id) }
        for (id, m) in monitors { count(m.port, id: id) }
        for (id, r) in relays { count(r.port, id: id) }
        for id in unavailable { result.peaks[id] = 0; result.channels[id] = [] }
        return result
    }
}
