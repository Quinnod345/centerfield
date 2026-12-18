import SwiftUI
import CenterFieldCore

struct Fader: View {
    @Binding var value: Float
    var range: ClosedRange<Float> = -60 ... 12
    var label: String
    var reset: Float = 0
    var step: Float = 0.1
    var tinted = true
    /// The unit as a screen reader should say it. A bare number leaves the listener to guess.
    var unit = "decibels"
    /// The whole value as it should be said, for a fader whose readout is not a plain number and a unit.
    var spoken: String?
    private struct Pull {
        let value: Float
        let fine: Bool
        let offset: CGFloat
    }
    @State private var origin: Pull?
    @State private var probe: CGFloat?
    @Environment(\.isEnabled) private var enabled
    private var dragging: Bool { origin != nil }
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var nudge: Float { step < 0.1 ? step : max(1, step) }
    private func normalized(_ v: Float) -> CGFloat {
        let unit = (v - range.lowerBound) / (range.upperBound - range.lowerBound)
        if range == -60 ... 12 {
            // More throw near unity, with a positive detent at 0 dB.
            if v < -24 { return CGFloat((v + 60) / 36 * 0.22) }
            if v <= 0 { return CGFloat(0.22 + (v + 24) / 24 * 0.54) }
            return CGFloat(0.76 + v / 12 * 0.24)
        }
        return CGFloat(unit)
    }

    private func mapped(_ x: CGFloat, fine: Bool = false) -> Float {
        let t = Float(max(0, min(1, x)))
        if range == -60 ... 12 {
            if t < 0.22 { return constrain(-60 + (t / 0.22) * 36) }
            if !fine && abs(t - 0.76) < 0.009 { return 0 }
            if t <= 0.76 { return constrain(-24 + (t - 0.22) / 0.54 * 24) }
            return constrain((t - 0.76) / 0.24 * 12)
        }
        return constrain(range.lowerBound + t * (range.upperBound - range.lowerBound))
    }

    private func constrain(_ v: Float) -> Float {
        max(range.lowerBound, min(range.upperBound, (v / step).rounded() * step))
    }

    private func pull(_ contact: Contact, width: CGFloat) {
        let proposed = contact.local.x - 8
        let offset = proposed - contact.translation.width - normalized(value) * width
        let start = origin ?? Pull(value: value, fine: contact.modifiers.contains(.shift),
                                   offset: abs(offset) < 8 ? offset : 0)
        if origin == nil { origin = start }
        if contact.clicks == 2 { value = reset }
        else if start.fine { value = mapped(normalized(start.value) + contact.translation.width / (width * 10), fine: true) }
        else { value = mapped((proposed - start.offset) / width) }
    }

    var body: some View {
        GeometryReader { proxy in
            let w = max(1, proxy.size.width - 16)
            let pos = normalized(value) * w
            ZStack(alignment: .leading) {
                Canvas { c, size in
                    for i in 0 ... 24 {
                        let major = i.isMultiple(of: 4)
                        let height: CGFloat = major ? 4 : 2
                        let x = CGFloat(i) / 24 * w + 8
                        let ink = Color.white.opacity(major ? 0.4 : 0.18)
                        c.fill(Path(CGRect(x: x, y: size.height / 2 - 6 - height, width: 0.85, height: height)), with: .color(ink))
                        c.fill(Path(CGRect(x: x, y: size.height / 2 + 6, width: 0.85, height: height)), with: .color(ink))
                    }
                }
                Capsule().fill(.black.opacity(0.82)).frame(height: 6)
                    .shadow(color: .white.opacity(0.26), radius: 0, y: 1)
                Capsule().fill(tinted ? Ink.accent : Ink.label).frame(width: max(1, pos + 7), height: 2.5)
                    .offset(x: 1).shadow(color: Ink.accent.opacity(tinted ? 0.36 : 0), radius: 3)
                if range.contains(0), range.lowerBound < 0 {
                    Rectangle().fill(.white.opacity(0.7)).frame(width: 1.4, height: 5)
                        .offset(x: normalized(0) * w + 7.4, y: -9.5)
                }
                if let origin {
                    Rectangle().fill(Ink.paper.opacity(0.9)).frame(width: 1.25, height: 12)
                        .offset(x: normalized(origin.value) * w + 7.5)
                } else if enabled, let probe {
                    Capsule().fill(Ink.paper.opacity(0.7)).frame(width: 2, height: 9)
                        .offset(x: normalized(mapped((probe - 8) / w)) * w + 7)
                }
                RoundedRectangle(cornerRadius: 3.5)
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.61), Color(white: 0.72), Color(white: 0.43)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
                    .overlay {
                        HStack(spacing: 2) {
                            ForEach(0 ..< 3, id: \.self) { _ in
                                Capsule().fill(.black.opacity(0.42)).frame(width: 1, height: 11)
                                    .shadow(color: .white.opacity(0.6), radius: 0, x: 0.7)
                            }
                        }
                    }
                    .frame(width: 16, height: 25).shadow(color: .black.opacity(0.75), radius: 2, y: 1.8)
                    .brightness(enabled && (dragging || probe != nil) ? 0.075 : 0)
                    .scaleEffect(dragging && !reduced ? 1.07 : 1).offset(x: pos)
            }
            .contentShape(.rect)
            .overlay(Grip(cursor: .resizeLeftRight, threshold: 0, identifier: "Fader", editsMix: true,
                          cancelled: { origin = nil; probe = nil },
                          move: { pull($0, width: w) }, end: { c in
                              pull(c, width: w)
                              origin = nil
                              probe = proxy.frame(in: .local).contains(c.local) ? c.local.x : nil
                          }))
            .onContinuousHover { phase in
                if case .active(let p) = phase { probe = p.x } else { probe = nil }
            }
        }
        .frame(height: 32)
        .focusable()
        .onKeyPress(.leftArrow) { value = constrain(value - nudge); return .handled }
        .onKeyPress(.rightArrow) { value = constrain(value + nudge); return .handled }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: nudge) { Text(label) }
                .accessibilityLabel(label)
                .accessibilityValue(spoken ?? String(format: step < 0.1 ? "%.2f" : "%.1f", value) + (unit.isEmpty ? "" : " " + unit))
        }
        .help("\(label) · Hold Shift for fine adjustment. Double-click to reset.")
    }
}

