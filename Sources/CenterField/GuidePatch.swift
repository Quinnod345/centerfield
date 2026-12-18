import SwiftUI

/// A labeled example uses the same sockets and cable curve as the desk. It never touches the live graph.
struct GuidePatch: View {
    let sources: [String]
    let destination: String
    let icon: String

    static func example(for topic: HelpTopic) -> Self? {
        switch topic {
        case .start: Self(sources: ["Music"], destination: "Speakers", icon: "hifispeaker.2")
        case .macInput: Self(sources: ["App audio"], destination: "Presentation", icon: "mic")
        case .calls: Self(sources: ["Microphone", "Presentation"], destination: "Call mix", icon: "phone")
        case .recording: Self(sources: ["Microphone", "App audio"], destination: "Recording", icon: "record.circle")
        default: nil
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 15) {
                ForEach(sources, id: \.self) { source in
                    tile(source, source == "Microphone" ? "mic.fill" : "waveform", incoming: false)
                }
            }
            Canvas { context, size in
                for i in sources.indices {
                    let y = size.height / 2
                    let offset: CGFloat = sources.count == 1 ? 0 : (i == 0 ? -26.5 : 26.5)
                    let cable = Cable(start: CGPoint(x: 0, y: y + offset),
                                      end: CGPoint(x: size.width, y: y), bend: 0, bias: 0.5)
                    context.stroke(cable.drawing, with: .color(.black.opacity(0.9)), lineWidth: 6)
                    context.stroke(cable.drawing, with: .color(Ink.accent), lineWidth: 2.5)
                }
            }
            .padding(.horizontal, -2)
            .zIndex(-1)
            tile(destination, icon, incoming: true)
        }
        .frame(height: sources.count == 1 ? 40 : 94).padding(18)
        .background(DeskGrid()).clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.shine))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sources.joined(separator: " and ")) connected to \(destination)")
    }

    private func tile(_ text: String, _ symbol: String, incoming: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Ink.label)
            Text(text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
        }.frame(width: 136, height: 38).background(Surface(radius: 9))
            .overlay(alignment: incoming ? .leading : .trailing) {
                Jack(connected: true).scaleEffect(0.75).offset(x: incoming ? -11 : 11)
            }
    }
}

/// A practice filter lives only in the article and cannot change a live route.
struct FilterExample: View {
    @State private var hz: Float = 100
    @State private var probe: CGFloat?
    @State private var original: Float?
    @State private var comparison: Float?
    @State private var fine = false
    private var motion = FilterMotion()
    private let scale = FilterScale(maximum: 250)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Try a cutoff here without changing your mix.").font(.system(size: 13)).foregroundStyle(Ink.label)
                Spacer()
                Text(Ink.hz(hz)).font(Ink.mono(13, .semibold)).foregroundStyle(Ink.bright)
            }
            GeometryReader { proxy in
                FilterTrace(hz: Double(hz), scale: scale, expansion: 1, original: original, candidate: comparison, probe: probe, bypassHint: 100)
                    .overlay(Grip(cursor: .resizeLeftRight, threshold: 0, cancelled: {
                        if let original { hz = original }
                        original = nil
                        probe = nil
                    }, move: { contact in
                        let plot = FilterPlot(size: proxy.size, scale: scale, expansion: 1)
                        if original == nil { original = hz; fine = contact.modifiers.contains(.shift) }
                        hz = plot.adjustedCutoff(at: contact, from: original ?? hz, fine: fine)
                    }, end: { _ in original = nil }))
                    .onContinuousHover { event in
                        switch event {
                        case .active(let point): probe = point.x
                        case .ended: probe = nil
                        }
                    }
            }.frame(height: 143)
            .accessibilityRepresentation {
                Slider(value: $hz, in: 0 ... scale.maximum, step: 1) { Text("Example cutoff") }
                    .accessibilityValue(Ink.hz(hz))
            }
            HStack(spacing: 6) {
                ForEach([0, 80, 100, 120, 200], id: \.self) { value in
                    Button(value == 0 ? "Off" : "\(value) Hz") {
                        withAnimation(motion.reduced ? nil : DeskMotion.toggle) { hz = Float(value) }
                    }
                    .buttonStyle(TactileButton(primary: Float(value) == hz, height: 27))
                    .modifier(CutoffComparison(value: value, candidate: $comparison))
                    .accessibilityLabel(value == 0 ? "Example off" : "Example \(value) Hz")
                    .accessibilityAddTraits(hz == Float(value) ? .isSelected : [])
                }
            }
        }.textSelection(.disabled)
    }
}
