import CenterFieldCore
import CenterFieldDSP
import CoreAudio
import Foundation

private func busName(_ index: Int, _ owner: pid_t) -> String {
    "CenterField Check \(owner) • \(index + 1)"
}

/// Use exactly one reader per input throughout all cue changes. Check short
/// successive windows, including the transitions. A full-run FFT could mask a gap.
func continuouslyRead(_ uids: [String]) throws {
    let owner = getppid()
    let devices = try AudioHardwareSystem.shared.devices
    try require(Set(uids).count == 2, "Expected two distinct program inputs.")
    let readers = try uids.enumerated().map { index, uid in
        guard uid.hasPrefix("dev.centerfield.input.\(getuid())."),
              let device = devices.first(where: { (try? $0.uid) == uid }),
              try device.name == busName(index, owner), try !device.isHidden,
              try device.inputStreamConfiguration.reduce(0, { $0 + $1.mNumberChannels }) == 2 else {
            throw FieldError("Cannot select the current probe's stereo input.")
        }
        return try Reader(device)
    }
    // Drain the rings during device startup too. At high sample rates the
    // hardware can deliver more than a full ring in a single warmup interval.
    for _ in 0 ..< 20 {
        Thread.sleep(forTimeInterval: 0.02)
        for reader in readers { _ = reader.stereo() }
    }
    var samples = [[Float]](repeating: [], count: readers.count)
    let start = ProcessInfo.processInfo.systemUptime
    FileHandle.standardOutput.write(Data([1]))
    while ProcessInfo.processInfo.systemUptime - start < 4 {
        Thread.sleep(forTimeInterval: 0.02)
        for (i, reader) in readers.enumerated() {
            samples[i].append(contentsOf: reader.stereo())
        }
    }
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    for (i, reader) in readers.enumerated() {
        let hz = i == 0 ? 750.0 : 1500.0
        let reference = 0.01584893 * pow(10, (i == 0 ? -3.0 : -6.0) / 20)
        let frames = samples[i].count / 2
        try require(abs(Double(frames) / reader.rate - elapsed) < 0.05 && cf_overruns(reader.port) == 0,
                    "Discontinuous stream for input \(i + 1), \(frames) frames at \(reader.rate) Hz in \(elapsed) s, \(cf_overruns(reader.port)) overruns.")
        let width = Int(reader.rate / 50)
        var peakError = 0.0, worstLeak = -Double.infinity
        var difference: Float = 0
        var left = [Float]()
        for frame in 0 ..< frames {
            let a = samples[i][2 * frame], b = samples[i][2 * frame + 1]
            try require(a.isFinite && b.isFinite, "Non-finite sample.")
            difference = max(difference, abs(a - b))
            left.append(a)
        }
        for window in 0 ..< frames / width {
            let block = Array(left[window * width ..< (window + 1) * width])
            let level = measure(block, rate: reader.rate, hz: hz)
            let other = measure(block, rate: reader.rate, hz: hz == 750 ? 1500 : 750)
            peakError = max(peakError, abs(level - reference) / reference)
            worstLeak = max(worstLeak, 20 * log10(max(1e-12, other) / max(level, 1e-12)))
        }
        let crossings = left.indices.dropFirst().filter { left[$0 - 1] <= 0 && left[$0] > 0 }
        let period = reader.rate / hz
        let jitter = zip(crossings, crossings.dropFirst()).map { abs(Double($1 - $0) - period) }.max() ?? .infinity
        print(String(format: "reader=%d bus=%d hz=%.0f fs=%.0f frames=%d windows=%d maxError=%.5f%% leakage=%.2f dB channelDiff=%.8f periodError=%.3f frames",
                     getpid(), i + 1, hz, reader.rate, frames, frames / width, peakError * 100, worstLeak, difference, jitter))
        try require(peakError < 0.01 && worstLeak < -60 && difference < 1e-6 && jitter <= 1.05,
                    "Program continuity failed at input \(i + 1).")
    }
}

