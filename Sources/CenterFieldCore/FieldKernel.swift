import CenterFieldDSP
import Foundation

public struct Levels: Equatable, Sendable {
    public var peaks: [UUID: Float] = [:]
    public var channels: [UUID: [Float]] = [:]
    /// The peak of each channel a source delivers, before any cable.
    public var sourceChannels: [UUID: [Float]] = [:]
    public var blocks: UInt64 = 0
    public var late: UInt64 = 0
    public var underruns: UInt64 = 0
    public var overruns: UInt64 = 0
    public var streamFaults: [UUID: UInt64] = [:]
    public var spectrum: [Float]?
    public var realtime = false
    public var consumed: [UUID: UInt64] = [:]
    /// Connections the live mixer has started, by path.
    public var arrivals: [UUID: Arrival] = [:]
    public init() {}
}

private extension UUID {
    var token: UInt64 { UInt64(bitPattern: Int64(hashValue)) | 1 }
}

public final class FieldKernel {
    let raw = cf_studio()!
    public private(set) var field: Field
    /// Live sessions name the output delay of each path. Offline renders and
    /// plain edits pass nothing, so a path never holds unless it is asked to.
    public typealias Reach = (SignalPath) -> (latency: Double, reseated: Bool)?
    public private(set) var arrivals = [UUID: Arrival]()
    private var serials = [UUID: UInt64]()
    private var serial: UInt64 = 0
    public init(_ field: Field) throws {
        self.field = field
        try apply(field)
    }

    deinit { cf_free(raw) }

    public func apply(_ field: Field, listening: ListenPoint? = nil, reach: Reach? = nil) throws {
        try commit(field, listening: listening, reach: reach) { _ in }
    }

