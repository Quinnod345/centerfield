import AppKit
import SwiftUI
import CenterFieldCore

enum Ink {
    static let accent = Color(red: 1, green: 0.468, blue: 0.242)
    static let bright = Color(red: 1, green: 0.69, blue: 0.48)
    static let paper = Color(white: 0.945)
    static let label = Color(red: 0.72, green: 0.735, blue: 0.75)
    static let secondary = Color(red: 0.59, green: 0.61, blue: 0.63)
    static let dark = Color(red: 0.088, green: 0.092, blue: 0.104)
    static let slab = Color(red: 0.159, green: 0.165, blue: 0.18)
    static let seam = Color.black.opacity(0.68)
    static let shine = Color.white.opacity(0.09)
    static func mono(_ size: CGFloat = 10, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func db(_ gain: Float) -> String {
        if gain <= -60 { return "−∞" }
        if abs(gain) < 0.05 { return "0.0" }
        return String(format: "%+.1f", gain).replacingOccurrences(of: "-", with: "−")
    }

    static func hz(_ hz: Float) -> String {
        hz < 1 ? "Off" : "\(Int(hz.rounded())) Hz"
    }

    static func meter(_ peak: Float) -> CGFloat {
        min(1, max(0, 1 + CGFloat(20 * log10(max(peak, 0.00001))) / 58))
    }
}

struct LabelPlate: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .semibold))
            .tracking(1.25).foregroundStyle(Ink.secondary)
    }
}

struct DividerLine: View {
    var body: some View {
        VStack(spacing: 0) {
            Ink.seam.frame(height: 1)
            Ink.shine.frame(height: 0.65)
        }
    }
}

struct VerticalRule: View {
    var body: some View {
        HStack(spacing: 0) {
            Ink.seam.frame(width: 1)
            Ink.shine.frame(width: 0.65)
        }.frame(height: 28)
    }
}

struct Surface: View {
    var radius: CGFloat = 14
    var selected = false
    var raised = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(colors: [Ink.slab.mix(with: .white, by: raised ? 0.072 : 0.032),
                                           Ink.slab.mix(with: .black, by: raised ? 0.02 : 0.13)],
                                  startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.19), .white.opacity(0.056),
                                                                .white.opacity(0.095)],
                startPoint: .top, endPoint: .bottom), lineWidth: 0.85))
            .overlay(shape.stroke(Ink.seam, lineWidth: 1).padding(-0.5))
            .overlay(shape.strokeBorder(Ink.accent.opacity(selected ? 0.86 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(0.34), radius: 2.5, y: 2.5)
            .shadow(color: .black.opacity(0.16), radius: 9, y: 6)
    }
}

struct Recess: View {
    var radius: CGFloat = 8
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(colors: [.black.opacity(0.58), .black.opacity(0.27)],
                                  startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(.black.opacity(0.64), lineWidth: 1))
            .background(shape.fill(.white.opacity(0.12)).offset(y: 0.8))
    }
}

struct TactileButton: ButtonStyle {
    var primary = false
    var quiet = false
    var height: CGFloat = 30
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 12).frame(height: height)
            .foregroundStyle(primary ? Color.black.opacity(0.88) : Ink.paper)
            .background {
                if primary {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [Ink.accent.mix(with: .white, by: 0.16), Ink.accent],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.28), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 2)
                } else if !quiet { Surface(radius: 8, raised: true) }
            }
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.white.opacity(over && enabled && !configuration.isPressed ? 0.065 : 0)))
            .contentShape(.rect).onHover { over = $0 }.opacity(!enabled ? 0.42 : configuration.isPressed ? 0.78 : 1)
            .offset(y: configuration.isPressed && !reduced ? 0.8 : 0)
            .animation(reduced ? nil : DeskMotion.press, value: configuration.isPressed)
    }
}

