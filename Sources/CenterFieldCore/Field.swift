import CenterFieldDSP
import Foundation

public struct FieldError: LocalizedError, Equatable, Sendable {
    public var errorDescription: String? { message }
    public let message: String
    public init(_ message: String) { self.message = message }
}

public enum SourceKind: Codable, Hashable, Sendable {
    case system
    case application(String)
    case input(String)
    case tone(Float)
}

public struct FieldSource: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var kind: SourceKind
    public var channels: Int
    public var speakerMap: SpeakerChannelMap?
    public var equalizer: Equalizer?
    /// The channel stage precedes the source EQ and all cable splits.
    /// A missing entry is flat, so old documents need no new payload.
    public var channelEQ: [Int: Equalizer]?
    public var captureEndpoint: Self {
        var copy = self
        copy.equalizer = nil
        copy.channelEQ = nil
        copy.speakerMap = nil
        return copy
    }
    public var isApp: Bool {
        if case .application = kind { return true }
        return false
    }

    public init(id: UUID = UUID(), name: String, kind: SourceKind, channels: Int = 2) {
        self.id = id
        self.name = name
        self.kind = kind
        self.channels = channels
    }
}

public struct Destination: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var deviceUID: String?
    public var map: SpeakerChannelMap
    public var labelled: Bool?
    public var timings: [SpeakerTiming]?
    public var settings: CenterMixSettings
    public var isVirtual: Bool { deviceUID == nil }
    public var channels: Int { map.channelCount }
    public var uid: String { deviceUID ?? "dev.centerfield.input.\(getuid()).\(id.uuidString)" }

    public init(id: UUID = UUID(), name: String, deviceUID: String? = nil,
                map: SpeakerChannelMap = .fallback(channelCount: 2), settings: CenterMixSettings? = nil) {
        self.id = id
        self.name = name
        self.deviceUID = deviceUID
        self.map = map
        self.settings = (settings ?? CenterMixSettings(centerSend: 0, stereoCenterFocus: 0))
            .aligned(channelCount: map.channelCount)
    }

    public init(saved: DeviceProfile) {
        self.init(name: saved.deviceName, deviceUID: saved.deviceUID,
                  map: saved.speakerMap ?? .fallback(channelCount: saved.channelCount), settings: saved.settings)
        labelled = saved.labelled
        timings = saved.timings
    }

    public init(_ device: AudioDeviceSummary, profile: DeviceProfile? = nil) {
        let remembered = profile.flatMap { $0.deviceUID == device.uid && $0.channelCount == device.outputChannelCount ? $0 : nil }
        self.init(name: device.name, deviceUID: device.uid, map: remembered?.speakerMap ?? device.speakerMap,
                  settings: remembered?.settings)
        labelled = remembered?.labelled ?? device.labelled
        timings = remembered?.timings
        if matches(device) { _ = adopt(device, remapping: true) }
    }
}

public struct SignalPath: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var from: UUID
    public var to: UUID
    public var gainDB: Float
    public var highPassHz: Float
    public var equalizer: Equalizer?
    public var muted: Bool
    /// nil selects automatic routing. An empty manual map intentionally sends silence.
    public var mapping: [ChannelConnection]?
    public init(id: UUID = UUID(), from: UUID, to: UUID, gainDB: Float = 0, highPassHz: Float = 0,
                muted: Bool = false, mapping: [ChannelConnection]? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.gainDB = gainDB
        self.highPassHz = highPassHz
        self.muted = muted
        self.mapping = mapping
    }

    public var linearGain: Float { muted || gainDB <= -60 ? 0 : pow(10, min(gainDB, 12) / 20) }
    public func assignments(channels: Int, output: SpeakerChannelMap) -> [ChannelConnection] {
        if let mapping { return mapping }
        let count = output.channelCount
        if count == 1 {
            return (0 ..< min(channels, 2)).map { ChannelConnection(sourceChannel: $0, destinationChannel: 0) }
        }
        if channels <= 2 {
            return [output.left ?? 0, output.right ?? 1].enumerated().map {
                .init(sourceChannel: channels == 1 ? 0 : $0.offset, destinationChannel: $0.element)
            }
        }
        return (0 ..< min(channels, count)).map { .init(sourceChannel: $0, destinationChannel: $0) }
    }
}

