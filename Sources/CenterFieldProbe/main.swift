import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import AVFoundation
import AppKit
import Foundation

// Diagnostics use generated signals, temporary published inputs and an idle
// loopback monitor. The optional built-in clock test keeps the relays muted.
let system = AudioHardwareSystem.shared
let args = CommandLine.arguments
let ownURL = Bundle.main.executableURL!
func require(_ value: Bool, _ reason: String) throws {
    if !value { throw FieldError(reason) }
}

func loopback(idle: Bool) throws -> AudioHardwareDevice {
    guard let d = try system.devices.first(where: { (try? $0.name) == "BlackHole 2ch" }),
          try d.nominalSampleRate == 48_000, try d.id != system.defaultInputDevice?.id,
          try d.id != system.defaultOutputDevice?.id else {
        throw FieldError("Needs a separate BlackHole 2ch at 48 kHz.")
    }
    if idle { try require(try !d.isRunningInAProcess, "BlackHole is already in use.") }
    return d
}

func monitorGain(_ monitorDevice: AudioHardwareDevice) throws -> Float {
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeDecibels,
                                             mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
    var db: Float = 0, bytes = UInt32(MemoryLayout<Float>.size)
    if AudioObjectHasProperty(monitorDevice.id, &address) {
        try require(AudioObjectGetPropertyData(monitorDevice.id, &address, 0, nil, &bytes, &db) == 0,
                    "Could not read the monitor master level.")
    }
    return db
}

final class Reader {
    let port: OpaquePointer
    let driver: OpaquePointer
    let rate: Double
    init(_ d: AudioHardwareDevice) throws {
        rate = try d.nominalSampleRate
        guard let raw = cf_port(2, rate, rate, -1, true) else { throw FieldError("Buffer allocation failed.") }
        port = raw
        var status: Int32 = 0
        guard let running = cf_driver(raw, d.id, true, &status) else {
            cf_port_free(raw)
            throw FieldError("Input read failed \(status).")
        }
        driver = running
    }

    deinit { cf_driver_stop(driver); cf_port_free(port) }
    func stereo() -> ArraySlice<Float> {
        var block = [Float](repeating: 0, count: 16384 * 2)
        let count = Int(cf_read(port, &block, 16384, false))
        return block.prefix(count * 2)
    }
    func drain() -> [Float] {
        let block = stereo()
        return stride(from: 0, to: block.count, by: 2).map { block[$0] }
    }
}

func measure(_ samples: [Float], rate: Double, hz: Double) -> Double {
    var x = 0.0, y = 0.0
    let n = samples.count
    for (i, sample) in samples.enumerated() {
        let phase = 2 * Double.pi * Double(i) * hz / rate
        let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n))
        x += cos(phase) * Double(sample) * w
        y += sin(phase) * Double(sample) * w
    }
    return hypot(x, y) * 4 / Double(n)
}

