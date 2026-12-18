import AppKit
import SwiftUI
import CenterFieldCore

@MainActor
final class AppLibrary {
    static let shared = AppLibrary()
    private var sources = [SourceKind: FieldSource]()
    private var icons = [String: NSImage]()
    private func source(_ name: String, _ kind: SourceKind, channels: Int = 2) -> FieldSource {
        if let s = sources[kind], s.channels == channels { return s }
        let s = FieldSource(name: name, kind: kind, channels: channels)
        sources[kind] = s
        return s
    }

    func icon(_ bundle: String) -> NSImage? {
        if let image = icons[bundle] { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        icons[bundle] = icon
        return icon
    }

    func apps(_ inventory: Inventory) -> [FieldSource] {
        var result: [FieldSource] = []
        var seen = Set<String>()
        func append(_ name: String, _ bundle: String) {
            guard !bundle.isEmpty, !bundle.hasPrefix("dev.centerfield."), !seen.contains(bundle),
                  !bundle.contains(".helper."), !bundle.hasSuffix(".helper"), icon(bundle) != nil else { return }
            seen.insert(bundle)
            result.append(source(name, .application(bundle)))
        }
        for app in inventory.processes.filter(\.isRunningOutput) {
            if let bundle = app.bundleID { append(app.name, bundle) }
        }
        for (name, bundle) in [("Music", "com.apple.Music"), ("Safari", "com.apple.Safari"),
                               ("Podcasts", "com.apple.podcasts"), ("FaceTime", "com.apple.FaceTime"),
                               ("QuickTime Player", "com.apple.QuickTimePlayerX")] { append(name, bundle) }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let bundle = app.bundleIdentifier, let name = app.localizedName { append(name, bundle) }
        }
        for app in inventory.processes {
            if let bundle = app.bundleID { append(app.name, bundle) }
        }
        return result
    }

    func inputs(_ inventory: Inventory) -> [FieldSource] {
        inventory.inputs.map { source($0.name, .input($0.uid), channels: $0.channels) }
    }

    func suggestions(_ model: CenterFieldViewModel) -> [FieldSource] {
        guard model.preferences.quickAdd, model.field.sources.count < 3 else { return [] }
        let existing = Set(model.field.sources.map(\.kind))
        return apps(model.inventory).filter { !existing.contains($0.kind) }
    }
}

struct SourceGlyph: View {
    let source: FieldSource
    var size: CGFloat = 39
    var body: some View {
        Group {
            if case .application(let id) = source.kind, let icon = AppLibrary.shared.icon(id) {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                let icon = switch source.kind {
                case .system: "macbook"
                case .application: "app.dashed"
                case .input: "microphone.fill"
                case .tone: "waveform.path"
                }
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                        .fill(.linearGradient(colors: [Color(white: 0.35), Color(white: 0.21)],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: size * 0.23).strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
                    Image(systemName: icon).font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(Ink.paper)
                }.padding(size * 0.055)
            }
        }.frame(width: size, height: size).shadow(color: .black.opacity(0.28), radius: 1.8, y: 2)
    }
}

struct OutputGlyph: View {
    let output: Destination
    var headphones = false
    var size: CGFloat = 40
    var body: some View {
        ZStack {
            if output.isVirtual {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.linearGradient(colors: [Color(white: 0.27), Ink.dark], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.2), lineWidth: 0.75))
                Emblem().padding(8)
            } else if output.uid.hasPrefix("airplay:") || output.uid.hasPrefix("dev.centerfield.airplay.") {
                Image(systemName: "airplayaudio").font(.system(size: size * 0.70, weight: .medium)).foregroundStyle(Ink.paper)
            } else if headphones || output.name.localizedCaseInsensitiveContains("airpod") || output.name.localizedCaseInsensitiveContains("headphone") {
                Image(systemName: "headphones").font(.system(size: size * 0.72, weight: .medium)).foregroundStyle(Ink.paper)
            } else {
                HStack(spacing: size * 0.075) {
                    ForEach(0 ..< 2, id: \.self) { _ in
                        VStack(spacing: size * 0.1) {
                            Circle().fill(.black).frame(width: size * 0.11, height: size * 0.11)
                                .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 0.8))
                            Circle().fill(.radialGradient(colors: [Color(white: 0.59), .black, Color(white: 0.29), .black],
                                                          center: .center, startRadius: 0, endRadius: size * 0.16))
                                .frame(width: size * 0.31, height: size * 0.31)
                                .overlay(Circle().stroke(.black, lineWidth: 0.9))
                        }
                        .frame(width: size * 0.42, height: size * 0.82)
                        .background(LinearGradient(colors: [Color(white: 0.44), Color(white: 0.24)], startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.24), lineWidth: 0.7))
                    }
                }
            }
        }.frame(width: size, height: size).shadow(color: .black.opacity(0.5), radius: 2, y: 2)
    }
}

