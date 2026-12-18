import SwiftUI
import CenterFieldCore

struct EQLauncher: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: EQTarget
    var mini = false
    var title = "EQ"
    @State private var over = false
    var body: some View {
        let eq = target.equalizer(in: model.field) ?? .flat
        Button { model.present(.equalizer(target)) } label: {
            HStack(spacing: 6) {
                if !mini {
                    if eq.active {
                        CurveThumbnail(eq: eq, active: true).frame(width: 28, height: 16)
                    } else {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 12, weight: .medium))
                    }
                }
                Text(title).font(.system(size: mini ? 10.5 : 12, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, mini ? 8 : 10).frame(height: mini ? 23 : 28)
            .foregroundStyle(eq.active ? Ink.bright : over ? Ink.paper : Ink.label)
            .background(Recess(radius: mini ? 5 : 7))
            .overlay(RoundedRectangle(cornerRadius: mini ? 5 : 7)
                .strokeBorder((eq.active ? Ink.accent : Ink.paper).opacity(over ? 0.45 : eq.active ? 0.18 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false)).onHover { over = $0 }
        .accessibilityLabel("Equalizer for \(target.title(model.field))")
        .accessibilityValue(eq.bypassed ? "Bypassed" : "\(eq.activeCount) active bands")
        .help("Edit \(target.stage.lowercased()) EQ · \(target.title(model.field))")
    }
}

struct EqualizerPanel: View {
    @ObservedObject var model: CenterFieldViewModel
    @State private var selected = 4
    @State private var preview: TonePreview?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                PanelHeading(title: "Equalizer")
                HStack(spacing: 8) {
                    Spacer()
                    ToolButton("arrow.uturn.backward", "Undo") { model.undo() }.disabled(!model.canUndo)
                    ToolButton("arrow.uturn.forward", "Redo") { model.redo() }.disabled(!model.canRedo)
                    ToolButton("questionmark.circle", "Equalizer help") { model.present(.help(.equalizer)) }
                }.padding(.trailing, 17)
            }
            DividerLine()
            if let target = model.equalizerTarget, let eq = target.equalizer(in: model.field) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) {
                        controls(target, eq)
                        EqualizerGraph(model: model, target: target, eq: eq, selected: $selected, preview: preview?.eq)
                            .frame(minHeight: 188).layoutPriority(1)
                        bandStrip(target, eq)
                        bandControls(target, eq)
                        DividerLine()
                        footer(target, eq)
                    }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.slab)
                    Rectangle().fill(Ink.seam).frame(width: 1)
                    ToneBrowser(model: model, target: target, eq: eq, preview: $preview)
                        .frame(width: 253).background(Color(white: 0.123))
                }
                .id(target)
            } else {
                VStack(spacing: 12) {
                    Text("Choose a source or an output on the desk.").foregroundStyle(Ink.label)
                    if !model.field.eqTargets.isEmpty {
                        targetPicker(model.field.eqTargets[0]).frame(width: 280)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(Ink.slab)
        .onChange(of: model.equalizerTarget) { _, _ in
            preview = nil; selected = 4
        }
    }

    private func targetPicker(_ target: EQTarget) -> some View {
        let choices = model.field.eqTargets.map { item in
            DeskChoice(id: String(describing: item), title: item.title(model.field),
                       section: item.stage, checked: item == target) { model.equalizerTarget = item }
        }
        return DeskPicker(label: "EQ target", value: target.title(model.field),
                          symbol: "point.3.connected.trianglepath.dotted", face: .recessed, width: 365, choices: choices)
    }

    private func controls(_ target: EQTarget, _ eq: Equalizer) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                LabelPlate(target.stage)
                targetPicker(target)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                LabelPlate("Curve")
                HStack(spacing: 3) {
                    ToolButton("doc.on.doc", "Copy EQ") { model.copiedEQ = eq }
                    ToolButton("doc.on.clipboard", "Paste EQ") {
                        if let copy = model.copiedEQ { model.changeEQ(target) { $0 = copy } }
                    }.disabled(model.copiedEQ == nil || model.copiedEQ == eq)
                    ToolButton("arrow.counterclockwise", "Reset EQ") { model.changeEQ(target) { $0 = .flat } }
                        .disabled(eq == .flat)
                    VerticalRule()
                    Button(eq.bypassed ? "Bypassed" : "Bypass") {
                        model.changeEQ(target) { $0.bypassed.toggle() }
                    }.buttonStyle(TactileButton(primary: eq.bypassed, height: 28))
                        .accessibilityLabel("Bypass equalizer").accessibilityValue(eq.bypassed ? "On" : "Off")
                        .help("Compare with the curve off. Existing high-pass filters stay engaged.")
                }.frame(height: 32)
            }
        }
    }

    private func bandStrip(_ target: EQTarget, _ eq: Equalizer) -> some View {
        HStack(spacing: 3) {
            ForEach(eq.bands.indices, id: \.self) { i in
                let b = eq.bands[i]
                let current = i == selected
                Button { selected = i } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(!b.enabled ? Ink.secondary.opacity(0.25) : b.active ? Ink.accent : Ink.secondary)
                                .frame(width: 5, height: 5)
                            Text("\(i+1)").font(Ink.mono(11, .bold))
                        }.foregroundStyle(current ? Ink.bright : Ink.label)
                        Text(b.frequency >= 1_000 ? String(format: "%.1fk", b.frequency/1000) : "\(Int(b.frequency))")
                            .font(Ink.mono(10.5)).foregroundStyle(current ? Ink.paper : Ink.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).frame(height: 42)
                    .background { if current { Surface(radius: 6, selected: true, raised: true) } }
                    .contentShape(.rect)
                }.buttonStyle(DeskPress()).accessibilityLabel("Band \(i+1)")
                    .accessibilityAddTraits(current ? .isSelected : []).accessibilityValue("\(b.shape.title), \(EQPlot.hz(b.frequency))")
                    .help("\(b.shape.title) · \(EQPlot.hz(b.frequency)) · \(b.enabled ? "Enabled" : "Off")")
            }
        }.padding(4).background(Recess(radius: 9))
    }

    private func bandControls(_ target: EQTarget, _ eq: Equalizer) -> some View {
        let band = eq.bands[selected]
        func binding(_ property: WritableKeyPath<EQBand, Double>, _ key: String) -> Binding<Double> {
            Binding(get: { band[keyPath: property] }, set: { new in
                model.changeEQ(target, key: key + String(selected)) { $0.bands[selected][keyPath: property] = new }
            })
        }
        return HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text("Band \(selected + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.label)
                    Spacer()
                    Button {
                        model.changeEQ(target) { $0.bands[selected].enabled.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Circle().fill(band.enabled ? Ink.accent : Ink.secondary).frame(width: 5, height: 5)
                            Text(band.enabled ? "On" : "Off").font(.system(size: 11, weight: .medium))
                        }.frame(minWidth: 34).contentShape(.rect)
                    }.buttonStyle(DeskPress()).accessibilityLabel("Enable band \(selected + 1)")
                        .accessibilityValue(band.enabled ? "On" : "Off")
                }
                DeskPicker(label: "Band shape", value: band.shape.title, face: .recessed, width: 182,
                           choices: EQShape.allCases.map { kind in
                    DeskChoice(id: kind.rawValue, title: kind.title, checked: kind == band.shape) {
                        model.changeEQ(target) { $0.bands[selected].shape = kind }
                    }
                })
            }.frame(minWidth: 108, idealWidth: 124)
            NumberWell(title: "Frequency", value: binding(\.frequency, "frequency"),
                       range: EQBand.frequencies, step: 1, reset: Equalizer.centers[selected],
                       digits: 0, unit: "Hz", logarithmic: true).frame(minWidth: 84)
            NumberWell(title: "Gain", value: binding(\.gainDB, "gain"), range: EQBand.gains,
                       step: 0.1, reset: 0, unit: "dB").disabled(!band.shape.hasGain).frame(minWidth: 75)
            NumberWell(title: "Q", value: binding(\.q, "q"), range: EQBand.qualities,
                       step: 0.01, reset: 0.71, digits: 2, logarithmic: true).frame(minWidth: 60)
            VerticalRule().padding(.bottom, 2)
            NumberWell(title: "Preamp", value: Binding(get: { eq.preampDB }, set: { v in
                model.changeEQ(target, key: "preamp") { $0.preampDB = v }
            }), range: Equalizer.preampRange, step: 0.1, reset: 0, unit: "dB").frame(minWidth: 79)
        }
    }

    private func footer(_ target: EQTarget, _ eq: Equalizer) -> some View {
        let cutoff = target.cutoff(model.field)
        return HStack(spacing: 10) {
            if let preview {
                Image(systemName: "eye").foregroundStyle(Ink.bright)
                Text("\(preview.name) · \(preview.detail)").lineLimit(2)
            } else {
                if cutoff > 0 {
                    Text("High-pass \(Ink.hz(cutoff))  ·  24 dB/oct").foregroundStyle(Ink.bright)
                } else {
                    Text(eq.bypassed ? "Curve bypassed" : "Drag a band  ·  Option adjusts Q  ·  Shift for fine changes").lineLimit(1)
                }
                Spacer()
                if model.isRouteActive {
                    Text("Live spectrum").foregroundStyle(Ink.bright)
                }
            }
        }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.label).frame(height: 25)
    }
}
