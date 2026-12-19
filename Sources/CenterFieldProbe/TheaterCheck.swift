import CenterFieldCore
import CoreAudio
import Foundation

/// Does the system mix reach the mixer as discrete channels? Make an output
/// with more than two channels the Mac's default, name a quiet output for the
/// mixer to hold open, and play something. The mixer taps the default output
/// at its full width, mutes the original, and this prints how loud each
/// channel is, twice a second. Nothing here plays a sound of its own.
@MainActor func checkTheater(sink wanted: String, seconds: Int) throws {
    let (sink, inventory) = try realOutput(named: wanted)
    guard let main = inventory.outputs.first(where: { $0.id == inventory.defaultID }) else { throw FieldError("No default output.") }
    try require(main.outputChannelCount > 2, "The default output, \(main.name), has \(main.outputChannelCount) channels. Choose one with more than two.")
    try require(main.id != sink.id, "Name an output other than the default one for the mixer to hold open.")
    let source = FieldSource(name: "System", kind: .system, channels: main.outputChannelCount)
    let out = Destination(sink)
    var field = Field(sources: [source], outputs: [out])
    field.connect(source.id, to: out.id, gainDB: -60)
    field = inventory.resolvingMonitors(in: field)
    let roles = (0 ..< main.outputChannelCount).map { main.speakerMap.role(for: $0)?.rawValue ?? "ch\($0 + 1)" }
    print("Default output · \(main.name) · \(main.outputChannelCount) channels · \(main.labelled ? "labelled" : "not labelled") · " + roles.joined(separator: " "))
    let session = try StudioSession(field, inventory: inventory)
    defer { session.stop() }
    var loudest = [Float](repeating: 0, count: main.outputChannelCount)
    var window = loudest
    for tick in 1 ... seconds * 10 {
        Thread.sleep(forTimeInterval: 0.1)
        let now = session.levels().sourceChannels[source.id] ?? []
        for (i, level) in now.enumerated() where i < window.count { window[i] = max(window[i], level) }
        guard tick % 5 == 0 else { continue }
        func db(_ x: Float) -> String { x < 0.00001 ? "   ·  " : String(format: "%6.1f", 20 * log10(x)) }
        print(String(format: "%5.1f s · ", Double(tick) / 10) + window.map(db).joined(separator: " "))
        for i in loudest.indices { loudest[i] = max(loudest[i], window[i]) }
        window = [Float](repeating: 0, count: window.count)
    }
    let live = loudest.enumerated().filter { $0.element >= 0.001 }.map { roles[$0.offset] }
    print("RESULT · \(main.name) · \(live.count) of \(main.outputChannelCount) channels carried sound: \(live.joined(separator: " "))")
}