struct SourceNode: View {
    @ObservedObject var model: CenterFieldViewModel
    let source: FieldSource
    var emphasized: Bool
    var shortcut = false
    var hover: Bool
    /// 0 on the desk. At 1 the source stands in the room's rail as its icon and meter.
    var rail: CGFloat = 0
    /// The width the source has on the desk, so its contents never reflow on the way.
    var full: CGFloat?
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var subtitle: String {
        let channels = source.channels == 2 ? "Stereo" : source.channels == 1 ? "Mono" : "\(source.channels) channels"
        if model.unavailable.contains(source.id) {
            if source.channels > 2 && (source.kind == .system || source.isApp) {
                return "Needs \(source.channels)-ch output"
            }
            return "Waiting for audio"
        }
        switch source.kind {
        case .system:
            let separate = model.field.sources.contains { s in
                if case .application = s.kind { return model.field.paths.contains { $0.from == s.id } }
                return false
            }
            return separate ? "Other apps  ·  \(channels)" : "All apps  ·  \(channels)"
        case .application: return channels + "  ·  App"
        case .input: return channels + "  ·  Input"
        case .tone: return "Test tone"
        }
    }

    private var compactStatus: String {
        if subtitle == "Waiting for audio" { return "Waiting" }
        if subtitle.hasPrefix("Needs") { return "Needs \(source.channels) ch" }
        if source.kind == .system { return subtitle.hasPrefix("Other") ? "Other apps" : "All apps" }
        if case .tone = source.kind { return "Test tone" }
        return source.channels == 2 ? "Stereo" : source.channels == 1 ? "Mono" : "\(source.channels) ch"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: shortcut ? 9 : 11) {
                SourceGlyph(source: source, size: shortcut ? 29 : 40)
                    .scaleEffect(hover && !reduced ? 1.055 : 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.name).font(.system(size: shortcut ? 13 : 14, weight: shortcut ? .medium : .semibold))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(shortcut && !hover ? Ink.label : Ink.paper)
                    if !shortcut {
                        // The line says one thing or the other. A drop changes
                        // it inside an animation, and the old words fading
                        // through the new ones read as garbled text.
                        ViewThatFits(in: .horizontal) {
                            Text(subtitle).fixedSize().transition(.identity)
                            Text(compactStatus).fixedSize().transition(.identity)
                        }
                        .contentTransition(.identity)
                        .font(.system(size: 11.5))
                        .foregroundStyle(model.unavailable.contains(source.id) ? Ink.bright : Ink.label)
                        .lineLimit(1).help(subtitle)
                    }
                }.opacity(Double(max(0, 1 - rail * 2.5)))
                Spacer(minLength: 0)

            }
            .padding(.leading, 14).padding(.trailing, shortcut ? 22 : 56)
            .frame(width: rail > 0 ? full : nil).offset(x: -3 * rail)
            // The contents keep their desk width, so the tile has to be free to be narrower than they are.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).frame(height: shortcut ? 45 : 76)
            .clipped()
            .overlay(alignment: .bottom) {
                if !shortcut {
                    SignalMeter(bank: model.meters, id: source.id, segments: 36).frame(height: 3.5)
                        .padding(.horizontal, 19 - 10 * rail).padding(.bottom, 8)
                }
            }
            .background {
                if shortcut {
                    RoundedRectangle(cornerRadius: 10).fill(.white.opacity(hover ? 0.068 : 0.022))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.07), lineWidth: 0.75))
                } else { Surface(selected: emphasized, raised: hover) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false))
        // Named before the EQ button is laid over it, so that button keeps its own name.
        .accessibilityLabel(shortcut ? "Add \(source.name)" : "Source \(source.name), \(subtitle)")
        .help(shortcut ? "Add \(source.name) or drag its socket to an output" : "\(source.name) · Select to trace, right-click for options")
        .overlay(alignment: .trailing) {
            if !shortcut {
                EQLauncher(model: model, target: .source(source.id), mini: true)
                    .opacity((hover || source.equalizer?.active == true ? 1 : 0.65) * Double(max(0, 1 - rail * 2.5)))
                    .padding(.trailing, 18)
            }
        }
        .contextMenu {
            if shortcut { Button("Add \(source.name)", action: action) }
            else { SourceMenu(model: model, source: source) }
        }
    }
}

struct SourceMenu: View {
    @ObservedObject var model: CenterFieldViewModel
    let source: FieldSource
    var body: some View {
        ForEach(model.field.outputs) { output in
            if model.field.canConnect(source.id, to: output.id) {
                Button("Connect to \(output.name)") { model.connect(source.id, to: output.id) }
            }
        }
        Button("New Mac input…") { model.editor = .input(source.id) }
        Button("Source EQ…") { model.present(.equalizer(.source(source.id))) }
        Button("Listen before processing") { model.toggleListening(.source(source.id)) }
        if source.kind == .system || source.isApp {
            let device = model.inventory.outputs.first(where: { $0.id == model.inventory.defaultID })
            if (device?.outputChannelCount ?? 0) > 2 || source.channels != 2 {
                Divider()
                Button("Stereo mixdown") { model.setLayout(source.id, channels: 2) }
                if let device, device.outputChannelCount > 2 {
                    Button("\(device.name) · \(device.outputChannelCount) channels") {
                        model.setLayout(source.id, channels: device.outputChannelCount)
                    }
                }
            }
        }
        Divider()
        Button("Remove source") { model.remove(source.id) }
    }
}