func receive(_ uid: String, name: String, expectedProgram: Double, expectedMonitor: Double,
             monitorHz: Double, checkCapture: Bool) throws {
    try require(uid.hasPrefix("dev.centerfield.input.\(getuid()).") &&
        name == "CenterField Check \(getppid())", "Only an owned probe may initiate this test.")
    guard let bus = try system.devices.first(where: { (try? $0.uid) == uid }) else {
        throw FieldError("Published input missing.")
    }
    let inputName = try bus.name
    try require(name == inputName, "Input name mismatch.")
    let hidden = try bus.isHidden
    let eligible = try bus.canBeDefaultInputDevice
    let channels = try bus.inputStreamConfiguration.reduce(0) { $0 + Int($1.mNumberChannels) }
    let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
    let match = discovery.devices.first { $0.uniqueID == uid && $0.localizedName == inputName }
    print("HAL name=\(inputName) hidden=\(hidden) supportsSystemDefault=\(eligible) channels=\(channels) AVFoundation=\(match != nil)")
    try require(!hidden && match != nil && channels == 2, "The input must be discoverable through AVFoundation.")
    if checkCapture, let match { try CaptureClient().record(match, expected: expectedProgram) }
    let a = try Reader(bus)
    let monitorDevice = try loopback(idle: false)
    let db = try monitorGain(monitorDevice)
    print("BlackHole master gain \(db) dB")
    let b = try Reader(monitorDevice)
    Thread.sleep(forTimeInterval: 0.20)
    _ = a.drain(); _ = b.drain()
    var input = [Float](), monitor = [Float]()
    for _ in 0 ..< 48 {
        Thread.sleep(forTimeInterval: 0.02)
        input += a.drain(); monitor += b.drain()
    }
    func check(_ label: String, _ samples: [Float], _ rate: Double, _ hz: Double, _ amplitude: Double) throws {
        let desired = measure(samples, rate: rate, hz: hz)
        let other = measure(samples, rate: rate, hz: hz == 750 ? 1500 : 750)
        let rms = sqrt(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count))
        let edges = samples.indices.dropFirst().filter { samples[$0 - 1] <= 0 && samples[$0] > 0 }
        let estimate = rate * Double(edges.count - 1) / Double((edges.last ?? 1) - (edges.first ?? 0))
        print(String(format: "RMS %.8f measured Hz %.3f", rms, estimate))
        let rejection = 20 * log10(max(1e-12, other) / max(1e-12, desired))
        print(String(format: "%@ readerPID=%d Hz=%.0f fs=%.0f frames=%d amplitude=%.8f expected=%.8f other=%.9f leakage=%.2f dB",
                     label, getpid(), hz, rate, samples.count, desired, amplitude, other, rejection))
        try require(samples.count > Int(0.75 * rate), "Not enough frames in \(label).")
        try require(abs(desired - amplitude) < amplitude * 0.07, "\(label) level out of tolerance.")
        try require(abs(estimate - hz) < 0.2, "\(label) frequency out of tolerance.")
        try require(rejection < -60, "\(label) signal leakage.")
    }
    try check(inputName, input, a.rate, 750, expectedProgram)
    try check("BlackHole monitor", monitor, b.rate, monitorHz, expectedMonitor * pow(10, Double(db) / 20))
}

func listenToFixture() throws {
    let d = try loopback(idle: false)
    let reviews = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.centerfield.review")
    guard reviews.count == 1, let app = reviews.first, try d.isRunningInAProcess else {
        throw FieldError("Run the isolated review app on the test output first.")
    }
    let owners = try system.processes.filter { p in
        guard (try? p.isRunningOutput) == true else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
        var bytes: UInt32 = 0
        try require(AudioObjectGetPropertyDataSize(p.id, &address, 0, nil, &bytes) == 0,
                    "Cannot verify device ownership.")
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.size)
        guard !ids.isEmpty else { return false }
        try require(AudioObjectGetPropertyData(p.id, &address, 0, nil, &bytes, &ids) == 0,
                    "Cannot read device ownership.")
        return ids.contains(d.id)
    }
    guard !owners.isEmpty, owners.allSatisfy({ (try? $0.pid) == app.processIdentifier }) else {
        throw FieldError("Only the review app can be playing through the test device.")
    }
    let reader = try Reader(d)
    Thread.sleep(forTimeInterval: 0.1)
    _ = reader.drain()
    print("Reading dedicated output from test app PID=\(app.processIdentifier)")
    fflush(nil)
    for i in 0 ..< 32 {
        Thread.sleep(forTimeInterval: 0.10)
        let samples = reader.drain()
        let a = measure(samples, rate: reader.rate, hz: 750)
        let b = measure(samples, rate: reader.rate, hz: 1500)
        print(String(format: "%02d frames=%d A=%.9f B=%.9f", i, samples.count, a, b))
        fflush(nil)
    }
}

