import CenterFieldDSP
import Foundation

public enum EQShape: String, CaseIterable, Codable, Hashable, Sendable {
    case lowShelf, bell, highShelf, lowCut, highCut, notch, bandPass
    public var title: String {
        switch self {
        case .lowShelf: "Low shelf"
        case .bell: "Bell"
        case .highShelf: "High shelf"
        case .lowCut: "Low cut"
        case .highCut: "High cut"
        case .notch: "Notch"
        case .bandPass: "Band pass"
        }
    }
    public var hasGain: Bool { self == .bell || self == .lowShelf || self == .highShelf }
}

public struct EQBand: Codable, Hashable, Sendable {
    public var shape: EQShape
    public var frequency: Double
    public var gainDB: Double
    public var q: Double
    public var enabled: Bool
    public static let frequencies = 20.0...20_000
    public static let gains = -18.0...18
    public static let qualities = 0.2...16.0

    public init(_ shape: EQShape, _ frequency: Double, _ gainDB: Double = 0, _ q: Double = 0.70710678, enabled: Bool = true) {
        self.shape = shape
        self.frequency = frequency
        self.gainDB = gainDB
        self.q = q
        self.enabled = enabled
    }

    public var active: Bool { enabled && (!shape.hasGain || gainDB != 0) }
    public var valid: Bool {
        Self.frequencies.contains(frequency) && Self.gains.contains(gainDB) && Self.qualities.contains(q)
    }

    /// Normalize the biquad once and use the exact same coefficients in the
    /// display and mixer. Q controls the shelf transition as well as peaks.
    var coefficients: CFCoefficients { coefficients(rate: Double(CFSampleRate)) }
    func coefficients(rate: Double) -> CFCoefficients {
        let w = 2 * Double.pi * min(frequency / rate, 0.499)
        let c = cos(w), alpha = sin(w) / (2 * q)
        let a = pow(10, gainDB / 40), b = 2 * sqrt(a) * alpha
        let p = a + 1, m = a - 1
        func section(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) -> CFCoefficients {
            .init(b0: b0/a0, b1: b1/a0, b2: b2/a0, a1: a1/a0, a2: a2/a0)
        }
        switch shape {
        case .bell:
            return section(1 + alpha*a, -2*c, 1 - alpha*a, 1 + alpha/a, -2*c, 1 - alpha/a)
        case .lowShelf:
            return section(a*(p - m*c + b), 2*a*(m - p*c), a*(p - m*c - b),
                           p + m*c + b, -2*(m + p*c), p + m*c - b)
        case .highShelf:
            return section(a*(p + m*c + b), -2*a*(m + p*c), a*(p + m*c - b),
                           p - m*c + b, 2*(m - p*c), p - m*c - b)
        case .lowCut:
            return section((1+c)/2, -(1+c), (1+c)/2, 1+alpha, -2*c, 1-alpha)
        case .highCut:
            return section((1-c)/2, 1-c, (1-c)/2, 1+alpha, -2*c, 1-alpha)
        case .notch:
            return section(1, -2*c, 1, 1+alpha, -2*c, 1-alpha)
        case .bandPass:
            return section(alpha, 0, -alpha, 1+alpha, -2*c, 1-alpha)
        }
    }
}

public struct Equalizer: Codable, Hashable, Sendable {
    public static let bandCount = Int(CFEQBands)
    public static let centers: [Double] = [55, 125, 300, 700, 1_600, 3_500, 7_000, 13_000]
    public static let preampRange = -24.0...12
    public var bands: [EQBand]
    public var preampDB: Double
    public var bypassed: Bool

    public init(_ custom: [EQBand] = [], preampDB: Double = 0, bypassed: Bool = false) {
        self.preampDB = preampDB
        self.bypassed = bypassed
        var points = Array(custom.prefix(Self.bandCount))
        // Keep spare handles in the largest gaps. A one-band preset shouldn't
        // hide an editable band underneath another one.
        var rest = Self.centers
        while points.count < Self.bandCount {
            func distance(_ hz: Double) -> Double {
                points.map { abs(log($0.frequency / hz)) }.min() ?? 0
            }
            let hz = rest.max { distance($0) < distance($1) }!
            rest.removeAll { $0 == hz }
            let shape: EQShape = hz == Self.centers.first ? .lowShelf : hz == Self.centers.last ? .highShelf : .bell
            points.append(.init(shape, hz, 0, shape == .bell ? 1 : 0.70710678))
        }
        bands = points.sorted { $0.frequency < $1.frequency }
    }

    public static let flat = Equalizer()
    public var valid: Bool {
        Self.preampRange.contains(preampDB) && bands.count == Self.bandCount && bands.allSatisfy(\.valid)
    }
    public var activeCount: Int { bands.filter(\.active).count }
    public var active: Bool { !bypassed && (preampDB != 0 || bands.contains(where: \.active)) }
    public var stored: Self? { self == .flat ? nil : self }
    public func response() -> EqualizerResponse { EqualizerResponse(self) }
}

public struct EqualizerResponse: Sendable {
    private let sections: [CFCoefficients]
    private let base: Double

    public init(_ eq: Equalizer) {
        base = eq.bypassed ? 0 : eq.preampDB
        sections = eq.bypassed ? [] : eq.bands.filter(\.active).map(\.coefficients)
    }

    public func decibels(at hz: Double) -> Double {
        let w = 2 * Double.pi * hz / Double(CFSampleRate)
        let x = cos(w), y = sin(w)
        var result = base
        for p in sections {
            let top = hypot((p.b0 + p.b2) * x + p.b1, (p.b0 - p.b2) * y)
            let bottom = hypot((1 + p.a2) * x + p.a1, (1 - p.a2) * y)
            result += 20 * log10(max(1e-12, top) / max(1e-12, bottom))
        }
        return result
    }
}

extension Optional where Wrapped == Equalizer {
    func send(to plan: OpaquePointer, stage: Int32, slot: Int32, index: Int32 = 0, owner: UInt64) {
        guard let eq = self, eq.active else {
            cf_equalizer(plan, stage, slot, index, owner, 0, 1, nil, 0)
            return
        }
        let sections = eq.bands.filter(\.active).map(\.coefficients)
        let revision = UInt64(bitPattern: Int64(eq.hashValue)) | 1
        sections.withUnsafeBufferPointer {
            cf_equalizer(plan, stage, slot, index, owner, revision, Float(pow(10, eq.preampDB / 20)),
                         $0.baseAddress, Int32($0.count))
        }
    }
}
