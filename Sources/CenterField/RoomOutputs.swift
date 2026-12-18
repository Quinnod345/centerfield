import AppKit
import CenterFieldCore
import SwiftUI

struct RoomOutputs: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    @ObservedObject var nearby: AirPlaySearch
    private var draft: RoomDraft { editor.draft }
    private var wireless: [AirPlayReceiver] {
        model.inventory.receivers.filter { receiver in
            !model.inventory.outputs.contains { $0.isAirPlay && $0.name == receiver.name }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                LabelPlate("Outputs")
                Spacer()
                Text("\(draft.selected.count) selected").foregroundStyle(Ink.secondary).font(.system(size: 11))
            }.frame(height: 47).padding(.horizontal, 16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    NearbySpeakers(search: nearby, inventory: model.inventory, review: model.isReview, compact: true)
                    ForEach(draft.choices) { out in deviceRow(out) }
                    if !wireless.isEmpty {
                        LabelPlate("AirPlay").padding(.top, 12).padding(.leading, 8)
                        ForEach(wireless) { receiver in
                            let busy = editor.connecting == receiver.id
                            Button {
                                if receiver.needsPairing { NearbySpeakers.openSound(review: model.isReview) }
                                else { editor.connect(receiver) }
                            } label: {
                                HStack {
                                    if busy { SwitchingIndicator() }
                                    else { Image(systemName: "airplayaudio") }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(receiver.name).font(.system(size: 12.5, weight: .semibold))
                                        Text(busy ? "Connecting…" : receiver.needsPairing ? "Pair in Sound" : "Connect")
                                            .foregroundStyle(Ink.label).font(.system(size: 11.5))
                                    }
                                    Spacer(minLength: 0)
                                }.padding(8).contentShape(.rect)
                            }.buttonStyle(DeskPress()).disabled(editor.connecting != nil)
                        }
                    }
                }.padding(.horizontal, 8).padding(.bottom, 12)
            }
            DividerLine()
            HStack(spacing: 2) {
                FindSpeakersButton(search: nearby, review: model.isReview)
                Spacer(minLength: 0)
                ToolButton("speaker.wave.2", "Open Sound settings", size: 26) {
                    NearbySpeakers.openSound(review: model.isReview)
                }
                ToolButton("arrow.clockwise", "Refresh devices") { Task { await model.refresh() } }
                    .disabled(model.isChangingRoute || model.measuring || model.isReview)
            }.padding(.horizontal, 5).frame(height: 49)
        }.background(Ink.dark.opacity(0.36))
            .onDisappear { nearby.stop() }
    }

    @ViewBuilder private func deviceRow(_ out: Destination) -> some View {
        let device = model.inventory.device(for: out)
        let issue = draft.issue(out, inventory: model.inventory)
        let selected = draft.selected.contains(out.id)
        let hover = editor.hoverDevice == out.id || editor.hover.flatMap(draft.speaker)?.output == out.id
        let used = editor.room.speakers.filter { $0.output == out.id }.count
        let status = issue ?? (selected && used == 0 ? "Unassigned" : "\(device?.transport.label ?? "Output") · \(out.channels) ch")
        VStack(alignment: .leading, spacing: 5) {
            Button { editor.edit { $0.toggle(out.id) } } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Recess(radius: 5)
                        if selected {
                            RoundedRectangle(cornerRadius: 5).fill(Ink.accent)
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.79))
                        } else if hover { RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.label.opacity(0.5)) }
                    }.frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(out.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                            .foregroundStyle(selected || hover ? Ink.paper : Ink.label)
                        HStack(spacing: 4) {
                            if device?.isAirPlay == true { Image(systemName: "airplayaudio") }
                            Text(status).lineLimit(2)
                            if selected && used == 0 { Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.bright) }
                        }.font(.system(size: 11)).foregroundStyle(issue == nil ? Ink.secondary : Ink.bright)
                    }
                    Spacer(minLength: 0)
                }.padding(9)
                .background(RoundedRectangle(cornerRadius: 7).fill(hover ? .white.opacity(0.092) :
                                                            selected ? .white.opacity(0.048) : .clear))
                .contentShape(.rect)
            }.buttonStyle(DeskPress(lightsOnHover: false))
                .accessibilityLabel(out.name).accessibilityValue("\(status), \(selected ? "included" : "off"), \(used) assigned")
                .help(selected ? "\(out.name) · \(used) assigned. Click to exclude." : "Include \(out.name) in the room")
                .onHover { over in
                    if over { editor.hoverDevice = out.id } else if editor.hoverDevice == out.id { editor.hoverDevice = nil }
                }
            if issue == "Check channels" {
                Button("Use channel numbers") { editor.edit { $0.checkChannels(out.id, in: model.inventory) } }
                    .buttonStyle(TactileButton(height: 25)).padding(.leading, 8)
                    .help("Keep settings on the same numbered channels, then test each speaker.")
            }
            if issue == "Disconnected" || issue == "Channel count changed" {
                let options = draft.alternatives(to: out, in: model.inventory)
                if !options.isEmpty {
                    DeskPicker(label: "Reconnect \(out.name)", value: "Reconnect…", symbol: "link", face: .raised,
                               width: 304, note: "Choose the same receiver. Review the channels before applying.",
                               choices: options.map { transfer in
                        let target = transfer.device
                        let mode = transfer.followsLabels ? "By position" : "By number"
                        return DeskChoice(id: target.uid, title: "Use \(target.name)", symbol: target.isAirPlay ? "airplayaudio" : "hifispeaker.2",
                                          detail: "\(target.outputChannelCount) ch · \(mode)") {
                            editor.edit { try $0.replace(transfer, in: model.inventory) }
                            editor.note = "Reconnected in the draft. Test the channels and check timing before applying."
                        }
                    }).padding(.horizontal, 8)
                }
            }
        }
    }
}
