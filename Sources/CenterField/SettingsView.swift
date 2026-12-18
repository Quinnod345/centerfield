import SwiftUI
import CenterFieldCore

enum SettingsPage: String, DeskTab {
    case general = "General", desk = "Desk", headphones = "Headphones", presets = "Presets"
    var title: String { rawValue }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .desk: "cable.connector"
        case .headphones: "headphones"
        case .presets: "waveform"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: CenterFieldViewModel
    @State private var page: SettingsPage = .general
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 0) {
            PanelHeading(title: "Settings")
            VStack(spacing: 17) {
                DeskTabs(name: "Settings", selection: $page)
                VStack(spacing: 0) {
                    switch page {
                    case .general: general
                    case .desk: desk
                    case .headphones: headphones
                    case .presets: presets
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                DividerLine()
                HStack(spacing: 8) {
                    if page == .headphones {
                        Text("Saved with this layout").foregroundStyle(Ink.label).font(.system(size: 12))
                    } else {
                        Button("Restore defaults") { model.preferences = DeskPreferences() }
                            .buttonStyle(TactileButton())
                            .disabled(model.preferences == DeskPreferences())
                            .help("Reset General, Desk and Presets preferences. Keeps all audio settings and scenes.")
                    }
                    Spacer()
                    ToolButton("questionmark.circle", "Settings help") {
                        model.present(.help(page == .headphones ? .headphones : page == .presets ? .suggestions : .settings))
                    }
                }.frame(height: 30)
            }.padding(.horizontal, 24).padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.slab)
    }

    private var general: some View {
        Group {
            preference("Show CenterField in the menu bar",
                       "Control audio, recall scenes and check connections from any app.", $model.preferences.showStatusItem)
            DividerLine()
            preference("Keep audio running when the desk closes",
                       "Quit to stop all routing. Audio starts off on each launch.", $model.preferences.keepPlaying)
            DividerLine()
            HStack(spacing: 14) {
                wording("Keyboard gain step", "Use ↑ and ↓ on a selected cable to change its level.")
                Spacer(minLength: 0)
                DeskPicker(label: "Keyboard gain step", value: model.preferences.step.label, face: .recessed, width: 148,
                           choices: DeskPreferences.Step.allCases.map { step in
                    DeskChoice(id: step.rawValue, title: step.label, checked: step == model.preferences.step) {
                        model.preferences.step = step
                    }
                }).frame(width: 100)
            }.frame(height: 77)
        }
    }

    private var desk: some View {
        Group {
            preference("Show Quick Add", "Suggest apps beside the sources when there’s room on the desk.", $model.preferences.quickAdd)
            DividerLine()
            preference("Show the dot grid", "Keep small alignment marks behind the connections.", $model.preferences.showGrid)
            DividerLine()
            preference("Animate signal on cables", reduced ?
                       "Reduce Motion is on in macOS. Meters still show the signal." :
                       "Show changes in level as light traveling along each cable. Meters stay on either way.", $model.preferences.animatedCables)
        }
    }

    private var presets: some View {
        Group {
            preference("Learn from my preset choices",
                       "Rank EQ curves using recent picks on this Mac. CenterField saves no audio for recommendations.",
                       $model.preferences.learnPresets)
            DividerLine()
            preference("Start with suggested and saved EQ",
                       "Keep the list short. Search or choose Show all presets for the full library.",
                       $model.preferences.suggestOnly)
            DividerLine()
            HStack(spacing: 14) {
                let count = model.document.tones?.choices.count ?? 0
                wording("Recent choices", count == 0 ? "No choices stored." :
                            "\(count) \(count == 1 ? "choice" : "choices") on this Mac. Clearing keeps saved curves.")
                Spacer(minLength: 0)
                Button("Clear choices", action: model.forgetToneChoices)
                    .buttonStyle(TactileButton()).disabled(count == 0)
                    .help("Forget the order of past preset choices. You can undo this.")
            }.frame(height: 77)
        }
    }

    private var cueDevice: Destination? { model.field.headphoneID.flatMap { model.field.output($0) } }

    private var headphones: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HeadphoneToken(active: model.listening != nil, diameter: 48)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Listen through").font(.system(size: 13.5, weight: .semibold))
                    Text(deviceDetail).font(.system(size: 12)).foregroundStyle(Ink.label)
                }
                Spacer(minLength: 0)
                DeskPicker(label: "Headphone output", value: cueDevice?.name ?? "None", face: .recessed,
                           width: 300, choices: devices).frame(width: 196)
                    .disabled(model.editor != nil)
            }.padding(.vertical, 8)
            DividerLine()
            HStack(spacing: 13) {
                Text("Listen level").font(.system(size: 13, weight: .medium))
                Fader(value: Binding(get: { model.field.cueGainDB }, set: { v in
                    model.change(key: "cue") { $0.cueGainDB = v }
                }), range: -60 ... 0, label: "Listen level", reset: -12)
                Text("\(Ink.db(model.field.cueGainDB)) dB")
                    .font(Ink.mono(12)).foregroundStyle(Ink.bright).frame(width: 69, alignment: .trailing)
            }
            Text(model.editor != nil ? "Finish editing on the desk to change the headphone output." :
                    "Choose the output your headphones use. While you listen, the cue replaces only this monitor’s mix. Speakers will play it out loud.")
                .font(.system(size: 12.5)).lineSpacing(2).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            if model.listening != nil {
                Button("Return to monitor mix") { model.listen(nil) }.buttonStyle(TactileButton())
            }
        }
    }

    private var deviceDetail: String {
        guard let cueDevice else { return "No monitor selected" }
        if model.unavailable.contains(cueDevice.id) { return "Disconnected" }
        return model.listening == nil ? "\(cueDevice.channels) channels" : "Listening now"
    }

    private var devices: [DeskChoice] {
        [DeskChoice(id: "clear", title: "None", checked: cueDevice == nil) { model.setHeadphones(nil) }] +
            model.inventory.outputs.filter { $0.outputChannelCount >= 2 }.map { device in
                DeskChoice(id: "device-\(device.uid)", title: device.name, symbol: "headphones",
                           detail: "\(device.outputChannelCount) channels", checked: cueDevice?.uid == device.uid) {
                    model.setHeadphones(device)
                }
            }
    }

    private func preference(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        HStack(spacing: 22) {
            wording(title, detail)
            Spacer(minLength: 0)
            Toggle(title, isOn: value).toggleStyle(DeskSwitch(iconOnly: true))
                .accessibilityLabel(title).accessibilityHint(detail)
        }.frame(height: 77)
    }

    private func wording(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(Ink.label)
                .lineSpacing(1).fixedSize(horizontal: false, vertical: true)
        }
    }
}