func checkContinuousPublication(builtIn: Bool, helper: URL?) throws {
    let monitorDevice = try loopback(idle: true)
    let hardware = AudioHardwareSystem.shared
    let beforeIn = try hardware.defaultInputDevice?.id
    let beforeOut = try hardware.defaultOutputDevice?.id
    if builtIn {
        guard let clock = try hardware.defaultOutputDevice,
              try clock.transportType == kAudioDeviceTransportTypeBuiltIn,
              try !clock.isRunningInAProcess else {
            throw FieldError("Clock test requires an idle built-in default output.")
        }
        print("Built-in clock at \(try clock.nominalSampleRate) Hz, muted relay taps only.")
    }
    let sources = [FieldSource(name: "A", kind: .tone(750)), FieldSource(name: "B", kind: .tone(1500))]
    let buses = (0 ..< 2).map { Destination(name: busName($0, getpid())) }
    let monitor = try Destination(name: "Monitor", deviceUID: monitorDevice.uid)
    var f = Field(sources: sources, outputs: buses + [monitor], headphoneID: monitor.id)
    f.connect(sources[0].id, to: buses[0].id, gainDB: -3)
    f.connect(sources[1].id, to: buses[1].id, gainDB: -6)
    f.connect(buses[0].id, to: monitor.id, gainDB: -9)
    let engine = try StudioSession(f, inventory: Inventory.read(), carrier: builtIn ? nil : monitorDevice.id, helper: helper)
    defer { engine.stop() }
    func measureCues() throws {
        let pids = buses.compactMap { engine.publisherPID($0.id) }
        try require(Set(pids).count == 2, "Expected one publisher per named input.")
        let client = Process(), pipe = Pipe()
        client.executableURL = ownURL
        client.arguments = ["continuous-reader"] + buses.map(\.uid)
        client.standardOutput = pipe
        try client.run()
        defer { if client.isRunning { client.terminate(); client.waitUntilExit() } }
        let output = pipe.fileHandleForReading
        try require(try output.read(upToCount: 1) == Data([1]), "Continuous reader failed to start.")
        let start = ProcessInfo.processInfo.systemUptime
        let points: [ListenPoint?] = [.source(sources[1].id), .path(f.paths[1].id), .output(buses[0].id), nil]
        Thread.sleep(forTimeInterval: 0.25)
        for _ in 0 ..< 3 {
            for point in points {
                try engine.adjust(f, listening: point)
                Thread.sleep(forTimeInterval: 0.24)
                try require(engine.healthy && pids == buses.compactMap { engine.publisherPID($0.id) } && client.isRunning,
                            "Reader or publisher restarted while moving the cue.")
            }
        }
        try require(ProcessInfo.processInfo.systemUptime - start < 3.8, "Cue run exceeded the recording interval.")
        client.waitUntilExit()
        print(String(decoding: output.readDataToEndOfFile(), as: UTF8.self), terminator: "")
        try require(client.terminationStatus == 0, "Continuous reader failed.")
        let levels = engine.levels()
        print("12 cue changes, blocks=\(levels.blocks) late=\(levels.late) underruns=\(levels.underruns) overruns=\(levels.overruns)")
        try require(levels.underruns == 0 && levels.overruns == 0, "Stream starvation during cue changes.")
    }
    try measureCues()

    guard let first = engine.publisherPID(buses[0].id), let second = engine.publisherPID(buses[1].id) else {
        throw FieldError("Publishers unavailable before restart.")
    }
    // Interrupt only this session's second child. The first must retain both
    // its published device and its process identity during recovery.
    func lookup(_ uid: String) throws -> AudioObjectID? {
        try hardware.devices.first(where: { (try? $0.uid) == uid })?.id
    }
    let original = try lookup(buses[0].uid)
    try require(original != nil && kill(second, SIGTERM) == 0, "Could not interrupt the test publisher.")
    for _ in 0 ..< 100 {
        if !engine.healthy { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    try require(try engine.recoverPublisherIfNeeded(), "Failed to detect missing publisher.")
    let after = try lookup(buses[0].uid)
    try require(engine.publisherPID(buses[0].id) == first && after == original &&
                engine.publisherPID(buses[1].id) != second, "Wrong publisher was replaced.")
    print("Replaced publisher 2, retained publisher 1 and its original HAL device")
    try measureCues()
    engine.stop()
    let ids = Set(buses.map(\.uid))
    for _ in 0 ..< 100 {
        if try !hardware.devices.contains(where: { ids.contains((try? $0.uid) ?? "") }) { break }
        Thread.sleep(forTimeInterval: 0.02)
    }
    try require(try !hardware.devices.contains { ids.contains((try? $0.uid) ?? "") }, "Temporary inputs still present.")
    try require(try hardware.defaultInputDevice?.id == beforeIn && hardware.defaultOutputDevice?.id == beforeOut,
                "Audio defaults changed.")
    print("PASS · continuous clients before and after recovery, two inputs, defaults preserved")
}
