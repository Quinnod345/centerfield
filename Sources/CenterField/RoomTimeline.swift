import CenterFieldCore
import SwiftUI

struct ArrivalScale {
    let low: Double
    let high: Double
    let latest: Double?
    let residual: Double?

    init(_ timings: [SpeakerTiming]) {
        let arrivals = timings.compactMap(\.arrivalMS)
        let ends = timings.map { ($0.arrivalMS ?? 0) + $0.delayMS }
        latest = arrivals.max()
        residual = timings.count > 1 && arrivals.count == timings.count ?
            (ends.max() ?? 0) - (ends.min() ?? 0) : nil
        let origin = timings.count == arrivals.count ? (arrivals.min() ?? 0) : 0
        let width = max(10, (ends.max() ?? 0) - origin)
        low = max(0, origin - width * 0.065)
        high = max(origin + 10, ends.max() ?? 0) + width * 0.07
    }

    func fraction(_ ms: Double) -> Double { min(1, max(0, (ms - low) / (high - low))) }
}

struct RoomTimeline: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    private var draft: RoomDraft { editor.draft }
    private var items: [RoomSpeaker] { draft.seats.compactMap(draft.speaker) }
    private var scale: ArrivalScale { ArrivalScale(items.map { editor.displayTiming($0.address) }) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 13) {
                    Text("Arrival").font(.system(size: 17, weight: .semibold))
                    if let actual = editor.verification?.spreadMS {
                        Text(String(format: "Measured %.2f ms", actual)).font(Ink.mono(11.5))
                            .foregroundStyle(Ink.bright).help("Difference between the measured arrivals with the current delay and trim")
                    } else if let residual = scale.residual {
                        Text(String(format: "Est. spread %.2f ms", residual)).font(Ink.mono(11.5))
                            .foregroundStyle(residual < 1 ? Ink.bright : Ink.label).help("Predicted spread after correction")
                    }
                    Spacer()
                    Button(action: editor.beginReplay) { Label("Replay", systemImage: "play.fill") }
                        .buttonStyle(TactileButton()).disabled(editor.replayable == nil)
                        .help("Watch and hear each speaker reach your seat, slowed down")
                    Button(action: editor.estimate) { Label("Auto sync", systemImage: "waveform.path") }
                        .buttonStyle(TactileButton()).disabled(items.isEmpty || !editor.current)
                        .help("Estimate delays from connected devices, keeping your trims. Apply to hear the change.")
                    Button { editor.page = .measure } label: { Label("Measure…", systemImage: "mic") }
                        .buttonStyle(TactileButton()).disabled(items.isEmpty)
                }.frame(height: 58).padding(.horizontal, 19)
                DividerLine()
                headers
                if items.isEmpty {
                    Spacer()
                    Button("Assign speakers in Layout") { editor.page = .layout }
                        .buttonStyle(TactileButton()).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    let scale = scale
                    GeometryReader { viewport in
                        let height = min(49.0, max(37.0, floor((viewport.size.height - 6) / CGFloat(items.count)) - 1))
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 1) {
                                    ForEach(items) { item in
                                        timingRow(item, scale: scale, height: height).id(item.address)
                                    }
                                }.padding(.horizontal, 10).padding(.bottom, 5)
                            }
                            .onAppear { if let speaker = editor.speaker { proxy.scrollTo(speaker.address) } }
                        }
                    }
                }
                DividerLine()
                HStack(spacing: 7) {
                    Circle().strokeBorder(Ink.label).frame(width: 9, height: 9)
                    Text(scale.latest == nil ? "No arrival reading" : "Original")
                    Rectangle().fill(Ink.accent).frame(width: 2, height: 13).padding(.leading, 10)
                    Text(editor.verification == nil ? "With delay" : "Checked at the mic")
                    Spacer()
                    Button("Reset timing", action: editor.resetTiming)
                        .buttonStyle(TactileButton(quiet: true))
                        .disabled(!items.contains { draft.timing($0.address) != .init() })
                        .help("Clear delay, trim and readings on assigned speakers. Apply to update the desk.")
                }.font(.system(size: 11.5)).foregroundStyle(Ink.label)
                    .padding(.leading, 20).padding(.trailing, 10).frame(height: 46)
            }.background(Ink.dark.opacity(0.66))
            Ink.seam.frame(width: 1)
            TimingInspector(model: model, editor: editor).frame(width: 246)
        }
    }

    private var headers: some View {
        HStack(spacing: 12) {
            LabelPlate("Speaker").frame(width: 132, alignment: .leading)
            HStack(spacing: 4) {
                let geometry = scale
                ForEach([0, 1, 2], id: \.self) { i in
                    if i > 0 { Spacer(minLength: 1) }
                    let value = geometry.low + (geometry.high - geometry.low) * Double(i) / 2
                    Text(String(format: "%.1f", value)).font(Ink.mono(10.5))
                }
            }.foregroundStyle(Ink.secondary)
            // Three bare numbers mean nothing read aloud. Say what the scale spans.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Arrival scale")
            .accessibilityValue(String(format: "%.1f to %.1f milliseconds", scale.low, scale.high))
            LabelPlate("Delay · ms").frame(width: 82, alignment: .trailing)
        }.padding(.horizontal, 21).frame(height: 35)
    }

    @ViewBuilder private func timingRow(_ item: RoomSpeaker, scale: ArrivalScale, height: CGFloat) -> some View {
        let timing = editor.displayTiming(item.address)
        let name = draft.output(item.output)?.name ?? "Output"
        let seat = draft.position(item)
        let lit = editor.seat == seat
        let hovered = editor.hover == seat
        let channel = "\(name) · \(item.channel + 1)"
        Button { editor.select(seat) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.label(seat)).font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(lit ? Ink.bright : Ink.paper)
                    Text(channel).font(.system(size: 11)).foregroundStyle(Ink.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }.frame(width: 132, alignment: .leading)
                ArrivalMark(timing: timing, scale: scale, lit: lit || hovered)
                Text(String(format: "%+.2f", timing.delayMS))
                    .foregroundStyle(lit || hovered ? Ink.bright : Ink.label).font(Ink.mono(12))
                    .frame(width: 82, alignment: .trailing)
            }.padding(.horizontal, 11).frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8).fill(lit ? Ink.accent.opacity(0.115) : .white.opacity(hovered ? 0.063 : 0.02)))
            .contentShape(.rect)
        }.buttonStyle(DeskPress(lightsOnHover: false))
            .onHover { over in
                if over { editor.hover = seat } else if editor.hover == seat { editor.hover = nil }
            }
            .accessibilityLabel("\(draft.label(seat)), \(channel)")
            .accessibilityValue(String(format: "%.2f milliseconds of delay, %.1f decibels of trim", timing.delayMS, timing.trimDB))
            .accessibilityAddTraits(lit ? .isSelected : [])
            .help(readout(timing))
    }

    private func readout(_ time: SpeakerTiming) -> String {
        guard let start = time.arrivalMS else { return "No arrival reading. Auto sync or measure from your seat." }
        return String(format: "Arrival %.2f ms   →   With delay %.2f ms", start, start + time.delayMS)
    }
}

