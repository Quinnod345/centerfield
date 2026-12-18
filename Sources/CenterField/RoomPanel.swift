import CenterFieldCore
import SwiftUI

struct RoomPanel: View {
    @ObservedObject var model: CenterFieldViewModel
    @ObservedObject var editor: RoomEditor
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var draft: RoomDraft { editor.draft }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 6) {
                    Text("Listening Room").font(.system(size: 14, weight: .semibold)).padding(.leading, 20)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    ToolButton("questionmark.circle", "Room help") {
                        model.present(.help(editor.replay != nil ? .replay : editor.page == .timing ? .sync : editor.page == .measure ? .measure : .room))
                    }
                    Button("Done") { model.closeRoom() }.buttonStyle(TactileButton(height: 31))
                        .disabled(model.measuring).padding(.leading, 6)
                        .help("Back to the desk. The room keeps any changes you have not applied  ⌘R")
                }.padding(.trailing, 16)
                DeskTabs(name: "Room view", selection: $editor.page).frame(width: 338)
                    .disabled(model.measuring || draft.recheck != nil)
            }.frame(height: 57)
            DividerLine()
            if editor.page == .layout {
                toolbar.disabled(model.measuring || draft.recheck != nil)
                DividerLine()
            }
            Group {
                if let replay = editor.replay {
                    RoomReplayView(model: model, editor: editor, stage: model.cables, replay: replay)
                } else { switch editor.page {
                case .layout:
                    HStack(spacing: 0) {
                        RoomOutputs(model: model, editor: editor, nearby: editor.nearby)
                            .frame(width: 203).disabled(draft.recheck != nil)
                        Ink.seam.frame(width: 1)
                        RoomPlan(model: model, editor: editor)
                        Ink.seam.frame(width: 1)
                        Group {
                            if let change = draft.recheck { RoomChanges(editor: editor, repair: change.repair) }
                            else { RoomAssignment(model: model, editor: editor) }
                        }.frame(width: 234)
                    }.disabled(model.measuring)
                case .timing:
                    RoomTimeline(model: model, editor: editor)
                case .measure:
                    RoomMeasurementView(model: model, editor: editor)
                } }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            DividerLine()
            footer
        }
        .background(Ink.slab)
        .onChange(of: model.field) { _, _ in editor.refresh() }
        .onChange(of: model.inventory.outputs) { _, _ in editor.refresh() }
        .onChange(of: model.inventory.inputs) { _, _ in editor.refresh() }
        .onChange(of: editor.page) { _, _ in
            model.stopChannelTest()
            editor.showSuggestion(false)
            editor.hoverDevice = nil
            editor.hover = nil
        }
    }

    private var sourceChoices: [DeskChoice] {
        let applying = editor.room.sources
        var choices = [DeskChoice]()
        if draft.desktop.count > 1 {
            choices.append(DeskChoice(id: "desktop", title: "All desktop audio", symbol: "macwindow.on.rectangle",
                                      detail: "System + apps", checked: Set(draft.desktop) == Set(applying)) {
                editor.edit { $0.room.useSources($0.desktop) }
            })
        }
        for id in draft.sources {
            let extra = id == draft.system.id && draft.baseline.source(id) == nil
            choices.append(DeskChoice(id: id.uuidString, title: draft.sourceName(id),
                                      detail: extra ? "Add to desk" : "\(draft.sourceWidth(id)) ch",
                                      section: "Individual sources", checked: applying == [id]) {
                editor.edit { $0.room.useSources([id]) }
            })
        }
        return choices
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            LabelPlate("Source")
            DeskPicker(label: "Room source", value: draft.sourceTitle, face: .recessed, width: 312,
                       choices: sourceChoices).frame(maxWidth: 214)
            VerticalRule()
            LabelPlate("Layout")
            DeskPicker(label: "Room layout", value: editor.room.layout.title, face: .recessed,
                       width: 280, choices: RoomLayout.allCases.map { item in
                DeskChoice(id: item.rawValue, title: item.title, detail: item.summary, checked: editor.room.layout == item) {
                    guard item != editor.room.layout else { return }
                    editor.edit { $0.suggest(item, retaining: $0.room) }
                }
            }).frame(width: 136)
            if editor.canSuggest, let next = editor.suggested?.room.layout {
                Button(action: editor.useSuggestion) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold))
                        Text("Try \(next.title)").lineLimit(1)
                    }.font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(editor.previewing ? Ink.paper : Ink.bright)
                        .padding(.horizontal, 7).frame(height: 31)
                        .background(RoundedRectangle(cornerRadius: 7)
                            .fill(Ink.accent.opacity(editor.previewing ? 0.16 : 0)))
                        .contentShape(.rect)
                }
                .buttonStyle(DeskPress(lightsOnHover: false))
                .accessibilityLabel("Try \(next.title)")
                .help("Preview \(next.title). Click to change the draft. Apply room changes the desk.")
                .background(DeskTracking(identifier: "RoomSuggestion") { point, _ in
                    editor.showSuggestion(point != nil)
                })
                .onDisappear { editor.showSuggestion(false) }
                .transition(.opacity)
            }
            Spacer(minLength: 0)
            Button {
                editor.edit { $0.suggest($0.room.layout, retaining: nil) }
                editor.note = "Mapped from device labels and speaker names. Check positions before applying."
            } label: { Label("Auto map", systemImage: "wand.and.stars") }
            .buttonStyle(TactileButton()).disabled(draft.included.isEmpty)
            .help("Rebuild positions from channel labels and speaker names. Undo restores your changes.")
        }.padding(.horizontal, 19).frame(height: 56).background(Ink.dark.opacity(0.32))
    }

    private var message: String {
        if let warning = editor.warning { return warning }
        if !editor.current { return "The desk changed. Reload to use its current speakers." }
        if draft.recheck != nil {
            if !editor.canRepair { return "A device changed. Keep the current order and measure again." }
            return editor.previewing ? "Previewing the proposed order. Your desk is unchanged." :
                "Review each changed channel. Hover over Use new order to preview it."
        }
        if let replay = editor.replay {
            return replay.slow > 1 ? "One ring for each speaker, landing when it reaches your seat. Slowed \(Int(replay.slow))×." :
                "One ring for each speaker, landing when it reaches your seat."
        }
        if let note = editor.note { return note }
        if model.testingSpeaker != nil { return "Two notes on the selected channel. Click Stop to end the test." }
        if let next = editor.preview {
            return "\(next.room.layout.title) preview · \(next.room.speakers.count) positions. Click Try to edit this layout."
        }
        if editor.page == .measure {
            if model.measuring { return "Keep the microphone still. You can cancel at any time." }
            return "Microphone audio stays on this Mac and is discarded after the measurement."
        }
        if draft.requiresInputCheck(model.inventory) { return "This source lost its previous channel labels." }
        if draft.included.isEmpty { return "Choose an output to begin." }
        for output in draft.included where editor.room.outputIDs.contains(output.id) {
            if let problem = draft.issue(output, inventory: model.inventory) { return "\(output.name) · \(problem)" }
        }
        if let first = draft.unused.first, editor.page == .layout {
            return draft.unused.count == 1 ? "\(first.name) has no position in \(editor.room.layout.title). Choose a layout or assign it by hand." :
                "\(draft.unused.count) outputs have no position. Choose a layout or assign them by hand."
        }
        if draft.missingCount > 0 {
            return "\(editor.room.speakers.count) of \(draft.seats.count) assigned. Empty positions stay silent."
        }
        if editor.page == .timing { return "Delay and trim affect every path using that speaker." }
        if editor.room.sources.allSatisfy(model.unavailable.contains) { return "Source offline. You can save the room now and play when it returns." }
        if draft.evidence.values.contains(.check) { return "Check suggested positions with Test before applying." }
        if model.field.room != nil && !editor.dirty { return "Room in use. Drag one speaker onto another to swap them." }
        return "Drag speakers to swap them. Apply room updates the desk."
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 12) {
            if let _ = editor.warning {
                ToolButton("exclamationmark.circle", "Dismiss warning", lit: true, size: 20) { editor.resetHint() }
            }
            Text(message).font(.system(size: 12, weight: .medium))
                .foregroundStyle(editor.warning == nil && editor.current ? Ink.label : Ink.bright)
                .lineLimit(2).help(message)
            Spacer(minLength: 3)
            if model.measuring {
                Button(editor.cancelling ? "Stopping…" : "Cancel measurement", action: editor.cancel)
                    .buttonStyle(TactileButton()).disabled(editor.cancelling)
            } else if !editor.current {
                Button("Reload room") { editor.reload() }.buttonStyle(TactileButton(primary: true))
            } else {
                if draft.requiresInputCheck(model.inventory) {
                    Button("Use channel numbers") { editor.edit { $0.checkInputs(model.inventory) } }
                        .buttonStyle(TactileButton())
                }
                if editor.dirty || model.field.room != nil {
                    DeskPicker(label: "Room options", face: .more, width: 244, choices: roomOptions)
                }
                Button("Apply room", action: editor.apply)
                    .buttonStyle(TactileButton(primary: true, height: 33))
                    .disabled(draft.recheck != nil || editor.room.speakers.isEmpty || model.isChangingRoute ||
                              (!editor.dirty && model.field.room != nil))
                    .keyboardShortcut(.return, modifiers: [.command])
                    .help("Apply mapping and timing as one undoable edit  ⌘↩")
            }
        }.padding(.horizontal, 18).frame(height: 57)
    }

    private var roomOptions: [DeskChoice] {
        var actions = [DeskChoice]()
        if editor.room.speakerReference != nil && draft.recheck == nil {
            actions.append(DeskChoice(id: "forget", title: "Forget speaker patterns", symbol: "waveform.slash",
                                      detail: "Keep timing") {
                editor.edit { $0.room.useReference(nil) }
                editor.note = "Apply room to remove these patterns from the current mix."
            })
        }
        if editor.dirty {
            actions.append(DeskChoice(id: "reset", title: "Discard draft", symbol: "arrow.counterclockwise") { editor.reload() })
        }
        if model.field.room != nil {
            actions.append(DeskChoice(id: "leave", title: "Remove room", symbol: "rectangle.portrait.and.arrow.right",
                                      detail: "Keep output timing", action: editor.remove))
        }
        return actions
    }
}

extension RoomLayout {
    var summary: String {
        switch self {
        case .stereo: "Left and right"
        case .stereoSub: "Stereo with a sub"
        case .threeZero: "Left, center and right"
        case .threeOne: "Front three and sub"
        case .quad: "Four corners"
        case .fiveZero: "Surround without sub"
        case .fiveOne: "Surround with a sub"
        case .sevenZero: "Sides and rears, no sub"
        case .sevenOne: "Sides and rear pair"
        case .fiveOneTwo: "Five plus two heights"
        case .fiveOneFour: "Five plus four heights"
        case .sevenOneTwo: "Seven plus two heights"
        case .sevenOneFour: "Seven plus four heights"
        case .everywhere: "Stereo on each output"
        }
    }
}