/// The part of a theater the mixer does: take chosen channels of a
/// multichannel programme to chosen outputs, each with its own delay.
///
/// The programme is the system mix when a multichannel output is the Mac's
/// default. To leave the Mac's sound output alone, start with
/// `from=<device>`: a pass-through device that a player sends to by name, read
/// from its input side. Then name each output with the positions it plays on
/// its channels in order, such as
/// `"BlackHole 2ch=leftSurround,rightSurround+790"`. A dash leaves a channel
/// silent, and a plus sign adds a delay in milliseconds. Nothing here plays a
/// sound of its own.
@MainActor func checkChannels(seconds: Int, sends given: [String]) throws {
    let inventory = try Inventory.read()
    var sends = given
    let source: FieldSource, roles: [String], programme: String, avoid: AudioObjectID?
    if let first = sends.first, first.hasPrefix("from=") {
        sends.removeFirst()
        let wanted = String(first.dropFirst(5))
        guard let input = inventory.inputs.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
            throw FieldError("No input named \(wanted). Inputs: \(inventory.inputs.map(\.name)).")
        }
        try require(input.channels > 2, "\(input.name) has \(input.channels) channels. Choose one with more than two.")
        // A pass-through device names its speakers on its output side.
        let twin = inventory.outputs.first { $0.name == input.name && $0.outputChannelCount == input.channels }
        let map = input.speakerMap ?? twin?.speakerMap
        roles = (0 ..< input.channels).map { map?.role(for: $0)?.rawValue ?? "ch\($0 + 1)" }
        source = FieldSource(name: input.name, kind: .input(input.uid), channels: input.channels)
        programme = "\(input.name), read from its input side"
        avoid = twin?.id
    } else {
        guard let main = inventory.outputs.first(where: { $0.id == inventory.defaultID }) else { throw FieldError("No default output.") }
        try require(main.outputChannelCount > 2, "The default output, \(main.name), has \(main.outputChannelCount) channels. Choose one with more than two.")
        roles = (0 ..< main.outputChannelCount).map { main.speakerMap.role(for: $0)?.rawValue ?? "ch\($0 + 1)" }
        source = FieldSource(name: "System", kind: .system, channels: main.outputChannelCount)
        programme = "the system mix on \(main.name)"
        avoid = main.id
    }
    print("Programme · \(programme) · \(roles.joined(separator: " "))")
    var field = Field(sources: [source])
    var plan = [(output: UUID, name: String, channel: Int, role: String)]()
    for send in sends {
        let parts = send.split(separator: "=", maxSplits: 1).map(String.init)
        try require(parts.count == 2, "Write each send as output=position,position.")
        guard let device = inventory.outputs.first(where: { $0.name.caseInsensitiveCompare(parts[0]) == .orderedSame }) else {
            throw FieldError("No output named \(parts[0]). Outputs: \(inventory.outputs.map(\.name)).")
        }
        try require(device.id != avoid, "\(device.name) carries the programme. Send to another output.")
        var out = Destination(device)
        var mapping = [ChannelConnection]()
        var timings = [SpeakerTiming](repeating: SpeakerTiming(), count: out.channels)
        for (channel, item) in parts[1].split(separator: ",").enumerated() where item != "-" {
            let bits = item.split(separator: "+").map(String.init)
            guard let from = roles.firstIndex(of: bits[0]) else {
                throw FieldError("The programme has no \(bits[0]) channel. It has: \(roles.joined(separator: " ")).")
            }
            try require(channel < out.channels, "\(device.name) has \(out.channels) channels.")
            mapping.append(.init(sourceChannel: from, destinationChannel: channel))
            if bits.count > 1 { timings[channel].delayMS = Double(bits[1]) ?? 0 }
            plan.append((out.id, device.name, channel, bits[0]))
            print("\(bits[0]) → \(device.name) channel \(channel + 1)" + (timings[channel].delayMS > 0 ? String(format: " · %.2f ms later", timings[channel].delayMS) : ""))
        }
        out.timings = timings
        field.outputs.append(out)
        field.paths.append(SignalPath(from: source.id, to: out.id, mapping: mapping))
    }
    try require(!plan.isEmpty, "Name at least one output and position.")
    try field.validate()
    let session = try StudioSession(field, inventory: inventory)
    defer { session.stop() }
    setvbuf(stdout, nil, _IOLBF, 0)
    print("Sending · uptime \(String(format: "%.3f", ProcessInfo.processInfo.systemUptime))")
    var loudest = [Float](repeating: 0, count: plan.count)
    var window = loudest
    for tick in 1 ... seconds * 10 {
        Thread.sleep(forTimeInterval: 0.1)
        let levels = session.levels()
        for (i, item) in plan.enumerated() {
            let now = levels.channels[item.output] ?? []
            if item.channel < now.count { window[i] = max(window[i], now[item.channel]) }
        }
        guard tick % 50 == 0 else { continue }
        func db(_ x: Float) -> String { x < 0.00001 ? "silent" : String(format: "%.1f dB", 20 * log10(x)) }
        print(String(format: "%5.0f s · ", Double(tick) / 10) + plan.enumerated().map { "\($0.element.role) \(db(window[$0.offset]))" }.joined(separator: " · "))
        for i in loudest.indices { loudest[i] = max(loudest[i], window[i]) }
        window = [Float](repeating: 0, count: window.count)
    }
    let live = plan.enumerated().filter { loudest[$0.offset] >= 0.001 }.map(\.element.role)
    print("RESULT · \(live.count) of \(plan.count) sends carried sound: \(live.joined(separator: " "))")
}
