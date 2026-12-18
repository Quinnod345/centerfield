import CenterFieldCore
import SwiftUI

/// A measurement can propose a change. It never redirects a playing channel.
struct RoomChanges: View {
    @ObservedObject var editor: RoomEditor
    let repair: SpeakerRepair

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabelPlate("Channel check")
            Text("Possible swap").font(.system(size: 18, weight: .semibold))
            Text("These speakers sound like saved positions on different channels.")
                .font(.system(size: 12)).lineSpacing(2)
                .foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            DividerLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(editor.draft.included) { device in
                        let moves = repair.moves.filter { $0.from.output == device.id }
                        if !moves.isEmpty {
                            Text(device.name).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Ink.secondary).padding(.bottom, 4).lineLimit(2)
                            ForEach(moves, id: \.from) { item in change(item) }
                        }
                    }
                }
            }
            Text("Speaker EQ, trims and sends follow the new order.")
                .font(.system(size: 11.5)).foregroundStyle(Ink.label).fixedSize(horizontal: false, vertical: true)
            Button { editor.decideRepair(true) } label: {
                Text("Use new order").frame(maxWidth: .infinity)
            }.buttonStyle(TactileButton(primary: true, height: 32))
                .disabled(!editor.canRepair)
                .background(DeskTracking(identifier: "RoomRepair") { point, _ in
                    editor.showSuggestion(point != nil)
                }).onDisappear { editor.showSuggestion(false) }
                .help("Preview the changes, then test the new positions before applying.")
            Button { editor.decideRepair(false) } label: {
                Text("Keep current order").frame(maxWidth: .infinity)
            }.buttonStyle(TactileButton(quiet: true, height: 27))
                .help("Keep the existing speaker assignments and the timing from this measurement.")
        }.padding(16)
    }

    private func change(_ item: SpeakerRepair.Move) -> some View {
        let seat = RoomSeat(role: item.role, zone: editor.room.layout == .everywhere ? item.from.output : nil)
        let lit = editor.hover == seat || editor.seat == seat || editor.previewing
        return Button { editor.select(seat) } label: {
            HStack(spacing: 8) {
                Text(item.role.displayName).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer(minLength: 1)
                Text("\(item.from.channel + 1)").font(Ink.mono(12)).foregroundStyle(Ink.secondary)
                Image(systemName: "arrow.right").font(.system(size: 10))
                Text("\(item.to.channel + 1)").font(Ink.mono(13, .semibold)).foregroundStyle(Ink.bright)
            }.foregroundStyle(lit ? Ink.paper : Ink.label)
                .padding(.horizontal, 7).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(lit ? 0.085 : 0.035)))
                .contentShape(.rect)
        }.buttonStyle(DeskPress(lightsOnHover: false))
            .onHover { inside in
                if inside { editor.hover = seat } else if editor.hover == seat { editor.hover = nil }
            }
            .accessibilityLabel("\(item.role.displayName), channel \(item.from.channel + 1) to \(item.to.channel + 1)")
    }
}