public enum ListenPoint: Equatable, Hashable, Sendable {
    case source(UUID), path(UUID), output(UUID)
    public var id: UUID {
        switch self { case let .source(id), let .path(id), let .output(id): id }
    }
}

public struct Field: Codable, Equatable, Sendable {
    public var sources: [FieldSource]
    public var outputs: [Destination]
    public var paths: [SignalPath]
    public var headphoneID: UUID?
    public var cueGainDB: Float
    public var room: ListeningRoom?
    public init(sources: [FieldSource] = [], outputs: [Destination] = [],
                paths: [SignalPath] = [], headphoneID: UUID? = nil, cueGainDB: Float = -12) {
        self.sources = sources
        self.outputs = outputs
        self.paths = paths
        self.headphoneID = headphoneID
        self.cueGainDB = cueGainDB
    }

    public func output(_ id: UUID) -> Destination? { outputs.first { $0.id == id } }
    public func source(_ id: UUID) -> FieldSource? { sources.first { $0.id == id } }
    public func path(_ id: UUID) -> SignalPath? { paths.first { $0.id == id } }
    public func name(_ id: UUID) -> String { source(id)?.name ?? output(id)?.name ?? "Unavailable" }
    public func channelCount(_ id: UUID) -> Int { source(id)?.channels ?? output(id)?.channels ?? 0 }
    public var monitors: [Destination] { outputs.filter { !$0.isVirtual } }
    public var inputs: [Destination] { outputs.filter(\.isVirtual) }
    public var renderOrder: [Destination] { inputs + monitors }
    public func incoming(_ id: UUID) -> [SignalPath] { paths.filter { $0.to == id } }
    public func upstream(_ id: UUID) -> Set<UUID> {
        let direct = incoming(id)
        let upstream = direct.flatMap { incoming($0.from) }
        return Set((direct + upstream).flatMap { [$0.id, $0.from] }).union([id])
    }

    public func canConnect(_ from: UUID, to: UUID) -> Bool {
        guard let target = output(to), from != to, paths.count < CFMaxPaths,
              !paths.contains(where: { $0.from == from && $0.to == to }) else { return false }
        if let src = source(from) {
            if case .input(let uid) = src.kind {
                if uid == target.uid { return false }
                if target.isVirtual, paths.contains(where: { $0.from == to && output($0.to)?.uid == uid }) {
                    return false
                }
            }
            return true
        }
        guard output(from)?.isVirtual == true, !target.isVirtual else { return false }
        return !incoming(from).contains { source($0.from)?.kind == .input(target.uid) }
    }

    public func containsInputDevice(_ id: UUID) -> Bool {
        if case .input = source(id)?.kind { return true }
        return incoming(id).contains { p in
            if case .input = source(p.from)?.kind { return true }
            return false
        }
    }

    @discardableResult public mutating func connect(_ from: UUID, to: UUID, gainDB: Float = 0) -> UUID? {
        guard canConnect(from, to: to) else { return nil }
        let path = SignalPath(from: from, to: to, gainDB: gainDB)
        paths.append(path)
        return path.id
    }