func generator(_ hz: Int, parent: pid_t) throws {
    let d = try loopback(idle: false)
    let port = cf_port(2, 48000, 48000, -1, true)!
    defer { cf_port_free(port) }
    var status: Int32 = 0
    guard let driver = cf_driver(port, d.id, false, &status) else { throw FieldError("Tone writer failed \(status).") }
    defer { cf_driver_stop(driver) }
    var block = [Float](repeating: 0, count: 512)
    for f in 0 ..< 256 {
        block[f * 2] = 0.01584893 * Float(sin(2 * Double.pi * Double(f * hz) / 48000))
        block[f * 2 + 1] = block[f * 2]
    }
    // The playback port primes with a full device callback plus three mixer
    // blocks and one interpolation sample. Frames skipped at priming never
    // enter cf_frames. After starvation the old write position is obsolete.
    let lead = UInt64(max(1536, try d.bufferFrameSize + 3 * Int(CFBlock) + 1))
    let deadline = ContinuousClock.now + .seconds(45)
    var queuedUntil: UInt64 = 0
    var underruns: UInt64 = 0
    while getppid() == parent, ContinuousClock.now < deadline {
        let current = cf_underruns(port)
        let played = cf_frames(port)
        if current != underruns {
            queuedUntil = played
            underruns = current
            FileHandle.standardError.write(Data("Test tone \(hz) Hz refilled after underrun \(current)\n".utf8))
        }
        if queuedUntil < played + lead {
            queuedUntil += UInt64(cf_write(port, block, 256))
        } else {
            Thread.sleep(forTimeInterval: 0.002)
        }
    }
}

func child(_ arguments: [String], executable: URL = ownURL) throws -> Process {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    try process.run()
    return process
}

