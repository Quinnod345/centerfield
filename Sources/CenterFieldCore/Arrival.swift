import CenterFieldDSP
import Foundation

/// How a new connection reaches its output. The mixer and the desk read the
/// same numbers, so the sound lands when the light does.
public struct Arrival: Equatable, Sendable {
    /// The shortest crossing of a new connection. A wired output would
    /// otherwise sound before anyone could see the cable light up.
    public static let floor = 0.16
    /// The shortest crossing once sound is flowing.
    public static let glance = 0.06
    /// A returning plug climbs back into its socket before sound lands.
    public static let reseat = 0.2
    /// The fade that follows the hold, in seconds.
    public static let ramp = 0.02

    /// System uptime when the mixer accepted the connection.
    public var started: TimeInterval
    public var lead: Double
    /// Device and applied delay of the output, in seconds.
    public var latency: Double

    public init(started: TimeInterval, latency: Double, lead: Double = 0) {
        self.started = started
        self.latency = max(0, latency.isFinite ? latency : 0)
        self.lead = max(0, lead)
    }

    /// From the commit until sound comes out of the output.
    public var wait: Double { max(lead + Self.floor, latency) }
    public var landing: TimeInterval { started + wait }
    /// The light leaves the source this long before it lands.
    public var crossing: Double { max(Self.floor, latency) }
    /// Silence added by the mixer. The output's own delay supplies the rest.
    public var hold: Double { wait - latency }
    public var holdFrames: Int32 { Int32((hold * 48_000).rounded()) }

    /// Position of the light along the cable, from 0 at the source to 1.
    public func front(at time: TimeInterval) -> Double {
        min(1, max(0, 1 - (landing - time) / crossing))
    }

    /// How long a change in level takes to cross a cable in steady state.
    public static func transit(latency: Double) -> Double { max(glance, latency.isFinite ? latency : 0) }
}

extension Inventory {
    /// Seconds from the mixer to the listener for this output: the way
    /// through the mixer and the device, plus the earliest applied speaker delay.
    public func outputDelay(_ output: Destination, in field: Field) -> Double {
        guard !output.isVirtual else { return 0 }
        return pathDelay(output, in: field) + max(0, output.timings?.map(\.delayMS).min() ?? 0) / 1_000
    }

    /// Seconds from a mixer frame until that sample leaves this output's
    /// device: what the mixer keeps in hand, then the reported device delay.
    public func pathDelay(_ output: Destination, in field: Field) -> Double {
        guard !output.isVirtual else { return 0 }
        let hardware = device(for: output)
        let reported = hardware?.latencyMS ?? (hardware?.isAirPlay == true ? 2_500 : 0)
        return max(0, reported) / 1_000 + held(for: output, in: field)
    }

    /// Seconds of sound the mixer holds for this output before its device
    /// takes them. Speakers in the room share one clock and one amount.
    func held(for output: Destination, in field: Field) -> Double {
        guard let hardware = device(for: output) else { return 0 }
        let group = field.room?.outputIDs ?? []
        if group.contains(output.id) {
            let members = field.monitors.filter { group.contains($0.id) }.compactMap { device(for: $0) }
            if let policy = try? RoomClockPolicy(members) { return policy.buffer / Double(CFSampleRate) }
        }
        let need = UInt32(RoomClockPolicy.packet(hardware).rounded(.up)) + 1
        return Double(cf_playback_reserve(need)) / Double(CFSampleRate)
    }
}
