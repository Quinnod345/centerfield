import SwiftUI
import CenterFieldCore

enum OutputPage: String, DeskTab {
    case mix = "Mix", channels = "Channels", sends = "Sends", signal = "Signal"
    var title: String { rawValue }
    var symbol: String {
        switch self {
        case .mix: "slider.horizontal.3"
        case .channels: "speaker.wave.2"
        case .sends: "arrow.triangle.branch"
        case .signal: "waveform"
        }
    }
}

struct OutputEditor: View {
    @ObservedObject var model: CenterFieldViewModel
    let id: UUID
    private var tab: OutputPage { model.outputPage }
    @State private var lastFilter: FilterTarget?
    @State private var unfolded = false
    @State private var storing = false
    @State private var mixName = ""
    @State private var mixError = false
    private var motion = FilterMotion()
    @State private var from = 0
    @State private var to = 1
    @Environment(\.dismiss) var dismiss
    var body: some View {
        if let dest = model.field.output(id) {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    DeskTabs(name: "Output controls", selection: $model.outputPage).frame(width: 438)
                    Spacer()
                    ToolButton("square.and.arrow.down", "Save output mix", size: 24) {
                        mixError = false
                        mixName = ""
                        storing = true
                    }.popover(isPresented: $storing) { saveMix(dest) }
                    presets(dest)
                }
                ScrollView {
                    switch tab {
                    case .mix: mix(dest)
                    case .channels: channels(dest)
                    case .sends: sends(dest)
                    case .signal: SignalDetails(model: model, bank: model.meters, output: dest)
                    }
                }
                .id(tab).scrollBounceBehavior(.basedOnSize)
                .frame(height: dest.channels <= 2 && !dest.isVirtual ? 200 : 273)
                .modifier(FilterStage(model: model, target: model.expandedFilter ?? lastFilter,
                                      progress: unfolded ? 1 : 0))
                .onChange(of: model.expandedFilter, initial: true) { _, next in
                    if let next { lastFilter = next }
                    withAnimation(motion.reduced ? nil : DeskMotion.unfold) {
                        unfolded = next != nil
                    }
                }
                DividerLine()
                HStack {
                    Text(model.processingSummary).font(.system(size: 11.5)).foregroundStyle(Ink.label).lineLimit(2)
                    Spacer()
                    Button("Remove output") { model.remove(id); dismiss() }.buttonStyle(TactileButton(quiet: true))
                }
            }.padding(22)
                .onChange(of: tab) { model.stopChannelTest() }
        }
    }

    private func saveMix(_ dest: Destination) -> some View {
        func store() {
            if model.storeOutputMix(mixName, output: dest.id) { storing = false }
            else { mixError = true }
        }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Save output mix").font(.system(size: 15, weight: .semibold))
            Text("Include this output’s EQ, trims, sends and filters. Timing stays with the speakers.")
                .font(.system(size: 12)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            DeskField(prompt: "Mix name", text: $mixName).onSubmit(store)
            if mixError { Text("Use a unique name of up to 48 characters.").font(.system(size: 12)).foregroundStyle(Ink.bright) }
            HStack {
                Button("Cancel") { storing = false }.buttonStyle(TactileButton(quiet: true))
                Spacer()
                Button("Save", action: store).buttonStyle(TactileButton(primary: true)).disabled(mixName.isEmpty)
            }
        }.padding(16).frame(width: 304).background(Ink.slab)
    }

    private func presets(_ d: Destination) -> some View {
        let active = model.matchingMix(for: d)
        let map = model.field.speakerLayout(d)
        let target = EQTarget.output(id)
        let context = SoundContext(target: target, field: model.field, inventory: model.inventory)
        let curves = context.suggestions(history: model.toneHistory)
        let fits = MixPreset.recommendations(context: context, curves: curves, map: map)
        func choice(_ preset: MixPreset, section: String) -> DeskChoice {
            let values = preset.settings(for: map)
            return DeskChoice(id: preset.id, title: preset.title, symbol: preset.systemImage,
                              detail: preset.purpose ?? values.presetDetail(for: map), section: section,
                              annotation: values.eqCount > 0 ? "\(values.eqCount) EQ" : nil, checked: active == .factory(preset),
                              preview: values.preview(replacing: d.settings)) { model.applyPreset(preset) }
        }
        let tailored = fits.map { choice($0, section: "Mixes for \(context.reason)") }
        let factory = MixPreset.allCases.filter { $0.purpose == nil && $0.supported(on: map) }
            .map { choice($0, section: "Output mixes") }
        let other = MixPreset.allCases.filter {
            $0.purpose != nil && $0.supported(on: map) && !fits.contains($0) &&
            (!model.preferences.suggestOnly || active == .factory($0))
        }.map { choice($0, section: "More mixes") }
        let saved = model.document.mixes.map { mix in
            DeskChoice(id: mix.id.uuidString, title: mix.name, symbol: "speaker.wave.2",
                       section: "Saved mixes", annotation: "\(mix.channelCount) ch", checked: active == .saved(mix.id),
                       preview: mix.settings.transferred(from: mix.speakerMap, to: model.field.speakerLayout(d)).preview(replacing: d.settings)) {
                model.applyMix(mix)
            }
        }
        let suggested = curves.map { preset in
            DeskChoice(id: "tone." + preset.id, title: preset.name, symbol: "waveform",
                       detail: preset.detail, section: "EQ only", checked: active == nil && d.settings.equalizer == preset.eq,
                       preview: "Changes output EQ only · Keeps routing and trims", curve: preset.eq) {
                model.applySound(preset, to: target)
            }
        }
        let more = DeskChoice(id: "tone.library", title: "All EQ presets…", symbol: "slider.horizontal.3") {
            model.present(.equalizer(target))
        }
        let choices = tailored + suggested + [more] + factory + saved + other
        let match = choices.first(where: \.checked)
        return DeskPicker(label: "Presets", value: match?.title, symbol: match?.symbol ?? "slider.vertical.3",
                          width: 377, note: "Use Undo to restore this output’s previous mix.",
                          choices: choices).frame(width: 168)
    }

    func setting<T>(_ key: WritableKeyPath<CenterMixSettings, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { model.field.output(id)?.settings[keyPath: key] ?? fallback },
                set: { v in model.changeOutput(id, key: "setting-\(key)") { $0.settings[keyPath: key] = v } })
    }

    private func mix(_ d: Destination) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                OutputGlyph(output: d, size: 34)
                Text(d.isVirtual ? "Mac input · Stereo" : "\(d.channels) channels")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.label)
                Spacer()
                EQLauncher(model: model, target: .output(d.id), title: "Output EQ")
                Toggle("Limiter", isOn: setting(\.hardLimit, true)).toggleStyle(DeskSwitch()).accessibilityLabel("Limiter")
                    .help("Limit this output to full scale")
            }
            DividerLine()
            let layout = model.field.speakerLayout(d)
            let front = layout.left != nil && layout.right != nil
            if front || (layout.left != nil && d.channels == 1) {
                parameter(d.channels == 1 ? "Level" : "Front level", setting(\.dryGain, 1), range: 0 ... 1.5, defaultValue: 1,
                          value: "\(Int((d.settings.dryGain * 100).rounded()))%", step: 0.01)
            }
            if layout.center != nil {
                if front {
                    parameter("Center send", setting(\.centerSend, 0), range: 0 ... 6, defaultValue: 0,
                              value: String(format: "%.2f×", d.settings.centerSend), step: 0.01)
                }
                HStack(spacing: 16) {
                    Text("Center bass filter").frame(width: 137, alignment: .leading)
                    FilterStrip(model: model, target: .center(id))
                }.padding(.trailing, 6)
                if front {
                    Toggle("Keep the original center channel", isOn: setting(\.preserveExistingCenter, true)).toggleStyle(DeskSwitch())
                        .accessibilityLabel("Keep the original center channel")
                }
            } else if d.channels == 2 && front {
                parameter("Dialogue focus", setting(\.stereoCenterFocus, 0), range: 0 ... 1, defaultValue: 0,
                          value: "\(Int((d.settings.stereoCenterFocus * 100).rounded()))%", step: 0.01)
                Text("Focus adds the part that both stereo channels share. Set it to zero for an unaltered stereo image.")
                    .foregroundStyle(Ink.label).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            if d.isVirtual {
                HStack(alignment: .top, spacing: 14) {
                    Text("Monitor on").foregroundStyle(Ink.label)
                        .padding(.top, 6)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), alignment: .leading)], alignment: .leading) {
                        ForEach(model.field.monitors) { monitor in
                            let active = model.field.paths.first { $0.from == id && $0.to == monitor.id }
                            Button {
                                if let active { model.remove(active.id) }
                                else { model.connect(id, to: monitor.id); dismiss() }
                            } label: { Text(monitor.name).lineLimit(1) }
                                .buttonStyle(TactileButton(primary: active != nil))
                                .disabled(active == nil && !model.field.canConnect(id, to: monitor.id))
                                .help(active != nil ? "Stop monitoring on \(monitor.name)" :
                                    model.field.canConnect(id, to: monitor.id) ? "Monitor on \(monitor.name)" :
                                    "Check for a feedback loop or a full desk.")
                        }
                        if model.field.monitors.isEmpty { Text("Add an output first.").foregroundStyle(Ink.label) }
                    }
                }
            }
        }.padding(.horizontal, 2).padding(.top, 4)
    }

    private func parameter(_ name: String, _ binding: Binding<Float>, range: ClosedRange<Float>,
                           defaultValue: Float, value: String, step: Float) -> some View {
        HStack(spacing: 16) {
            Text(name).frame(width: 137, alignment: .leading)
            Fader(value: binding, range: range, label: name, reset: defaultValue, step: step, spoken: value)
            Text(value).font(Ink.mono(12)).foregroundStyle(Ink.bright).frame(width: 86, alignment: .trailing)
        }.padding(.trailing, 6)
    }

    private func channels(_ d: Destination) -> some View {
        VStack(spacing: d.channels > 4 ? 3 : 8) {
            HStack {
                LabelPlate("Channel trims")
                if !d.isVirtual {
                    Text("Lower the volume before testing a speaker.")
                        .font(.system(size: 12)).foregroundStyle(Ink.label).padding(.leading, 12)
                }
                Spacer()
                Button("Reset all") { model.changeOutput(id) { $0.settings.channelControls = .init(channelCount: $0.channels) } }
                    .buttonStyle(TactileButton(quiet: true, height: 26))
            }
            ForEach(d.settings.channelControls.controls) { c in
                ChannelRow(model: model, dest: d, control: c)
            }
        }.padding(.horizontal, 2)
    }

    private enum SendEnd: String { case from = "From", to = "To" }

    private func sendConflict(_ d: Destination, from: Int, to: Int) -> String? {
        if from >= d.channels || to >= d.channels { return "Select two channels" }
        if from == to { return "Same channel" }
        let sends = d.settings.channelSends.sends
        if sends.contains(where: { $0.sourceChannel == from && $0.destinationChannel == to }) { return "Already added" }
        if sends.count >= ChannelSendSet.maxSendCount { return "No free slots" }
        return nil
    }

    private func sends(_ d: Destination) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                picker(d, .from)
                Image(systemName: "arrow.right").foregroundStyle(Ink.secondary)
                picker(d, .to)
                Button("Add send") {
                    do {
                        let next = try d.settings.channelSends.adding(connections: [
                            ChannelConnection(sourceChannel: from, destinationChannel: to)
                        ], channelCount: d.channels)
                        model.changeOutput(id) { $0.settings.channelSends = next }
                    } catch { model.report(error.localizedDescription) }
                }.buttonStyle(TactileButton(height: 32))
                    .disabled(sendConflict(d, from: from, to: to) != nil)
                    .help(sendConflict(d, from: from, to: to) ?? "Add a copy at −18 dB")
                Spacer()
                if !model.groupRouteSuggestions.isEmpty { GroupRoutingMenu(model: model) }
            }
            if d.channels < 2 {
                Text("Choose an output with two or more channels to add sends.").foregroundStyle(Ink.label)
            } else if d.settings.channelSends.sends.isEmpty {
                Text("Add a quieter copy of one channel to another. Every send has its own level and high-pass filter.")
                    .font(.system(size: 13)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(d.settings.channelSends.sends) { send in
                SendRow(model: model, dest: d, send: send)
            }
        }.padding(.horizontal, 2).padding(.top, 4)
    }

    private func picker(_ d: Destination, _ end: SendEnd) -> some View {
        let selection = end == .from ? $from : $to
        return DeskPicker(label: end.rawValue, value: selection.wrappedValue < d.channels ? model.field.speakerName(d.id, selection.wrappedValue) : "Choose",
                   face: .recessed, width: 274, choices: (0 ..< d.channels).map { i in
            let note = sendConflict(d, from: end == .from ? i : from, to: end == .to ? i : to)
            return DeskChoice(id: "\(i)", title: model.field.speakerName(d.id, i), annotation: note,
                              checked: i == selection.wrappedValue) {
                selection.wrappedValue = i
            }
        }).frame(width: 145)
    }
}