private struct ArrivalMark: View {
    let timing: SpeakerTiming
    let scale: ArrivalScale
    let lit: Bool

    var body: some View {
        Canvas { context, size in
            let h = size.height, y = h / 2
            func x(_ value: Double) -> CGFloat { 5 + scale.fraction(value) * (size.width-10) }
            func line(_ p: CGPoint, _ q: CGPoint, ink: Color, _ width: CGFloat = 1) {
                var path = Path()
                path.move(to: p)
                path.addLine(to: q)
                context.stroke(path, with: .color(ink), lineWidth: width)
            }
            for i in 0...8 {
                let pos = 5 + (size.width - 10) * CGFloat(i) / 8
                line(.init(x: pos, y: 0), .init(x: pos, y: h), ink: .white.opacity(i.isMultiple(of: 4) ? 0.09 : 0.04))
            }
            line(.init(x: 0, y: y), .init(x: size.width, y: y), ink: .white.opacity(0.14))
            let start = x(timing.arrivalMS ?? 0)
            let end = x((timing.arrivalMS ?? 0) + timing.delayMS)
            let hasValue = timing.arrivalMS != nil || timing.delayMS > 0
            if let latest = scale.latest {
                let cursor = x(latest)
                line(.init(x: cursor, y: 0), .init(x: cursor, y: h), ink: Ink.bright.opacity(0.28))
            }
            guard hasValue else { return }
            let ink = lit ? Ink.bright : Ink.accent
            if end > start {
                let band = CGRect(x: start, y: y-4, width: end-start, height: 8)
                context.fill(Path(band), with: .linearGradient(.init(colors: [ink.opacity(0.028), ink.opacity(lit ? 0.32 : 0.17)]),
                                                              startPoint: .init(x: start,y: y), endPoint: .init(x: end,y: y)))
                line(.init(x: start, y: y), .init(x: end, y: y), ink: ink.opacity(lit ? 0.78 : 0.48))
            }
            if timing.arrivalMS != nil {
                let circle = Path(ellipseIn: CGRect(x: start-4, y: y-4, width: 8, height: 8))
                context.fill(circle, with: .color(Ink.dark))
                context.stroke(circle, with: .color(Ink.label), lineWidth: 1.3)
            }
            let tick = lit ? 16.0 : 12.0
            line(.init(x: end, y: y-tick), .init(x: end, y: y+tick), ink: ink, 2)
            if lit {
                for sign: CGFloat in [-1, 1] {
                    line(.init(x: end+4*sign, y: y-7), .init(x: end+4*sign, y: y+7), ink: ink.opacity(0.65), 1.5)
                }
            }
        }.accessibilityHidden(true)
    }
}