    func commit(_ field: Field, listening: ListenPoint?, reach: Reach? = nil, bind: (OpaquePointer) -> Void) throws {
        try field.validate()
        var marks = arrivals.filter { field.path($0.key) != nil }
        var numbers = serials.filter { field.path($0.key) != nil }
        var counter = serial
        let now = ProcessInfo.processInfo.systemUptime
        let plan = cf_plan()!
        defer { cf_plan_free(plan) }
        let outputs = field.renderOrder
        for (i, source) in field.sources.enumerated() {
            var tone: Float = 0
            if case .tone(let hz) = source.kind { tone = hz }
            cf_input(plan, Int32(i), Int32(source.channels), tone, 0.01584893) // −36 dBFS
            var identity = Hasher()
            identity.combine(source.id)
            identity.combine(source.speakerMap)
            let owner = UInt64(bitPattern: Int64(identity.finalize())) | 1
            source.equalizer.send(to: plan, stage: 0, slot: Int32(i), owner: owner)
            for channel in 0..<source.channels {
                let channelEQ = source.channelEQ?[channel]
                channelEQ.send(to: plan, stage: 5, slot: Int32(i), index: Int32(channel), owner: owner)
            }
        }
        for (i, dest) in outputs.enumerated() {
            let slot = Int32(i)
            let map = field.speakerLayout(dest)
            let hasFront = map.left != nil && map.right != nil
            let mix = dest.settings.aligned(channelCount: dest.channels)
            func index(_ value: Int?) -> Int32 { Int32(clamping: value ?? -1) }
            cf_output(plan, slot, dest.id.token, Int32(dest.channels), index(map.left), index(map.right), index(map.center),
                      min(1.5, max(0, mix.dryGain)),
                      !hasFront ? 0 : map.center == nil ? min(1, max(0, mix.stereoCenterFocus)) : min(6, max(0, mix.centerSend)),
                      min(300, max(0, mix.centerBassGuardHz)), !hasFront || mix.preserveExistingCenter, mix.hardLimit)
            let owner = field.audioIdentity(dest)
            mix.equalizer.send(to: plan, stage: 2, slot: slot, owner: owner)
            let solo = mix.channelControls.hasSolo
            for trim in mix.channelControls.controls {
                let channel = Int32(trim.channelIndex)
                let timing = dest.timing(trim.channelIndex)
                let gain = solo && !trim.isSoloed ? 0 : trim.linearGain * timing.linearGain
                let identity = owner ^ (gain == 0 ? 2 : 0)
                cf_trim(plan, slot, channel, gain)
                cf_timing(plan, slot, channel, identity, Int32(timing.frames))
                trim.equalizer.send(to: plan, stage: 4, slot: slot, index: channel, owner: identity)
            }
            for (index, send) in mix.channelSends.sends.enumerated() {
                cf_send(plan, slot, send.id.token, Int32(send.sourceChannel), Int32(send.destinationChannel),
                        send.linearGain, send.highPassHz)
                send.equalizer.send(to: plan, stage: 3, slot: slot, index: Int32(index), owner: send.id.token)
            }
        }
        for (i, path) in field.paths.enumerated() {
            guard let to = outputs.firstIndex(where: { $0.id == path.to }),
                  let from = field.sources.firstIndex(where: { $0.id == path.from })
                  ?? outputs.firstIndex(where: { $0.id == path.from }).map({ Int(CFMaxInputs) + $0 }) else {
                throw FieldError("Missing path endpoint.")
            }
            let slot = Int32(i)
            cf_path(plan, slot, path.id.token, Int32(from), Int32(to), path.linearGain, path.highPassHz)
            if let reach = reach?(path), numbers[path.id] == nil || reach.reseated {
                counter += 1
                numbers[path.id] = counter
                marks[path.id] = Arrival(started: now, latency: reach.latency, lead: reach.reseated ? Arrival.reseat : 0)
            }
            if let number = numbers[path.id], let mark = marks[path.id] {
                cf_arrival(plan, slot, number, mark.holdFrames)
            }
            path.equalizer.send(to: plan, stage: 1, slot: slot, owner: field.pathIdentity(path))
            for a in field.channelMix(for: path) {
                let dest = Int32(a.connection.destinationChannel)
                cf_map(plan, slot, Int32(a.connection.sourceChannel), dest, a.scale)
                if a.lowPass > 0 { cf_bass(plan, slot, dest, a.lowPass) }
            }
        }
        if let listening {
            guard let sink = outputs.firstIndex(where: { !$0.isVirtual && $0.id == field.headphoneID }) else {
                throw FieldError("Choose a headphone output before listening.")
            }
            let stage: Int32
            let target: Int?
            switch listening {
            case .source(let id): stage = 0; target = field.sources.firstIndex { $0.id == id }
            case .path(let id): stage = 1; target = field.paths.firstIndex { $0.id == id }
            case .output(let id): stage = 2; target = outputs.firstIndex { $0.id == id }
            }
            guard let target else { throw FieldError("The listen point is no longer connected.") }
            let db = min(0, max(-60, field.cueGainDB))
            cf_cue(plan, Int32(sink), stage, Int32(target), db <= -60 ? 0 : pow(10, db / 20))
        }
        bind(plan)
        guard cf_commit(raw, plan) else { throw FieldError("Audio stopped responding. Restart audio to reconnect.") }
        self.field = field
        arrivals = marks
        serials = numbers
        serial = counter
    }

    /// Offline, interleaved frames. Missing sources are zero-filled and filter history survives block boundaries.
    public func render(_ inputs: [UUID: [Float]], frames: Int) throws -> [UUID: [Float]] {
        guard frames >= 0, frames <= 48_000 * 60 else { throw FieldError("Render a maximum of one minute at a time.") }
        let outputs = field.renderOrder
        var result = Dictionary(uniqueKeysWithValues: outputs.map { ($0.id, [Float]()) })
        for source in field.sources {
            if let data = inputs[source.id], data.count != frames * source.channels {
                throw FieldError("Supply one interleaved sample per frame and channel.")
            }
        }
        for offset in stride(from: 0, to: frames, by: Int(CFBlock)) {
            let size = min(frames - offset, Int(CFBlock))
            for (i, src) in field.sources.enumerated() {
                let buffer = cf_in_buffer(raw, Int32(i))!
                let count = size * src.channels
                if let samples = inputs[src.id] {
                    samples.withUnsafeBufferPointer {
                        buffer.update(from: $0.baseAddress!.advanced(by: offset * src.channels), count: count)
                    }
                } else { buffer.update(repeating: 0, count: count) }
            }
            cf_render(raw, Int32(size))
            for (i, dest) in outputs.enumerated() {
                let buffer = cf_out_buffer(raw, Int32(i))!
                result[dest.id]!.append(contentsOf: UnsafeBufferPointer(start: buffer, count: size * dest.channels))
            }
        }
        return result
    }

