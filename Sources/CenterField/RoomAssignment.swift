import CenterFieldCore
import SwiftUI

struct RoomAssignment: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    private var draft: RoomDraft { editor.draft }
    private var speaker: RoomSpeaker? { editor.speaker }
    private var output: Destination? { speaker.flatMap { draft.output($0.output) } }
    private var channelLabel: String {
        guard let speaker, let output else { return "Assign a channel" }
        return "\(output.name) · \(speaker.channel + 1)"
    }

    private var choices: [DeskChoice] {
        var result = [DeskChoice]()
        let seat = editor.seat
        for device in draft.included where seat.zone == nil || seat.zone == device.id {
            for index in 0..<device.channels {
                let address = SpeakerAddress(device.id, index)
                let occupant = draft.assigned(address)
                let name = device.map.role(for: index)?.displayName ?? "Channel \(index + 1)"
                let current = speaker?.address == address
                let hint = current ? nil : occupant.map { "\(speaker == nil ? "Move" : "Swap") \($0.role.shortName)" }
                result.append(DeskChoice(id: "\(device.id)-\(index)", title: "\(index + 1)   \(name)",
                                         detail: hint, section: device.name, checked: current) {
                    editor.edit { $0.assign(seat, to: address) }
                })
            }
        }
        if speaker != nil {
            result.append(DeskChoice(id: "empty", title: "Leave position empty", symbol: "minus.circle", section: "Position") {
                editor.edit { $0.assign(seat, to: nil) }
            })
        }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LabelPlate("Position")
                HStack {
                    Text(editor.draft.label(editor.seat)).font(.system(size: 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if let speaker, let out = model.field.output(speaker.output), out.map == output?.map {
                        EQLauncher(model: model, target: .channel(out, speaker.channel), mini: true)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    DeskPicker(label: "Physical channel", value: channelLabel, face: .recessed, width: 294, choices: choices)
                        .disabled(choices.isEmpty)
                    HStack(spacing: 5) {
                        let reason = speaker.flatMap { draft.evidence[$0.address] }
                        Image(systemName: reason == .check || speaker == nil ? "questionmark.circle" : "checkmark.circle")
                        Text(reason?.title ?? "Unassigned")
                    }.font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(speaker == nil || speaker.flatMap { draft.evidence[$0.address] } == .check ? Ink.bright : Ink.label)
                }
                let playing = speaker != nil && model.testingSpeaker == speaker?.address
                Button(action: editor.audition) {
                    HStack {
                        Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 10))
                        Text(playing ? "Stop" : "Test speaker")
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(TactileButton(height: 32))
                    .help("Lower the listening volume first. Plays two notes through this physical channel.")
                    .disabled(output.flatMap { model.inventory.device(for: $0) } == nil || model.isChangingRoute || !editor.current)
                DividerLine()
                if editor.room.layout.roles.count > 2 {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(get: { editor.room.expandStereo },
                                             set: { value in editor.edit { $0.room.expandStereo = value } })) {
                            Text("Fill from stereo")
                        }.toggleStyle(DeskSwitch())
                        Text(editor.room.expandStereo ? "Derive missing channels from left and right." : "Only use discrete channels from the source.")
                            .font(.system(size: 11.5)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
                    }
                    if editor.room.layout.roles.contains(.lfe) && editor.room.expandStereo {
                        NumberWell(title: "Derived sub low-pass",
                                   value: Binding(get: { Double(editor.room.crossoverHz) },
                                                  set: { value in editor.edit("sub") { $0.room.crossoverHz = Float(value) } }),
                                   range: 40...200, step: 1, reset: 80, digits: 0, unit: "Hz", roomEditor: editor)
                    }
                } else {
                    Text(editor.room.layout == .everywhere ?
                         "The same mix plays on each selected pair. A single channel gets a mono mix." :
                         "Discrete center and surround audio folds into left and right.")
                        .font(.system(size: 12)).lineSpacing(2).foregroundStyle(Ink.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let speaker {
                    let time = draft.timing(speaker.address)
                    Button { editor.page = .timing } label: {
                        HStack {
                            Image(systemName: "waveform.path")
                            Text(time.delayMS > 0 ? String(format: "%.2f ms", time.delayMS) : "Set timing")
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        }.foregroundStyle(Ink.label).font(.system(size: 12.5, weight: .medium))
                            .frame(height: 24).contentShape(.rect)
                    }.buttonStyle(DeskPress())
                }
            }.padding(17)
        }.background(Ink.dark.opacity(0.23))
    }
}