struct ConnectionControl: View {
    @ObservedObject var model: CenterFieldViewModel
    let path: SignalPath
    let width: CGFloat
    @State private var filterOpen = false
    @State private var mapOpen = false
    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    model.changePath(path.id) { $0.muted.toggle() }
                } label: {
                    Image(systemName: path.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 24, height: 18).foregroundStyle(path.muted ? Ink.accent : Ink.label)
                }.buttonStyle(DeskPress()).help(path.muted ? "Unmute" : "Mute")
                    .accessibilityLabel(path.muted ? "Unmute path" : "Mute path")
                Spacer()
                Text(path.muted ? "MUTED" : "\(Ink.db(path.gainDB)) dB")
                    .font(Ink.mono(12, .semibold)).foregroundStyle(path.muted ? Ink.accent : Ink.paper)
                    .onTapGesture(count: 2) { model.changePath(path.id) { $0.gainDB = 0 } }
                Spacer()
                DeskPicker(label: "Path options", face: .more, choices: [
                    DeskChoice(id: "before", title: "Listen before", symbol: "headphones") {
                        model.toggleListening(model.field.source(path.from) == nil ? .output(path.from) : .source(path.from))
                    },
                    DeskChoice(id: "after", title: "Listen after", symbol: "headphones") { model.toggleListening(.path(path.id)) },
                    DeskChoice(id: "output", title: "Listen to output", symbol: "speaker.wave.2") { model.toggleListening(.output(path.to)) },
                    DeskChoice(id: "eq", title: "Path EQ…", symbol: "waveform") { model.present(.equalizer(.path(path.id))) },
                    DeskChoice(id: "reset", title: "Reset path", symbol: "arrow.counterclockwise") { model.resetPath(path.id) },
                    DeskChoice(id: "disconnect", title: "Disconnect", symbol: "cable.connector.slash") { model.remove(path.id) }
                ])
            }.font(.system(size: 11, weight: .semibold))
            Fader(value: Binding(get: { path.gainDB }, set: { v in
                model.changePath(path.id, key: "level") { $0.gainDB = v }
            }), label: "Path level", tinted: !path.muted)
            HStack(spacing: 6) {
                smallButton(nil, path.highPassHz > 0 ? Ink.hz(path.highPassHz) : "Filter", path.highPassHz > 0) {
                    filterOpen = true
                }
                .accessibilityLabel("Path filter")
                .popover(isPresented: $filterOpen, arrowEdge: .bottom) {
                    FilterPanel(model: model, id: path.id)
                }
                if width >= 225 { EQLauncher(model: model, target: .path(path.id), mini: true) }
                let room = model.field.room?.controls(path) == true
                smallButton("arrow.triangle.branch", room ? "Room" : path.mapping == nil ? "Auto" : "Custom", room || path.mapping != nil) {
                    mapOpen = true
                }
                .accessibilityLabel("Channel mapping")
                .popover(isPresented: $mapOpen, arrowEdge: .bottom) {
                    MappingPanel(model: model, id: path.id)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(width: width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Connection from \(model.field.name(path.from)) to \(model.field.name(path.to))")
    }

    private func smallButton(_ icon: String?, _ title: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                } else {
                    Canvas { context, size in
                        let plot = FilterPlot(size: size, scale: FilterTarget.path(path.id).scale, expansion: 0)
                        let line = plot.line(max(1, active ? path.highPassHz : 120))
                        context.stroke(line, with: .color(active ? Ink.accent : Ink.label),
                                       style: .init(lineWidth: 1.6, lineCap: .round))
                    }.frame(width: 32, height: 18).padding(.horizontal, -4).accessibilityHidden(true)
                }
                Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.82)
            }.foregroundStyle(active ? Ink.bright : Ink.label).frame(maxWidth: .infinity).frame(height: 23)
                .background(Recess(radius: 5)).contentShape(.rect)
        }.buttonStyle(DeskPress())
    }
}

