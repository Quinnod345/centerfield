import CenterFieldCore
import Foundation

/// The plot shows just the high-pass stage. Gain, mute and other sends are independent.
struct HighPassResponse {
    private let b0, a1, a2: Double
    private static let rate = 48_000.0

    init(cutoff: Float) {
        guard cutoff > 0 else { b0 = 0; a1 = 0; a2 = 0; return }
        // Use the same Float coefficients as Curve in Mix.cpp. Rounding matters
        // near the low end, especially for the values below a typical crossover.
        let k = tan(.pi * Double(cutoff) / Self.rate)
        let s = 1 / (1 + sqrt(2) * k + k * k)
        b0 = Double(Float(s))
        a1 = Double(Float(2 * (k * k - 1) * s))
        a2 = Double(Float((1 - sqrt(2) * k + k * k) * s))
    }

    func decibels(at hz: Double) -> Double {
        guard b0 > 0 else { return 0 }
        guard hz > 0 else { return -.infinity }
        // Evaluate H(z) at the point on the unit circle for this frequency.
        // The two identical stages square the first stage's magnitude.
        let w = 2 * Double.pi * hz / Self.rate
        let cosine = cos(w)
        let numerator = 2 * b0 * (1 - cosine)
        let re = (1 + a2) * cosine + a1
        let im = (1 - a2) * sin(w)
        return 20 * log10(numerator * numerator / max(Double.leastNormalMagnitude, re * re + im * im))
    }
}

/// A logarithmic ruler with room for a hard-left bypass and the flat part of
/// the curve above the highest cutoff. The mini display uses the same ruler.
struct FilterScale: Equatable {
    let maximum: Float
    private var span: Double { log1p(Double(maximum) * 1.6 / 20) }

    func fraction(_ hz: Double) -> Double { log1p(max(0, hz) / 20) / span }
    func frequency(_ fraction: Double) -> Double { 20 * expm1(min(1, max(0, fraction)) * span) }
    func cutoff(_ fraction: Double) -> Float { min(maximum, Float(frequency(fraction).rounded())) }

    var marks: [Int] {
        if maximum > 300 { return [20, 50, 100, 200, 500, 1000, 2000] }
        return [20, 40, 60, 80, 100, 150, 200, Int(maximum)]
    }
}

enum FilterTarget: Hashable {
    case path(UUID)
    case center(UUID)
    case send(output: UUID, id: UUID)

    var scale: FilterScale {
        switch self {
        case .path: .init(maximum: 2000)
        case .center: .init(maximum: 300)
        case .send: .init(maximum: ChannelSendSet.highPassRange.upperBound)
        }
    }

    var initial: Float {
        if case .center = self { return 120 }
        return 100
    }

    func value(in field: Field) -> Float? {
        switch self {
        case .path(let id): return field.path(id)?.highPassHz
        case .center(let id):
            guard let output = field.output(id), field.speakerLayout(output).center != nil else { return nil }
            return output.settings.centerBassGuardHz
        case .send(let output, let id):
            return field.output(output)?.settings.channelSends.sends.first { $0.id == id }?.highPassHz
        }
    }

    func isSilent(in field: Field) -> Bool {
        switch self {
        case .path(let id):
            guard let path = field.path(id) else { return true }
            return path.muted || path.gainDB <= -60 || path.mapping?.isEmpty == true
        case .send(let output, let id):
            guard let send = field.output(output)?.settings.channelSends.sends.first(where: { $0.id == id }) else { return true }
            return send.linearGain == 0
        case .center: return false
        }
    }

    func title(in field: Field) -> String {
        switch self {
        case .path(let id):
            guard let path = field.path(id) else { return "" }
            return "\(field.name(path.from)) → \(field.name(path.to))"
        case .center: return "Center bass filter"
        case .send(let output, let id):
            guard let d = field.output(output),
                  let send = d.settings.channelSends.sends.first(where: { $0.id == id }) else { return "" }
            return "\(field.speakerName(d.id, send.sourceChannel)) → \(field.speakerName(d.id, send.destinationChannel))"
        }
    }

    func write(_ hz: Float, in field: inout Field) {
        switch self {
        case .path(let id):
            guard let i = field.paths.firstIndex(where: { $0.id == id }) else { return }
            field.paths[i].highPassHz = hz
        case .center(let id):
            guard let i = field.outputs.firstIndex(where: { $0.id == id }) else { return }
            field.outputs[i].settings.centerBassGuardHz = hz
        case .send(let output, let id):
            guard let i = field.outputs.firstIndex(where: { $0.id == output }),
                  let j = field.outputs[i].settings.channelSends.sends.firstIndex(where: { $0.id == id }) else { return }
            field.outputs[i].settings.channelSends.sends[j].highPassHz = hz
        }
    }
}

extension CenterFieldViewModel {
    func setFilter(_ target: FilterTarget, to hz: Float, gesture: UUID? = nil) {
        guard hz.isFinite, let old = target.value(in: field) else { return }
        let value = min(target.scale.maximum, max(0, hz.rounded()))
        guard value != old else { return }
        if value == 0 { lastCutoff[target] = old }
        change(gesture: gesture) { target.write(value, in: &$0) }
    }

    /// The cutoff a bypassed filter comes back to, and where its outline waits.
    func restingCutoff(_ target: FilterTarget) -> Float { lastCutoff[target] ?? target.initial }

    func toggleFilter(_ target: FilterTarget) {
        guard let hz = target.value(in: field) else { return }
        setFilter(target, to: hz > 0 ? 0 : restingCutoff(target))
    }
}
