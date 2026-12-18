import SwiftUI
import CenterFieldCore

struct StudioView: View {
    @ObservedObject var model: CenterFieldViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            StudioHeader(model: model)
            DividerLine()
            #if STUDIO_QA
                // A review can hold the room part of the way open to look at one frame of it.
                let open = MotionLog.roomPin ?? (model.roomOpen ? 1 : 0)
            #else
                let open: CGFloat = model.roomOpen ? 1 : 0
            #endif
            SignalDesk(model: model, room: open)
                .animation(DeskMotion.still(reduceMotion) ? nil : DeskMotion.stage, value: model.roomOpen)
        }
        .background(Ink.dark)
        .foregroundStyle(Ink.paper)
        .tint(Ink.accent)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .sheet(item: $model.editor, onDismiss: { model.stopChannelTest() }) { editor in
            StudioSheet(model: model, editor: editor)
                .foregroundStyle(Ink.paper).background(Ink.slab).tint(Ink.accent)
                .environment(\.colorScheme, .dark)
        }
    }
}

struct StudioHeader: View {
    @ObservedObject var model: CenterFieldViewModel
    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).gesture(WindowDragGesture())
            HStack(spacing: 11) {
                Emblem().frame(width: 28, height: 28)
                Text("CenterField").font(.system(size: 16, weight: .semibold)).tracking(-0.42)
                VerticalRule().padding(.horizontal, 4)
                HStack(spacing: 2) {
                    // One Undo for the window. While the room is open it steps through the room's draft.
                    if model.roomOpen { RoomHistory(editor: model.room) } else {
                        ToolButton("arrow.uturn.backward", "Undo") { model.undo() }.disabled(!model.canUndo)
                        ToolButton("arrow.uturn.forward", "Redo") { model.redo() }.disabled(!model.canRedo)
                    }
                }
                Spacer()
                Button { if model.roomOpen { model.closeRoom() } else { model.present(.room) } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hifispeaker.2")
                            .foregroundStyle(model.field.room == nil && !model.roomOpen ? Ink.label : Ink.bright)
                        Text("Room")
                    }
                }.buttonStyle(TactileButton(height: 31))
                    .accessibilityAddTraits(model.roomOpen ? .isSelected : [])
                    .accessibilityLabel("Listening room").help("Map speakers and sync your room  ⌘R")
                ToolButton("gearshape", "Settings") { model.present(.settings) }.help("Settings  ⌘,")
                ToolButton("questionmark.circle", "CenterField Help") { model.present(.help(.start)) }.help("CenterField Help  ⇧⌘/")
                VerticalRule().padding(.horizontal, 4)
                Button { Task { await model.toggleRoute() } } label: {
                    HStack(spacing: 7) {
                        if model.isChangingRoute { SwitchingIndicator() }
                        else {
                            Image(systemName: model.isRouteActive ? "stop.fill" : "play.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(model.isRouteActive ? Ink.accent : .black.opacity(0.8))
                        }
                        Text(model.isChangingRoute ? "Switching…" : model.isRouteActive ? "Stop audio" : "Start audio")
                            .lineLimit(1)
                    }.frame(minWidth: 85)
                }.buttonStyle(TactileButton(primary: !model.isRouteActive, height: 32))
                    .disabled(model.isChangingRoute || model.measuring).help("Start or stop audio  ⌘D")
                    .accessibilityLabel(model.isRouteActive ? "Stop audio" : "Start audio")
            }.padding(.leading, 88).padding(.trailing, 24)
            Button { model.editor = .scenes } label: {
                HStack(spacing: 9) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.label)
                    Text(model.sceneName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.secondary)
                }.padding(.horizontal, 15).frame(maxWidth: 198).frame(height: 31)
                    .background(Recess(radius: 8)).contentShape(.rect)
            }.buttonStyle(DeskPress()).accessibilityLabel("Scenes").help("Save or recall scenes  ⌘S")
        }.frame(height: DeskLayout.header)
            .background(LinearGradient(colors: [Color(red: 0.175, green: 0.182, blue: 0.194), Ink.slab],
                                       startPoint: .top, endPoint: .bottom))
    }
}

private struct RoomHistory: View {
    @ObservedObject var editor: RoomEditor
    var body: some View {
        ToolButton("arrow.uturn.backward", "Undo", action: editor.undo).disabled(!editor.canUndo)
        ToolButton("arrow.uturn.forward", "Redo", action: editor.redo).disabled(!editor.canRedo)
    }
}