private struct SignalDetails: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var bank: MeterBank
    let output: Destination

    private var status: String {
        if model.unavailable.contains(output.id) { return "Disconnected" }
        if !model.isRouteActive { return "Audio stopped" }
        if output.isVirtual { return "Published" }
        if model.field.headphoneID == output.id && model.listening != nil { return "Listening" }
        return "Monitoring"
    }

    var body: some View {
        let rate = model.inventory.outputs.first { $0.uid == output.uid }?.sampleRate
        let channels = bank.values.channels[output.id] ?? []
        let levels = bank.raw
        VStack(alignment: .leading, spacing: output.channels > 2 ? 8 : 11) {
            HStack {
                Text(status).foregroundStyle(Ink.bright)
                Spacer()
                Text("Mixer 48 kHz")
                if let rate { Text(String(format: "·  Device %g kHz", rate / 1000)) }
            }
            DividerLine()
            HStack {
                LabelPlate("Output peaks")
                Spacer()
                Text("\(levels.consumed[output.id] ?? 0) frames played").monospacedDigit()
            }
            ForEach(0 ..< output.channels, id: \.self) { i in
                let peak = channels.indices.contains(i) ? channels[i] : 0
                HStack(spacing: 12) {
                    Text("\(i + 1)  \(model.field.speakerName(output.id, i))")
                        .frame(width: 148, alignment: .leading)
                    SignalMeter(bank: bank, id: output.id, channel: i, segments: 66).frame(height: 9)
                    Text(peak > 0 ? String(format: "%.1f dBFS", 20 * log10(peak)) : "−∞ dBFS")
                        .font(Ink.mono(11)).frame(width: 90, alignment: .trailing)
                }
            }
            DividerLine()
            LabelPlate("All active devices")
            HStack(spacing: 24) {
                Text("\(levels.blocks) blocks")
                Text("\(levels.late) late")
                Text("\(levels.underruns) underruns")
                Text("\(levels.overruns) overruns")
            }.font(Ink.mono(11.5))
            if output.isVirtual {
                Text("Select \(output.name) in your other app while CenterField is running.")
            }
        }
        .font(.system(size: 12.5)).foregroundStyle(Ink.label).padding(.horizontal, 2).padding(.vertical, 6)
    }
}