struct OutputNode: View {
    static let height: CGFloat = 94
    @ObservedObject var model: CenterFieldViewModel
    let dest: Destination
    var emphasized: Bool
    var hover: Bool
    var offer: ConnectionOffer
    var select: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var description: String {
        if model.unavailable.contains(dest.id) { return "Disconnected" }
        if dest.isVirtual { return "Mac input · Stereo" }
        if let device = model.inventory.device(for: dest), device.isAirPlay { return "AirPlay · \(dest.channels) ch" }
        if let room = model.field.room, room.outputIDs.contains(dest.id) { return "\(room.layout.title) · Room" }
        if dest.id == model.field.headphoneID { return "Headphones" }
        return dest.channels == 2 ? "Stereo · Monitor" : "\(dest.channels) channels · Monitor"
    }

    private var compactDescription: String {
        if model.unavailable.contains(dest.id) || dest.id == model.field.headphoneID { return description }
        if dest.isVirtual { return "Mac input" }
        return dest.channels == 2 ? "Stereo" : "\(dest.channels) channels"
    }

    var body: some View {
        HStack(spacing: 10) {
            OutputGlyph(output: dest, headphones: model.field.headphoneID == dest.id, size: 36)
                .scaleEffect(hover && !reduced ? 1.055 : 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(dest.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.89).truncationMode(.middle)
                // One line or the other. A drop changes the desk inside an
                // animation, and two lines fading through each other in the
                // same place read as garbled text.
                if let action = offer.label {
                    Text(action).font(.system(size: 11.5, weight: .medium)).foregroundStyle(offer.accepts ? Ink.bright : Ink.paper)
                        .lineLimit(1).minimumScaleFactor(0.83)
                        .transition(.identity)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text(description).fixedSize().transition(.identity)
                        Text(compactDescription).lineLimit(1).minimumScaleFactor(0.86).transition(.identity)
                    }.font(.system(size: 11.5)).foregroundStyle(Ink.label)
                        .contentTransition(.identity)
                        .transition(.identity)
                }
            }
            Spacer(minLength: 0)
            ToolButton("slider.horizontal.3", "Mix \(dest.name)", size: 24) {
                model.editOutput(dest.id)
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.bottom, 15)
        .frame(maxWidth: .infinity).frame(height: Self.height)
        .overlay(alignment: .bottom) {
            HStack(spacing: 3) {
                ForEach(0 ..< min(dest.channels, 8), id: \.self) { i in
                    Text(abbreviation(i)).font(Ink.mono(9, .bold)).foregroundStyle(Ink.secondary)
                    SignalMeter(bank: model.meters, id: dest.id, channel: i, segments: max(3, 38 / max(1, dest.channels)))
                        .frame(height: 5.5)
                }
            }.padding(.horizontal, 20).padding(.bottom, 10)
        }
        .background(Surface(selected: emphasized, raised: hover))
        .contentShape(.rect)
        .onTapGesture(perform: select)
        .accessibilityElement(children: .contain).accessibilityLabel("Output \(dest.name)")
        .accessibilityAction { select() }
        .contextMenu {
            Button("Trace incoming paths") { model.select(.output(dest.id)) }
            Button("Output EQ…") { model.present(.equalizer(.output(dest.id))) }
            Button("Mix and channels…") { model.editOutput(dest.id) }
            Button("Listen to mix") { model.toggleListening(.output(dest.id)) }
            if dest.isVirtual {
                Button("Rename…") { model.editor = .rename(dest.id) }
                ForEach(model.field.monitors) { d in
                    if model.field.canConnect(dest.id, to: d.id) {
                        Button("Monitor on \(d.name)") { model.connect(dest.id, to: d.id) }
                    }
                }
            } else if dest.channels >= 2 {
                Button("Use for headphones") { model.change { $0.headphoneID = dest.id } }
            }
            Divider()
            Button("Remove output") { model.remove(dest.id) }
        }
        .help("\(dest.name) · Click to trace every incoming path")
    }

    func abbreviation(_ index: Int) -> String {
        if let seat = model.field.room?.speakers.first(where: { $0.address == .init(dest.id, index) }) {
            return seat.role.shortName
        }
        return switch model.field.speakerLayout(dest).role(for: index) {
        case .left: "L"
        case .right: "R"
        case .center: "C"
        case .lfe: "S"
        case .leftSurround: "Ls"
        case .rightSurround: "Rs"
        case .some(let role): role.shortName
        case nil: "\(index + 1)"
        }
    }
}