struct ToolButton: View {
    let symbol: String
    let label: String
    var lit = false
    var size: CGFloat = 28
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) var enabled
    init(_ symbol: String, _ label: String, lit: Bool = false, size: CGFloat = 28, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.lit = lit; self.size = size; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(lit ? Ink.accent : hover && enabled ? Ink.paper : Ink.label)
                .frame(width: size, height: size)
                .background(.white.opacity(hover && enabled ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(.rect)
        }.buttonStyle(DeskPress(lightsOnHover: false))
            .onHover { hover = $0 }.help(label).accessibilityLabel(label)
    }
}

struct Emblem: View {
    var body: some View {
        Canvas { c, size in
            c.scaleBy(x: size.width / 32, y: size.height / 32)
            for i in 0 ..< 3 {
                let y = CGFloat(5 + i * 7)
                var p = Path()
                p.move(to: CGPoint(x: 2, y: y + 8))
                p.addLine(to: CGPoint(x: 8, y: y + 8))
                p.addCurve(to: CGPoint(x: 24, y: y), control1: CGPoint(x: 15, y: y + 8), control2: CGPoint(x: 17, y: y))
                p.addLine(to: CGPoint(x: 30, y: y))
                c.stroke(p, with: .color(i == 1 ? Ink.accent : Ink.paper), style: .init(lineWidth: 3.4, lineCap: .round))
            }
        }.accessibilityHidden(true)
    }
}

struct SignalMeter: View {
    @ObservedObject var bank: MeterBank
    let id: UUID
    var channel: Int?
    var segments = 27
    var body: some View {
        let peak = channel.flatMap { c in
            bank.values.channels[id].flatMap { $0.indices.contains(c) ? $0[c] : nil }
        } ?? bank.values.peaks[id] ?? 0
        let level = Ink.meter(peak)
        Canvas { context, size in
            let pitch = size.width / CGFloat(segments)
            let width = max(1, pitch - 1.5)
            for i in 0 ..< segments {
                let lit = CGFloat(i) < CGFloat(segments) * level
                let r = CGRect(x: pitch * CGFloat(i), y: 0, width: width, height: size.height)
                let tint = i > segments - 4 ? Ink.accent : Ink.bright
                context.fill(Path(roundedRect: r, cornerRadius: 0.6),
                             with: .color(lit ? tint : Color.white.opacity(0.15)))
            }
        }.accessibilityHidden(true)
    }
}