struct ChannelRow: View {
    @ObservedObject var model: CenterFieldViewModel
    let dest: Destination
    let control: ChannelControl
    @State private var over = false
    private var index: Int { control.channelIndex }
    private func modify(key: String? = nil, _ edit: (inout ChannelControl) -> Void) {
        model.changeOutput(dest.id, key: key) { d in
            guard d.settings.channelControls.controls.indices.contains(index) else { return }
            edit(&d.settings.channelControls.controls[index])
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.field.speakerName(dest.id, index)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                SignalMeter(bank: model.meters, id: dest.id, channel: index, segments: 20).frame(height: 4)
            }.frame(width: 111, alignment: .leading)
            Fader(value: Binding(get: { control.gainDecibels }, set: { v in modify(key: "ch\(index)") { $0.gainDecibels = v } }),
                  label: "Channel \(index + 1) trim", tinted: !control.isMuted)
            Text("\(Ink.db(control.gainDecibels)) dB").font(Ink.mono(11)).frame(width: 69, alignment: .trailing)
            EQLauncher(model: model, target: .channel(dest, index), mini: true)
            Button("M") { modify { $0.isMuted.toggle() } }.buttonStyle(TactileButton(primary: control.isMuted, height: 25))
                .accessibilityLabel("Mute channel \(index + 1)").accessibilityValue(control.isMuted ? "On" : "Off").help("Mute this channel")
            Button("S") { modify { $0.isSoloed.toggle() } }.buttonStyle(TactileButton(primary: control.isSoloed, height: 25))
                .accessibilityLabel("Solo channel \(index + 1)").accessibilityValue(control.isSoloed ? "On" : "Off").help("Solo this channel")
            if !dest.isVirtual {
                ToolButton(model.testingChannel == index ? "stop.fill" : "play.fill", "Test channel \(index + 1)",
                           lit: model.testingChannel == index) { model.toggleChannelTest(index) }
                    .disabled(model.unavailable.contains(dest.id))
            }
            ToolButton("arrow.counterclockwise", "Reset channel \(index + 1)") {
                modify { $0 = ChannelControl(channelIndex: index) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, dest.channels > 4 ? 2 : 10)
        .background(.white.opacity(over ? 0.067 : 0.035), in: RoundedRectangle(cornerRadius: dest.channels > 4 ? 6 : 10))
        .onHover { over = $0 }
    }
}

struct SendRow: View {
    @ObservedObject var model: CenterFieldViewModel
    let dest: Destination
    let send: ChannelSend
    @State private var over = false
    private func set(_ key: String? = nil, _ body: (inout ChannelSend) -> Void) {
        model.changeOutput(dest.id, key: key.map { send.id.uuidString + $0 }) { out in
            if let i = out.settings.channelSends.sends.firstIndex(where: { $0.id == send.id }) {
                body(&out.settings.channelSends.sends[i])
            }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle("Enable send", isOn: Binding(get: { send.isEnabled }, set: { v in set { $0.isEnabled = v } }))
                    .toggleStyle(DeskSwitch(iconOnly: true))
                    .accessibilityLabel("Enable send from \(model.field.speakerName(dest.id, send.sourceChannel)) to \(model.field.speakerName(dest.id, send.destinationChannel))")
                Text("\(model.field.speakerName(dest.id, send.sourceChannel)) → \(model.field.speakerName(dest.id, send.destinationChannel))")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                EQLauncher(model: model, target: .send(dest.id, send.id), mini: true)
                ToolButton("minus.circle", "Remove send from \(model.field.speakerName(dest.id, send.sourceChannel)) to \(model.field.speakerName(dest.id, send.destinationChannel))") { model.changeOutput(dest.id) { $0.settings.channelSends.remove(id: send.id) } }
            }
            HStack(spacing: 10) {
                Fader(value: Binding(get: { send.gainDecibels }, set: { v in set("gain") { $0.gainDecibels = v } }),
                      label: "Send gain from \(model.field.speakerName(dest.id, send.sourceChannel)) to \(model.field.speakerName(dest.id, send.destinationChannel))", reset: -18, tinted: send.isEnabled)
                Text("\(Ink.db(send.gainDecibels)) dB").font(Ink.mono(11)).frame(width: 70)
                VerticalRule()
                FilterStrip(model: model, target: .send(output: dest.id, id: send.id),
                            tinted: send.isEnabled)
                    .frame(width: 288)
            }
        }.padding(12).background(.white.opacity(over ? 0.067 : 0.035), in: RoundedRectangle(cornerRadius: 10))
            .onHover { over = $0 }
    }
}