    public mutating func remove(_ id: UUID) {
        sources.removeAll { $0.id == id }
        outputs.removeAll { $0.id == id }
        paths.removeAll { $0.id == id || $0.from == id || $0.to == id }
        if headphoneID == id { headphoneID = nil }
        if var current = room {
            let active = paths.filter(current.controls)
            let senders = Set(active.map(\.from)), targets = Set(active.map(\.to))
            let remaining = current.sources.filter(senders.contains)
            current.useSources(remaining)
            current.speakers.removeAll { !targets.contains($0.output) }
            current.useReference(current.speakerReference)
            let live = Set(active.map(\.id))
            current.createdPaths.removeAll { !live.contains($0) }
            room = remaining.isEmpty || current.speakers.isEmpty ? nil : current
        }
    }

    public func validate() throws {
        guard sources.count <= CFMaxInputs, outputs.count <= CFMaxOutputs, paths.count <= CFMaxPaths else {
            throw FieldError("A mix supports 16 sources, 8 destinations and 64 connections.")
        }
        let ids = sources.map(\.id) + outputs.map(\.id) + paths.map(\.id)
        guard Set(ids).count == ids.count, Set(sources.map(\.kind)).count == sources.count,
              Set(outputs.map(\.uid)).count == outputs.count else { throw FieldError("Duplicate audio endpoint or path.") }
        let names = inputs.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard Set(names).count == names.count, !names.contains(""), !names.contains(where: { $0.count > 64 }) else {
            throw FieldError("Give each Mac input a unique name of up to 64 characters.")
        }
        guard (sources.map(\.channels) + outputs.map(\.channels)).allSatisfy({ (1 ... Int(CFMaxChannels)).contains($0) }),
              inputs.allSatisfy({ $0.channels == 2 }) else { throw FieldError("This channel layout is unsupported.") }
        if let headphoneID, !monitors.contains(where: { monitor in
            let pair = monitor.map.resolvingUnlabelledChannels
            return monitor.id == headphoneID && pair.left != nil && pair.right != nil
        }) {
            throw FieldError("Choose a separate stereo monitor for the headphones.")
        }
        for s in sources {
            if case .tone(let hz) = s.kind, !(20 ... 18000).contains(hz) { throw FieldError("Invalid test frequency.") }
            if case .input(let uid) = s.kind, uid.hasPrefix("dev.centerfield.") {
                throw FieldError("Monitor this Mac input directly to avoid a feedback loop.")
            }
        }
        guard sources.allSatisfy({ source in
                  source.equalizer?.valid != false &&
                  source.channelEQ?.allSatisfy { (0..<source.channels).contains($0.key) && $0.value.valid } != false
              }),
              paths.allSatisfy({ $0.equalizer?.valid != false }),
              outputs.allSatisfy({ output in
                  let settings = output.settings
                  return settings.equalizer?.valid != false &&
                    settings.channelControls.controls.allSatisfy { $0.equalizer?.valid != false } &&
                    settings.channelSends.sends.allSatisfy { $0.equalizer?.valid != false }
              }) else { throw FieldError("An equalizer has an invalid band or gain.") }
        for output in outputs {
            guard output.timings.map({ $0.count == output.channels && $0.allSatisfy(\.valid) }) != false else {
                throw FieldError("Speaker timing is outside this device’s range.")
            }
        }
        try room?.validate(in: self)
        var built = self
        built.paths = []
        for p in paths {
            guard built.canConnect(p.from, to: p.to), (-60 ... 12).contains(p.gainDB), (0 ... 2000).contains(p.highPassHz) else {
                throw FieldError("This connection is invalid, duplicated or would create feedback.")
            }
            if let map = p.mapping {
                guard map.count <= Int(CFMaxChannels) * 2, Set(map).count == map.count,
                      map.allSatisfy({ (0 ..< channelCount(p.from)).contains($0.sourceChannel) &&
                              (0 ..< channelCount(p.to)).contains($0.destinationChannel) }) else {
                    throw FieldError("Choose channels that exist on both sides of the connection.")
                }
            }
            built.paths.append(p)
        }
    }
}

public struct FieldScene: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var field: Field
    public init(id: UUID = UUID(), name: String, field: Field) {
        self.id = id; self.name = name; self.field = field
    }
}

