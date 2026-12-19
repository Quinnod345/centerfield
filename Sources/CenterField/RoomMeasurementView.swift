import AVFoundation
import CenterFieldCore
import SwiftUI

struct RoomMeasurementView: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    private var mic: InputDevice? { editor.microphone }
    private var inputs: [InputDevice] { model.inventory.measurementInputs }

    private func duration(checking: Bool) -> TimeInterval? {
        RoomMeasurement.duration(of: editor.room, outputs: editor.draft.included,
                                 inventory: model.inventory, corrected: checking)
    }

    private var instructions: String {
        let purpose = editor.checking ? "check your corrections" : "measure timing and level"
        // A faint speaker's extra sweeps are not part of this estimate. The countdown below has them.
        let time = editor.listeningAgain ? "" : duration(checking: editor.checking).map { " in about \(Int(ceil($0))) seconds" } ?? ""
        return "Two soft sweeps per speaker \(purpose)\(time)."
    }

    private var checkHint: String {
        let time = duration(checking: true).map { " Allow about \(Int(ceil($0))) seconds." } ?? ""
        return "Check the actual spread without changing your delay or trim.\(time)"
    }

    var body: some View {
        HStack(spacing: 0) {
            RoomPlan(model: model, editor: editor)
            Ink.seam.frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(editor.checking ? "Checking sync" : "Measure from your seat").font(.system(size: 19, weight: .semibold))
                    Text(instructions)
                        .font(.system(size: 12.5)).lineSpacing(3).foregroundStyle(Ink.label)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.measuring { progress } else { controls }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 336).background(Ink.dark.opacity(0.25))
        }
    }

    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            LabelPlate("Microphone")
            HStack(spacing: 8) {
                DeskPicker(label: "Microphone", value: mic?.name ?? (inputs.isEmpty ? "No microphone" : "Choose microphone"),
                           face: .recessed, width: 298, choices: inputs.map { input in
                    DeskChoice(id: input.uid, title: input.name, detail: "\(input.channels) ch",
                               checked: input.uid == mic?.uid) {
                        editor.chooseMic(input)
                    }
                }).disabled(inputs.isEmpty)
                if let mic, mic.channels > 1 {
                    DeskPicker(label: "Microphone channel", value: "Ch \(editor.micChannel + 1)", face: .recessed, width: 164,
                               choices: (0..<mic.channels).map { i in
                        DeskChoice(id: "\(i)", title: "Channel \(i + 1)", checked: i == editor.micChannel) {
                            editor.chooseMic(mic, channel: i)
                        }
                    }).frame(width: 82)
                }
            }
        }
        DividerLine()
        tip("speaker.wave.1", "Lower speaker volume. Pause music and take off headphones before starting.")
        tip("mic", "Use one microphone at ear height. Keep it still and the room quiet.")
        if let reference = editor.room.speakerReference {
            if let saved = editor.savedMic {
                if saved == editor.measurementInput {
                    tip("waveform.badge.magnifyingglass", "Checking \(reference.count) positions. Place the mic in the same spot, facing the same way.")
                } else {
                    tip("waveform", "Timing and level only. Use the saved mic to check speaker positions.")
                    Button("Use saved microphone") { editor.chooseMic(saved.input, channel: saved.channel) }
                        .buttonStyle(TactileButton(quiet: true, height: 28))
                        .help("\(saved.input.name) · Channel \(saved.channel + 1)")
                }
            } else {
                tip("mic.slash", "Saved mic channel unavailable. Reconnect it to check positions or choose another input for timing and level only.")
            }
        } else if SpeakerReference.canLearn(editor.room) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Remember speaker positions", isOn: $editor.rememberPositions)
                    .toggleStyle(DeskSwitch()).accessibilityLabel("Remember speaker positions")
                    .help("Check each position by ear. Repeat with the mic in the same spot, facing the same way.")
                Text(editor.rememberPositions ?
                     "Check each speaker by ear first. Note the mic’s exact position and direction for next time." :
                     "Save reflection patterns to check for channel swaps next time. Audio is discarded.")
                    .font(.system(size: 11.8)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            tip("arrow.left.arrow.right", "Check left and right by ear in Layout. One microphone can’t tell direction.")
        }
        if model.isRouteActive {
            Button("Stop desk audio") { Task { await model.destroyRoute() } }
                .buttonStyle(TactileButton()).disabled(model.isChangingRoute)
        } else if editor.room.speakers.isEmpty {
            Button("Assign speakers in Layout") { editor.page = .layout }.buttonStyle(TactileButton())
        } else if AVCaptureDevice.authorizationStatus(for: .audio) == .denied && !model.isReview {
            Button("Open Microphone settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            }.buttonStyle(TactileButton())
        } else {
            VStack(spacing: 8) {
                Button(action: editor.measure) {
                    Label("Play sweeps and measure", systemImage: "waveform").frame(maxWidth: .infinity)
                }.buttonStyle(TactileButton(height: 34))
                if editor.room.speakers.count > 1 {
                    Button(action: editor.checkSync) {
                        Label("Play sweeps to check sync", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                    }.buttonStyle(TactileButton(quiet: true, height: 30))
                        .help(checkHint)
                }
            }.disabled(mic == nil || !editor.canMeasure)
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(Ink.bright)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Ink.label).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabelPlate(editor.cancelling ? "Stopping" : editor.listeningAgain ? "Listening again" : "Measuring")
            Text(editor.sounding?.role.displayName ?? (editor.progress >= 1 ? "Checking signals…" : "Preparing…"))
                .font(.system(size: 17, weight: .semibold))
            if let item = editor.sounding, let name = editor.draft.output(item.output)?.name {
                Text("\(name) · Channel \(item.channel + 1)").font(.system(size: 12)).foregroundStyle(Ink.label)
            }
            if editor.listeningAgain, !editor.cancelling {
                Text("This speaker is faint from here. It is swept again, louder, to be sure.")
                    .font(.system(size: 12)).lineSpacing(2).foregroundStyle(Ink.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GeometryReader { proxy in
                Recess(radius: 4)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Ink.accent).frame(width: max(0, (proxy.size.width - 4) * editor.progress)).padding(2)
                    }
            }.frame(height: 8)
            HStack {
                Text(String(format: "%.0f%%", editor.progress * 100))
                Spacer()
                if !editor.cancelling, editor.progress > 0, editor.progress < 1, editor.secondsLeft > 0 {
                    Text("\(Int(ceil(editor.secondsLeft))) s left").foregroundStyle(Ink.label)
                }
            }.font(Ink.mono(12))
        }.accessibilityElement(children: .combine)
    }
}