    /// Request the post-EQ signal at one tap. Closing the window stops the
    /// analysis. A new tap waits for its own complete window of audio.
    public func spectrum(at target: EQTarget?) -> [Float]? {
        guard let target else { cf_spectrum(raw, -1, 0, 0, 0, nil, 0); return nil }
        let stage: Int32
        var channel: Int? = 0
        var index = field.renderOrder.firstIndex { $0.id == target.endpoint }
        switch target {
        case .source: stage = 0; index = field.sources.firstIndex { $0.id == target.endpoint }
        case .inputChannel(let id, _, _):
            stage = 5
            index = field.sources.firstIndex { $0.id == id }
            channel = field.source(id).flatMap { target.index(in: $0) }
        case .path: stage = 1; index = field.paths.firstIndex { $0.id == target.endpoint }
        case .output: stage = 2
        case .send(let id, let send):
            stage = 3
            channel = field.output(id)?.settings.channelSends.sends.firstIndex { $0.id == send }
        case .speaker(let id, _, _): stage = 4; channel = field.output(id).flatMap { target.index(in: $0) }
        }
        guard let slot = index, let channel else { return spectrum(at: nil) }
        var bins = [Float](repeating: -120, count: 144)
        let available = cf_spectrum(raw, stage, Int32(slot), Int32(channel), UInt32(truncatingIfNeeded: target.hashValue),
                                    &bins, 144)
        return available ? bins : nil
    }

    public func levels() -> Levels {
        var value = Levels()
        value.blocks = cf_blocks(raw)
        value.late = cf_late(raw)
        for (i, s) in field.sources.enumerated() {
            value.peaks[s.id] = cf_level(raw, 0, Int32(i), -1)
            value.sourceChannels[s.id] = (0 ..< s.channels).map { cf_level(raw, 0, Int32(i), Int32($0)) }
        }
        for (i, p) in field.paths.enumerated() {
            let empty = p.mapping?.isEmpty ?? false
            value.peaks[p.id] = empty ? 0 : cf_level(raw, 1, Int32(i), -1)
        }
        for (i, o) in field.renderOrder.enumerated() {
            value.peaks[o.id] = cf_level(raw, 2, Int32(i), -1)
            value.channels[o.id] = (0 ..< o.channels).map { cf_level(raw, 2, Int32(i), Int32($0)) }
        }
        value.arrivals = arrivals
        return value
    }
}

private extension Field {
    // Invalidate queued sound on mute, reroute or channel reassignment, even
    // across a virtual bus. Ordinary fader and EQ drags preserve timing.
    func pathIdentity(_ path: SignalPath) -> UInt64 {
        var h = Hasher()
        h.combine(path.id)
        h.combine(path.from)
        h.combine(path.to)
        h.combine(path.linearGain == 0)
        h.combine(source(path.from)?.speakerMap)
        if let bus = output(path.from), bus.isVirtual { h.combine(audioIdentity(bus)) }
        for a in channelMix(for: path) { h.combine(a.connection); h.combine(a.scale) }
        return UInt64(bitPattern: Int64(h.finalize())) | 1
    }

    func audioIdentity(_ dest: Destination) -> UInt64 {
        var h = Hasher()
        h.combine(dest.id)
        h.combine(dest.uid)
        h.combine(dest.map)
        h.combine(speakerLayout(dest))
        for path in incoming(dest.id) { h.combine(pathIdentity(path)) }
        for send in dest.settings.channelSends.sends {
            h.combine(send.id)
            h.combine(send.sourceChannel)
            h.combine(send.destinationChannel)
            h.combine(send.linearGain == 0)
        }
        for trim in dest.settings.channelControls.controls {
            h.combine(trim.linearGain == 0)
            h.combine(trim.isSoloed)
        }
        return UInt64(bitPattern: Int64(h.finalize())) | 1
    }
}
