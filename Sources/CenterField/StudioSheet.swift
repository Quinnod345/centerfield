import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CenterFieldCore

struct StudioSheet: View {
    @ObservedObject var model: CenterFieldViewModel
    let editor: Editor
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var search = ""
    @State private var error: String?
    @State private var connecting: AirPlayReceiver?
    @StateObject private var nearby = AirPlaySearch()
    var heading: String {
        switch editor {
        case .source: "Add source"
        case .destination: "Add output"
        case .input: "New Mac input"
        case .rename: "Rename Mac input"
        case .scenes: "Scenes"
        case .output(let id): model.field.name(id)
        case .listen: "Headphone listen"
        }
    }

    private var closeTitle: String {
        switch editor {
        case .input, .rename: "Cancel"
        default: "Done"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(heading).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                Spacer()
                ToolButton("questionmark.circle", "Help with \(heading)") {
                    model.present(.help(model.expandedFilter == nil ? editor.topic(page: model.outputPage) : .filters))
                }
                Button(closeTitle) { dismiss() }.buttonStyle(TactileButton())
                    .accessibilityLabel("Close \(heading)")
            }.padding(.horizontal, 22).padding(.vertical, 17)
            DividerLine()
            Group {
                switch editor {
                case .source: sources
                case .destination: deviceList(destinations)
                case .input(let id): inputForm(from: id)
                case .rename(let id): inputForm(renaming: id)
                case .scenes: scenes
                case .output(let id): OutputEditor(model: model, id: id)
                case .listen: deviceList(listen)
                }
            }
            if let error {
                Text(error).foregroundStyle(Ink.bright).padding(.horizontal, 22).padding(.bottom, 16)
            }
        }.frame(width: sheetWidth)
        .onDisappear { nearby.stop() }
        .onChange(of: heading) { nearby.stop() }
        .onExitCommand {
            if GripView.cancelActive() { return }
            if model.expandedFilter != nil { model.expandedFilter = nil }
            else { dismiss() }
        }
    }

    var sheetWidth: CGFloat {
        if case .output = editor { return 704 }
        return 466
    }

    private func deviceList<Content: View>(_ content: Content) -> some View {
        // Fit a nearby speaker and the first wired monitor at minimum window
        // height. Reserve space for connection errors before enabling scrolling.
        let limit: CGFloat = error == nil ? 464 : 400
        return ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }.frame(height: limit)
        }
        .frame(maxHeight: limit)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var sources: some View {
        let existing = Set(model.field.sources.map(\.kind))
        let apps = AppLibrary.shared.apps(model.inventory).filter { !existing.contains($0.kind) && matches($0.name) }
        let inputs = AppLibrary.shared.inputs(model.inventory).filter { !existing.contains($0.kind) && matches($0.name) }
        let tones = [440, 750, 1500].filter { !existing.contains(.tone(Float($0))) && matches("Test tone \($0) Hz") }
        return VStack(alignment: .leading, spacing: 14) {
            DeskField(prompt: "Search apps and devices", text: $search, search: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if !existing.contains(.system) && matches("System audio") {
                        sourceRow(.init(name: "System audio", kind: .system), detail: "Mix of apps without their own connections")
                    }
                    if !apps.isEmpty { LabelPlate("Applications").padding(.top, 6) }
                    if apps.isEmpty && inputs.isEmpty && tones.isEmpty && (existing.contains(.system) || !matches("System audio")) {
                        Text("No other sources match this search.").foregroundStyle(Ink.label).padding(.vertical, 12)
                    }
                    ForEach(apps) { app in
                        sourceRow(app, detail: isPlaying(app) ? "Playing now" : "App audio")
                    }
                    Button("Choose application…") { chooseApplication() }
                        .buttonStyle(TactileButton(quiet: true))
                    if !inputs.isEmpty {
                        LabelPlate("Audio devices").padding(.top, 10)
                        ForEach(inputs) { s in
                            sourceRow(s, detail: "\(s.channels) channels · Microphone access required")
                        }
                    }
                    if !tones.isEmpty { LabelPlate("Test signals").padding(.top, 10) }
                    ForEach(tones, id: \.self) { frequency in
                        sourceRow(.init(name: "\(frequency) Hz", kind: .tone(Float(frequency))), detail: "Sine wave at −36 dBFS")
                    }
                }.padding(.horizontal, 2).padding(.bottom, 8)
            }.frame(height: 346)
        }.padding(20)
    }

    func isPlaying(_ s: FieldSource) -> Bool {
        if case .application(let id) = s.kind {
            return model.processes.contains { $0.bundleID == id && $0.isRunningOutput }
        }
        return false
    }

    func matches(_ value: String) -> Bool { search.isEmpty || value.localizedCaseInsensitiveContains(search) }
    func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.prompt = "Add source"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !id.hasPrefix("dev.centerfield.") else { return }
        model.addSource(.init(name: url.deletingPathExtension().lastPathComponent, kind: .application(id)))
        dismiss()
    }

    private func sourceRow(_ s: FieldSource, detail: String) -> some View {
        ChoiceRow(name: s.name, detail: detail, action: { model.addSource(s); dismiss() }) {
            SourceGlyph(source: s, size: 33)
        }
    }

    private var destinations: some View {
        let available = model.inventory.outputs.filter { d in !d.isAirPlay && !model.field.monitors.contains { $0.uid == d.uid } }
        let missing = model.document.profiles.filter { p in
            !model.inventory.outputs.contains { $0.uid == p.deviceUID } && !model.field.monitors.contains { $0.uid == p.deviceUID }
        }
        return VStack(alignment: .leading, spacing: 12) {
            ChoiceRow(name: "New Mac input", detail: "Send a stereo mix to a call, stream or recording.", action: {
                model.editor = .input(model.pendingSource)
            }) { Emblem().frame(width: 30, height: 30) }
            airPlay
            LabelPlate("Monitors").padding(.top, 10)
            if available.isEmpty {
                Text("All connected outputs are on the desk. Connect another device to add a monitor.")
                    .font(.system(size: 13)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(available) { device in
                ChoiceRow(name: device.name, detail: "\(device.outputChannelCount) channels", action: {
                    model.addMonitor(device); dismiss()
                }) { OutputGlyph(output: Destination(device), size: 32) }
            }
            if !missing.isEmpty {
                LabelPlate("Saved devices").padding(.top, 10)
                ForEach(missing) { p in
                    let d = Destination(saved: p)
                    ChoiceRow(name: d.name, detail: "\(p.channelCount) channels · Disconnected", action: {
                        model.change { $0.outputs.append(d) }
                        model.select(.output(d.id)); dismiss()
                    }) { OutputGlyph(output: d, size: 32) }
                }
            }
        }.padding(22)
    }

    private var airPlay: some View {
        let active = model.inventory.outputs.filter(\.isAirPlay)
        let waiting = model.inventory.receivers.filter { candidate in !active.contains { $0.name == candidate.name } }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                LabelPlate("AirPlay")
                Spacer()
                FindSpeakersButton(search: nearby, review: model.isReview)
                Button("Sound settings…") {
                    NearbySpeakers.openSound(review: model.isReview)
                }.buttonStyle(TactileButton(quiet: true))
                    .help("Choose a receiver macOS manages. It will appear here when connected.")
            }
            if active.isEmpty && waiting.isEmpty && nearby.phase == .idle {
                Text("Choose a speaker in Control Center → Sound. When macOS connects it, add it here.")
                    .font(.system(size: 12)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(active) { device in
                let added = model.field.monitors.contains { $0.uid == device.uid }
                ChoiceRow(name: device.name, detail: added ? "On the desk" : "AirPlay · \(device.outputChannelCount) channels",
                          action: { model.addMonitor(device); dismiss() }) {
                    Image(systemName: "airplayaudio").font(.system(size: 21)).foregroundStyle(Ink.bright)
                }
            }
            ForEach(waiting) { receiver in
                let busy = receiver.id == connecting?.id
                ChoiceRow(name: receiver.name,
                          detail: busy ? "Connecting…" : receiver.needsPairing ? "Pair in Sound settings" : "Connect with AirPlay",
                          action: {
                    if receiver.needsPairing {
                        NearbySpeakers.openSound(review: model.isReview)
                    } else { error = nil; connecting = receiver }
                }) { Image(systemName: "airplayaudio").font(.system(size: 21)) }.disabled(connecting != nil)
            }
            NearbySpeakers(search: nearby, inventory: model.inventory, review: model.isReview, compact: false)
        }
        .task(id: connecting?.id) {
            guard let receiver = connecting else { return }
            do { try await model.connectReceiver(receiver) }
            catch where !Task.isCancelled { self.error = error.localizedDescription }
            catch { return }
            if connecting == receiver { connecting = nil }
        }
    }

    private func inputForm(from: UUID? = nil, renaming: UUID? = nil) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("While audio runs, this name appears as a stereo microphone in other apps on this Mac.")
                .font(.system(size: 13)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            DeskField(prompt: "Input name", text: $name, symbol: "mic")
            if let from {
                Text("Source · \(model.draftSource?.name ?? model.field.name(from))").foregroundStyle(Ink.bright)
            }
            HStack {
                Spacer()
                Button(renaming == nil ? "Create input" : "Rename") {
                    let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if value.isEmpty || value.count > 64 || model.field.inputs.contains(where: {
                        $0.id != renaming && $0.name.caseInsensitiveCompare(value) == .orderedSame
                    }) {
                        error = "Use a unique name of up to 64 characters."
                        return
                    }
                    if let renaming { model.changeOutput(renaming) { $0.name = value } }
                    else if !model.addInput(value, from: from) { error = model.status; return }
                    dismiss()
                }.buttonStyle(TactileButton(primary: true, height: 33)).keyboardShortcut(.defaultAction)
            }
        }.padding(22).onAppear {
            if let renaming { name = model.field.name(renaming) }
            else {
                name = "CenterField"
                var n = 2
                while model.field.inputs.contains(where: { $0.name == name }) { name = "CenterField \(n)"; n += 1 }
            }
        }
    }

    private var scenes: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DeskField(prompt: "Name this layout", text: $name, symbol: "square.stack.3d.up")
                Button("Save scene") { model.saveScene(named: name); dismiss() }
                    .buttonStyle(TactileButton(primary: true, height: 31)).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    LabelPlate("Saved scenes").padding(.top, 6)
                    if model.document.scenes.isEmpty {
                        Text("A scene saves every source, connection and output.").foregroundStyle(Ink.label)
                            .frame(maxWidth: .infinity, alignment: .leading).font(.system(size: 12.5)).padding(.vertical, 6)
                    }
                    ForEach(model.document.scenes) { scene in
                        HStack {
                            ChoiceRow(name: scene.name, detail: "\(scene.field.sources.count) sources · \(scene.field.paths.count) paths",
                                      action: { model.recall(scene); dismiss() }) { Image(systemName: "square.stack.3d.up") }
                            DeskPicker(label: "Scene options for \(scene.name)", face: .more, choices: [
                                DeskChoice(id: "update", title: "Update from current mix", symbol: "arrow.triangle.2.circlepath") {
                                    model.saveScene(named: scene.name, replacing: scene.id)
                                },
                                DeskChoice(id: "remove", title: "Remove scene", symbol: "trash") {
                                    model.deleteScene(scene.id)
                                }
                            ])
                        }
                    }
                    if !model.document.mixes.isEmpty {
                        LabelPlate("Output mixes").padding(.top, 15)
                        Text("Apply to \(model.selectedOutput?.name ?? "the selected output"). Original layouts are preserved.")
                            .foregroundStyle(Ink.label).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                        ForEach(model.document.mixes) { mix in
                            ChoiceRow(name: mix.name, detail: "\(mix.channelCount) channels · \(mix.settings.channelSends.sends.count) sends",
                                      action: { model.applyMix(mix); dismiss() }) { Image(systemName: "speaker.wave.2") }
                                .disabled(model.selectedOutput == nil)
                        }
                    }
                }
            }.frame(height: min(312, (model.document.scenes.isEmpty ? 72 : 26 + CGFloat(model.document.scenes.count) * 56)
                + (model.document.mixes.isEmpty ? 0 : 85 + CGFloat(model.document.mixes.count) * 56)))
            .scrollBounceBehavior(.basedOnSize)
        }.padding(22)
    }

    private var listen: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Choose the device your headphones are connected to. While listening, this replaces only that monitor’s mix. Any selected speakers will play the cue out loud.")
                .font(.system(size: 13)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            ForEach(model.inventory.outputs.filter { device in
                let pair = device.speakerMap.resolvingUnlabelledChannels
                return pair.left != nil && pair.right != nil
            }) { device in
                let selected = model.field.headphoneID.flatMap { model.field.output($0)?.uid } == device.uid
                ChoiceRow(name: device.name, detail: selected ? "Selected" : "\(device.outputChannelCount) channels",
                          action: { model.addMonitor(device, cue: true); dismiss() }) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "headphones")
                        .font(.system(size: 21)).foregroundStyle(selected ? Ink.accent : Ink.label)
                }
            }
            if let id = model.field.headphoneID {
                Button("Clear \(model.field.name(id))") {
                    model.change { $0.headphoneID = nil }; dismiss()
                }.buttonStyle(TactileButton())
            }
            DividerLine()
            Text("Drag the headphones to a source, cable or output. Release to return. Option-release holds the cue until you press Escape.")
                .font(.system(size: 12)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
        }.padding(22)
    }
}

struct ChoiceRow<Icon: View>: View {
    let name: String
    let detail: String
    let action: () -> Void
    @ViewBuilder var icon: () -> Icon
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon().frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Ink.label).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.secondary)
            }.padding(.horizontal, 10).frame(height: 50)
                .background(.white.opacity(hover && enabled ? 0.095 : 0.037), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(.rect)
        }.buttonStyle(DeskPress(lightsOnHover: false)).onHover { hover = $0 }.accessibilityLabel(name).accessibilityHint(detail).help(name)
    }
}