struct FilterPanel: View {
    @ObservedObject var model: CenterFieldViewModel
    let id: UUID
    @Environment(\.dismiss) var dismiss
    var body: some View {
        if model.field.path(id) != nil {
            FilterEditor(model: model, target: .path(id)) { dismiss() }
                .padding(18).frame(width: 426).background(Ink.slab)
        }
    }
}

struct MappingPanel: View {
    @State private var hover: ChannelConnection?
    @ObservedObject var model: CenterFieldViewModel
    let id: UUID
    @Environment(\.dismiss) var dismiss
    var body: some View {
        if let path = model.field.path(id), let dest = model.field.output(path.to) {
            let count = model.field.channelCount(path.from)
            let assignments = model.field.channelMix(for: path).map(\.connection)
            let room = model.field.room?.controls(path) == true
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Channel mapping").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    ToolButton("questionmark.circle", "Mapping help", size: 24) { model.present(.help(.mapping)) }
                    if room {
                        Button("Edit room") { dismiss(); model.present(.room) }
                            .buttonStyle(TactileButton(height: 26))
                    } else {
                        Button("Auto") { model.changePath(id) { $0.mapping = nil } }
                            .buttonStyle(TactileButton(primary: path.mapping == nil, height: 26))
                    }
                }
                Text("\(model.field.name(path.from)) → \(dest.name)").foregroundStyle(Ink.label).lineLimit(1)
                ScrollView([.horizontal, .vertical]) {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            LabelPlate("To").frame(width: 116, alignment: .leading)
                            ForEach(0 ..< count, id: \.self) { input in
                                Text("In \(input + 1)").font(Ink.mono(10)).frame(width: 36)
                                    .foregroundStyle(hover?.sourceChannel == input ? Ink.bright : Ink.label)
                            }
                        }
                        ForEach(0 ..< dest.channels, id: \.self) { output in
                            GridRow {
                                Text(model.field.speakerName(dest.id, output)).lineLimit(1).frame(width: 116, alignment: .leading)
                                    .foregroundStyle(hover?.destinationChannel == output ? Ink.bright : Ink.paper)
                                ForEach(0 ..< count, id: \.self) { input in
                                    let link = ChannelConnection(sourceChannel: input, destinationChannel: output)
                                    let on = assignments.contains(link)
                                    Button {
                                        model.changePath(id) { p in
                                            p.mapping = on ? assignments.filter { $0 != link } : assignments + [link]
                                        }
                                    } label: {
                                        MappingCell(on: on, near: hover == link, aligned:
                                            hover?.sourceChannel == input || hover?.destinationChannel == output)
                                    }.buttonStyle(DeskPress(lightsOnHover: false)).disabled(room)
                                        .onHover { inside in
                                            if inside { hover = link } else if hover == link { hover = nil }
                                        }
                                        .accessibilityLabel("Input \(input + 1) to output \(output + 1)")
                                        .accessibilityValue(on ? "On" : "Off")
                                }
                            }
                        }
                    }.padding(.bottom, 6)
                }.frame(height: min(278, 30 + CGFloat(dest.channels) * 36))
                HStack {
                    if room { Text("Edit positions in Room.").foregroundStyle(Ink.bright) }
                    else if let hover {
                        let verb = assignments.contains(hover) ? "Remove" : "Connect"
                        Text("\(verb)  \(hover.sourceChannel + 1) → \(model.field.speakerName(dest.id, hover.destinationChannel))")
                            .lineLimit(1).minimumScaleFactor(0.88).foregroundStyle(Ink.bright)
                    } else {
                        Text(assignments.isEmpty ? "No channels connected" : "\(assignments.count) assigned")
                            .foregroundStyle(Ink.label)
                    }
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(TactileButton())
                }
            }.padding(18).frame(width: max(326, min(550, 170 + CGFloat(count) * 42))).background(Ink.slab)
        }
    }
}


private struct MappingCell: View {
    let on: Bool
    let near: Bool
    let aligned: Bool

    var body: some View {
        Image(systemName: on ? "circle.fill" : "circle")
            .foregroundStyle(on ? Ink.accent : near ? Ink.paper : Ink.secondary.opacity(0.6))
            .frame(width: 36, height: 29).background(Recess(radius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(near ? 0.12 : aligned ? 0.05 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.bright.opacity(near ? 0.7 : 0), lineWidth: 1))
            .contentShape(.rect)
    }
}