func run(independent: Bool, recovery: Bool, helper: URL?) throws {
    let d = try loopback(idle: true)
    let previousInput = try system.defaultInputDevice?.id
    let previousOutput = try system.defaultOutputDevice?.id
    let apps = ProcessInfo.processInfo.environment["CF_PROBE_WRITERS"].map { URL(fileURLWithPath: $0) }
    let bundles = ["dev.centerfield.probe.Signal750", "dev.centerfield.probe.Signal1500"]
    let first = FieldSource(name: "Signal A", kind: independent ? .application(bundles[0]) : .tone(750))
    let second = FieldSource(name: "Signal B", kind: independent ? .application(bundles[1]) : .tone(1500))
    let live = Destination(name: "CenterField Check \(getpid())")
    let monitor = try Destination(name: "Monitor", deviceUID: d.uid)
    var field = Field(sources: [first, second], outputs: [live, monitor], headphoneID: monitor.id)
    field.connect(first.id, to: live.id, gainDB: -3)
    field.connect(second.id, to: monitor.id, gainDB: -6)
    if independent { field.connect(first.id, to: monitor.id, gainDB: -60) }
    var writers = [Process]()
    defer { for writer in writers where writer.isRunning { writer.terminate(); writer.waitUntilExit() } }
    func launchWriter(_ hz: Int) throws -> Process {
        let url = apps?.appendingPathComponent("Signal\(hz).app/Contents/MacOS/Signal\(hz)") ?? ownURL
        let p = try child(["tone", String(hz), String(getpid())], executable: url)
        for _ in 0 ..< 200 {
            if let obj = try system.process(for: p.processIdentifier), (try? obj.isRunningOutput) == true {
                let entry = try Inventory.read().processes.first { $0.pid == p.processIdentifier }
                print("Synthetic source \(hz) Hz pid=\(p.processIdentifier) object=\(obj.id) bundle=\(entry?.bundleID ?? "none")")
                return p
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        if p.isRunning { p.terminate(); p.waitUntilExit() }
        throw FieldError("Missing controlled client.")
    }
    if independent {
        writers.append(try launchWriter(750))
        writers.append(try launchWriter(1500))
    }
    func discovery() throws -> Inventory {
        var inv = try Inventory.read()
        if apps != nil && independent {
            // Use ordinary app discovery. Only the two writers this run started
            // may be captured, including during a disconnect and relaunch.
            for (i, writer) in writers.enumerated() {
                let ids = inv.processes.filter { $0.bundleID == bundles[i] }.map(\.pid)
                try require(ids == (writer.isRunning ? [writer.processIdentifier] : []),
                            "Unexpected process identity for \(bundles[i]).")
            }
            return inv
        }
        // A plain CLI invocation has two copies of the same unbundled writer.
        // Give only those processes distinct identifiers for the resolver.
        inv.processes = inv.processes.compactMap { entry in
            guard let i = writers.firstIndex(where: { $0.isRunning && $0.processIdentifier == entry.pid }) else { return nil }
            return AudioProcessSummary(id: entry.id, pid: entry.pid, name: entry.name,
                                       bundleID: bundles[i], isRunningOutput: entry.isRunningOutput)
        }
        return inv
    }
    let inventory = try discovery()
    print("Engine PID \(getpid()), \(independent ? "two application taps" : "internal test tones")")
    let session = try StudioSession(field, inventory: inventory, carrier: d.id, helper: helper)
    defer { session.stop() }
    Thread.sleep(forTimeInterval: 0.5)
    let peaks = session.levels().peaks
    print("Input peaks", peaks[first.id] ?? 0, peaks[second.id] ?? 0, "Output peaks", peaks[live.id] ?? 0, peaks[monitor.id] ?? 0)
    fflush(nil)
    func verify(_ stage: String, frequency: Int = 1500, levelDB: Double = -6, capture: Bool = false) throws {
        print("Measuring \(stage)")
        fflush(nil)
        let expected = 0.01584893 * pow(10, levelDB / 20)
        let reader = try child(["receive", live.uid, live.name, "0.011220185", String(expected),
                                String(frequency), capture ? "capture" : "hal"])
        reader.waitUntilExit()
        try require(reader.terminationStatus == 0, "Independent reader failed at \(stage).")
    }
    try verify("original program and monitor", capture: true)
    let levels = session.levels()
    print("blocks=\(levels.blocks) late=\(levels.late) underruns=\(levels.underruns) overruns=\(levels.overruns) consumed=\(levels.consumed.values.sorted())")
    print("Mixer real-time policy active=\(levels.realtime)")
    try require(levels.streamFaults.isEmpty, "Playback fault on \(levels.streamFaults.keys.map(field.name))")
    try require(session.healthy, "Publisher exited early.")
    if recovery {
        let publisher = session.publisherPID(live.id)
        try session.adjust(field, listening: .source(second.id))
        try verify("source cue", levelDB: -12)
        try session.adjust(field, listening: .path(field.paths[1].id))
        try verify("processed cue", levelDB: -18)
        try session.adjust(field, listening: .output(live.id))
        try verify("program cue", frequency: 750, levelDB: -15)
        try session.adjust(field)
        try verify("released cue")
        try require(session.publisherPID(live.id) == publisher, "Listening interrupted publication.")
        print("All cue positions verified. Publisher PID unchanged.")
        writers[0].terminate()
        writers[0].waitUntilExit()
        try session.reconcile(field, inventory: discovery())
        Thread.sleep(forTimeInterval: 0.15)
        let idle = session.levels()
        print("Source A removed, program=\(idle.peaks[live.id] ?? -1), B monitor=\(idle.peaks[monitor.id] ?? -1)")
        try require(idle.peaks[live.id] == 0 && (idle.peaks[monitor.id] ?? 0) > 0.007, "Lost-source isolation failed.")
        writers[1].terminate()
        writers[1].waitUntilExit()
        try session.reconcile(field, inventory: discovery())
        Thread.sleep(forTimeInterval: 0.15)
        let silent = session.levels()
        try require(silent.peaks[live.id] == 0 && silent.peaks[monitor.id] == 0, "Lost-source fallback detected.")
        print("Both absent, zero signal, publisher retained=\(session.healthy)")
        writers[0] = try launchWriter(750)
        writers[1] = try launchWriter(1500)
        try session.reconcile(field, inventory: discovery())
        Thread.sleep(forTimeInterval: 0.25)
        let returned = session.levels()
        try require((returned.peaks[live.id] ?? 0) > 0.011 && (returned.peaks[monitor.id] ?? 0) > 0.007,
                    "Inputs failed to reconnect.")
        guard let old = session.publisherPID(live.id) else { throw FieldError("Missing owned relay") }
        try require(kill(old, SIGTERM) == 0, "Unable to interrupt the owned test helper.")
        for _ in 0 ..< 100 {
            if !session.healthy { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        try require(!session.healthy, "Helper exit not detected.")
        try require(try session.recoverPublisherIfNeeded(discover: discovery), "Helper recovery was skipped.")
        try require(try !session.recoverPublisherIfNeeded(discover: discovery), "A healthy helper was restarted.")
        guard let new = session.publisherPID(live.id) else { throw FieldError("Publisher did not restart.") }
        try require(new != old, "Stale relay.")
        print("Recovered same UID after publisher exit, old PID=\(old), new PID=\(new)")
        Thread.sleep(forTimeInterval: 0.35)
        try verify("after recovery", capture: true)
        let final = session.levels()
        print("After reconnect blocks=\(final.blocks) late=\(final.late) underruns=\(final.underruns) overruns=\(final.overruns)")
        try require(final.underruns == 0 && final.overruns == 0,
                    "Stream starvation during reconnection on \(final.streamFaults.keys.map(field.name))")
    }
    session.stop()
    for _ in 0 ..< 100 {
        if try !system.devices.contains(where: { (try? $0.uid) == live.uid }) { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    try require(try !system.devices.contains { (try? $0.uid) == live.uid }, "Orphaned input.")
    try require(try previousInput == system.defaultInputDevice?.id && previousOutput == system.defaultOutputDevice?.id,
                "Default audio devices changed.")
    print("PASS · temporary input removed, defaults unchanged")
}

do {
    switch args.dropFirst().first {
    case "room": try checkRoom()
    case "arrival": try checkArrival()
    case "ticks": try checkTicks()
    case "outputs": try listRealOutputs()
    case "heard" where args.count >= 3:
        try checkHeard(args[2], trials: args.count > 3 ? Int(args[3]) ?? 4 : 4, gainDB: args.count > 4 ? Float(args[4]) ?? -12 : -12)
    case "audible" where args.count >= 3:
        try checkAudible(args[2], seconds: args.count > 3 ? Int(args[3]) ?? 12 : 12, gainDB: args.count > 4 ? Float(args[4]) ?? -12 : -12)
    case "seat" where args.count >= 3: try checkSeat(Array(args[2...].prefix(2)))
    case "follow" where args.count == 3: try checkFollow(args[2])
    case "ear" where args.count == 4: try recordEar(seconds: Double(args[2]) ?? 10, to: args[3])
    case "theater" where args.count >= 3: try checkTheater(sink: args[2], seconds: args.count > 3 ? Int(args[3]) ?? 20 : 20)
    case "channels" where args.count >= 4: try checkChannels(seconds: Int(args[2]) ?? 20, sends: Array(args[3...]))
    case "survey" where args.count >= 3:
        // The last word may be a number of rounds.
        let rounds = args.count > 3 ? Int(args[args.count - 1]) : nil
        try checkSurvey(Array((rounds == nil ? args[2...] : args[2 ..< args.count - 1]).prefix(2)), rounds: rounds ?? 6)
    case "monitor": try listenToFixture()
    case "two-inputs", "two-inputs-built-in":
        try checkContinuousPublication(builtIn: args[1] == "two-inputs-built-in",
                                       helper: args.count == 3 ? URL(fileURLWithPath: args[2]) : nil)
    case "continuous-reader" where args.count == 4:
        try continuouslyRead([args[2], args[3]])
    case "live", "clients", "recovery":
        try run(independent: args[1] != "live", recovery: args[1] == "recovery", helper: args.count == 3 ? URL(fileURLWithPath: args[2]) : nil)
    case "receive" where args.count == 8:
        guard let expected = Double(args[4]), let monitor = Double(args[5]), let frequency = Double(args[6]) else {
            throw FieldError("Invalid reference levels.")
        }
        try receive(args[2], name: args[3], expectedProgram: expected, expectedMonitor: monitor,
                    monitorHz: frequency, checkCapture: args[7] == "capture")
    case "tone" where args.count == 4:
        guard let hz = Int(args[2]), [750, 1500].contains(hz), let pid = Int32(args[3]), pid == getppid() else {
            throw FieldError("Invalid test writer arguments.")
        }
        try generator(hz, parent: pid)
    default: throw FieldError("Use CenterFieldProbe room, arrival, ticks, outputs, audible <output>, heard <output>, seat <output> [output], follow <saved room>, ear <seconds> <file>, theater <quiet output> [seconds], channels <seconds> [from=<pass-through device>] <output=position,position+delay ms>..., survey <output> [output] [rounds], live, clients, recovery, two-inputs or two-inputs-built-in.")
    }
} catch {
    FileHandle.standardError.write(Data("FAIL · \(error.localizedDescription)\n".utf8))
    exit(1)
}