public struct StudioDocument: Codable, Equatable, Sendable {
    public var version = 1
    public var field: Field
    public var scenes: [FieldScene]
    public var mixes: [SavedScene]
    public var profiles: [DeviceProfile]
    public var tones: ToneLibrary?
    public init(field: Field, scenes: [FieldScene] = [], mixes: [SavedScene] = [], profiles: [DeviceProfile] = []) {
        self.field = field; self.scenes = scenes; self.mixes = mixes; self.profiles = profiles
    }

    public init(importing old: PersistedConfiguration, devices: [AudioDeviceSummary], defaultID: UInt32?,
                processes: [AudioProcessSummary]) {
        var graph = Field()
        // A saved receiver can be disconnected. Never substitute the laptop speakers for it.
        let output: AudioDeviceSummary?
        if let preferred = old.preferredOutputDeviceUID {
            output = devices.first { $0.uid == preferred }
        } else {
            output = devices.first(where: { $0.id == defaultID }) ?? devices.first
        }
        if let output {
            graph.outputs = [Destination(output, profile: old.profile(forDeviceUID: output.uid))]
        } else if let uid = old.preferredOutputDeviceUID {
            let saved = old.profile(forDeviceUID: uid)
            graph.outputs = [Destination(name: saved?.deviceName ?? "Saved output", deviceUID: uid,
                                         map: .fallback(channelCount: saved?.channelCount ?? 2), settings: saved?.settings)]
        }
        // Native multichannel taps require the corresponding default output.
        let channels = output.flatMap { $0.id == defaultID && $0.outputChannelCount > 2 ? $0.outputChannelCount : nil } ?? 2
        if old.captureUsesSystemMix {
            graph.sources = [.init(name: "System audio", kind: .system, channels: channels)]
        } else {
            for bundle in old.captureBundleIDs where !graph.sources.contains(where: { $0.kind == .application(bundle) }) {
                let name = processes.first(where: { $0.bundleID == bundle })?.name ?? bundle.components(separatedBy: ".").last!
                graph.sources.append(.init(name: name, kind: .application(bundle), channels: channels))
            }
        }
        if let out = graph.outputs.first {
            for source in graph.sources { graph.connect(source.id, to: out.id) }
        }
        self.init(field: graph, mixes: old.scenes, profiles: old.deviceProfiles)
    }

    public mutating func remember(_ out: Destination, now: Date = Date()) {
        guard let uid = out.deviceUID else { return }
        var profile = DeviceProfile(deviceUID: uid, deviceName: out.name, channelCount: out.channels,
                                    settings: out.settings, updatedAt: now)
        profile.speakerMap = out.map
        profile.timings = out.timings
        profile.labelled = out.labelled
        if let i = profiles.firstIndex(where: { $0.deviceUID == uid }) { profiles[i] = profile }
        else { profiles.append(profile) }
    }
}

public struct StudioStore: Sendable {
    public let url: URL
    public init(beside legacy: ConfigurationStore) {
        self.url = legacy.url.deletingLastPathComponent().appendingPathComponent("studio.json")
    }

    public func read() throws -> StudioDocument? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let doc = try decoder.decode(StudioDocument.self, from: Data(contentsOf: url))
        guard doc.version == 1 else { throw FieldError("This layout requires a newer version of CenterField.") }
        try doc.field.validate()
        guard doc.tones?.saved.allSatisfy({ $0.eq.valid }) != false else {
            throw FieldError("A saved EQ curve is invalid.")
        }
        for scene in doc.scenes { try scene.field.validate() }
        return doc
    }

    public func write(_ doc: StudioDocument) throws {
        try doc.field.validate()
        guard doc.tones?.saved.allSatisfy({ $0.eq.valid }) != false else {
            throw FieldError("A saved EQ curve is invalid.")
        }
        for scene in doc.scenes { try scene.field.validate() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(doc)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