struct Jack: View {
    var connected: Bool
    var hovered = false
    var offer = ConnectionOffer.idle
    var level: Float = 0
    /// A carried cable is heading here. The socket answers before the hand
    /// arrives, and the area that takes a drop stays where it is.
    var woken = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let power = Double(Ink.meter(level))
        ZStack {
            Circle().fill(.black.opacity(0.84)).shadow(color: .white.opacity(0.16), radius: 0, y: 1)
            Circle().inset(by: 1.5)
                .fill(.linearGradient(colors: [.white.opacity(0.46), .white.opacity(0.16), .white.opacity(0.32)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().inset(by: 3.3).fill(.black)
            Circle().inset(by: 4.5).strokeBorder(hovered || connected ? Ink.accent : woken ? Ink.bright : .white.opacity(0.35), lineWidth: 1.65)
            Circle().inset(by: 7).fill(hovered || connected ? Ink.accent.opacity(0.7 + power * 0.3) : .white.opacity(woken ? 0.3 : 0.09))
        }
        .frame(width: 23, height: 23).drawingGroup()
        .shadow(color: Ink.accent.opacity(hovered ? 0.75 : woken ? 0.5 : power * 0.6), radius: hovered ? 11 : woken ? 8 : 5)
        .overlay {
            if offer == .available {
                Circle().stroke(Ink.bright.opacity(0.82), style: .init(lineWidth: 1.25, lineCap: .round, dash: [2, 3.3]))
                    .frame(width: 32, height: 32)
            } else if offer == .blocked {
                Image(systemName: "nosign").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Ink.paper).background(.black, in: Circle())
            }
        }
        .scaleEffect(reduced ? 1 : hovered ? 1.22 : woken ? 1.12 : 1)
        .animation(reduced ? nil : DeskMotion.reveal, value: hovered)
        .animation(reduced ? nil : DeskMotion.reveal, value: woken)
    }
}

struct Dial: View {
    @Binding var value: Float
    var range: ClosedRange<Float>
    var label: String
    var reset: Float
    var diameter: CGFloat = 52
    @State private var origin: Float?
    @State private var fine = false
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    private var lit: Bool { enabled && (hover || origin != nil) }
    /// The readout as a screen reader should say it, with its unit in words.
    private var spoken: String {
        if range.upperBound == 1 { return "\(Int((value * 100).rounded())) percent" }
        if range.lowerBound < 0 { return String(format: "%.1f decibels", value) }
        return String(format: "%.2f times", value)
    }
    private var readout: String {
        if range.upperBound == 1 { return "\(Int((value * 100).rounded()))%" }
        if range.lowerBound < 0 { return Ink.db(value) }
        return String(format: "%.2f", value)
    }
    private var amount: Double { Double((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.7)).shadow(color: .white.opacity(0.14), radius: 0, y: 1)
            Canvas { c, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for n in 0 ... 30 {
                    let a = (135 + Double(n) * 9) * .pi / 180
                    let radius = size.width / 2 - 2
                    let length: CGFloat = n.isMultiple(of: 5) ? 4 : 2.5
                    var p = Path()
                    p.move(to: CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
                    p.addLine(to: CGPoint(x: center.x + cos(a) * (radius - length), y: center.y + sin(a) * (radius - length)))
                    c.stroke(p, with: .color(Double(n) / 30 <= amount ? Ink.accent : .white.opacity(0.25)), lineWidth: 1.25)
                }
            }
            Circle().fill(.linearGradient(colors: [Color(white: 0.5), Color(white: 0.14), Color(white: 0.29)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: diameter - 14, height: diameter - 14)
                .shadow(color: .black.opacity(0.78), radius: 1.5, y: 2)
            Circle().fill(.linearGradient(colors: [Color(white: 0.32), Color(white: 0.19)],
                                          startPoint: .top, endPoint: .bottom))
                .frame(width: diameter - 17, height: diameter - 17)
            Capsule().fill(Ink.paper).frame(width: 2.4, height: 8)
                .offset(y: -(diameter / 2 - 14)).rotationEffect(.degrees(-135 + 270 * amount))
                .opacity(lit ? 0 : 1)
            if lit {
                Text(readout).font(Ink.mono(10.5, .bold)).foregroundStyle(Ink.paper)
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width: diameter - 20)
            }
        }
        .frame(width: diameter, height: diameter).drawingGroup().contentShape(.circle)
        .overlay(Grip(cursor: .resizeUpDown, threshold: 2, identifier: "Dial", editsMix: true,
                      cancelled: { origin = nil }, click: { if $0.clicks == 2 { value = reset } },
                      move: turn, end: { c in turn(c); origin = nil }))
        .onHover { hover = $0 }
        .focusable()
        .onKeyPress(.leftArrow) { adjust(-1); return .handled }
        .onKeyPress(.rightArrow) { adjust(1); return .handled }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: (range.upperBound - range.lowerBound) / 100) { Text(label) }
                .accessibilityLabel(label)
                .accessibilityValue(spoken)
        }
        .help("\(label) · Drag up or right to increase. Hold Shift for fine adjustment. Double-click to reset.")
    }

    private func turn(_ contact: Contact) {
        if origin == nil { origin = value; fine = contact.modifiers.contains(.shift) }
        let travel = Float(contact.translation.width - contact.translation.height) / (fine ? 1550 : 155)
        value = min(range.upperBound, max(range.lowerBound, (origin ?? value) + travel * (range.upperBound - range.lowerBound)))
    }

    private func adjust(_ direction: Float) {
        let delta = (range.upperBound - range.lowerBound) / 100
        value = min(range.upperBound, max(range.lowerBound, value + direction * delta))
    }
}
