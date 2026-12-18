import AppKit
import SwiftUI
import CenterFieldCore

struct DeskGrid: View {
    var showGrid = true
    var body: some View {
        GeometryReader { proxy in
            let s = proxy.size
            RadialGradient(colors: [Color(red: 0.132, green: 0.139, blue: 0.15), Ink.dark],
                           center: .center, startRadius: 5, endRadius: max(420, s.width * 0.54))
            Canvas { c, size in
                guard showGrid else { return }
                var dots = Path()
                for x in stride(from: size.width.truncatingRemainder(dividingBy: 20) / 2, to: size.width, by: 20) {
                    for y in stride(from: CGFloat(10), to: size.height, by: 20) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.3, height: 1.3))
                    }
                }
                c.fill(dots, with: .color(.white.opacity(0.105)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct LevelTag: View {
    /// The smallest pill. Its editor opens out of this rectangle.
    nonisolated static let size = CGSize(width: 65, height: 24)
    nonisolated static let radius: CGFloat = 12
    @ObservedObject var model: CenterFieldViewModel
    let path: SignalPath
    var highlighted = false
    @State private var origin: Float?
    @State private var fine = false

    var body: some View {
        Button { model.select(.path(path.id)) } label: {
            HStack(spacing: 4) {
                if path.muted { Image(systemName: "speaker.slash.fill") }
                if !path.muted || highlighted || origin != nil {
                    if path.highPassHz > 0 && !path.muted { Image(systemName: "line.diagonal").foregroundStyle(Ink.accent) }
                    Text("\(Ink.db(path.gainDB)) dB")
                }
            }.font(Ink.mono(10.5, .semibold)).foregroundStyle(highlighted || origin != nil ? Ink.bright : Ink.label)
                .padding(.horizontal, 9).frame(minWidth: Self.size.width, minHeight: Self.size.height)
                .background(Surface(radius: Self.radius, selected: highlighted || origin != nil, raised: origin != nil))
                .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false))
        .overlay(Grip(cursor: .resizeLeftRight, threshold: 4, identifier: "PathGain", editsMix: true,
                      cancelled: { origin = nil }, click: { _ in model.select(.path(path.id)) },
                      move: scrub, end: { contact in scrub(contact); origin = nil }))
        .accessibilityLabel("Edit \(model.field.name(path.from)) to \(model.field.name(path.to))")
        .accessibilityValue((path.muted ? "Muted, " : "") + Ink.db(path.gainDB) + " dB")
        .accessibilityAdjustableAction { direction in
            model.changePath(path.id, key: "trim") { $0.gainDB = min(12, max(-60, $0.gainDB + (direction == .increment ? 1 : -1))) }
        }
        .help("Click to edit. Drag sideways to trim gain, or hold Shift for finer changes.")
    }

    private func scrub(_ contact: Contact) {
        guard origin != nil || abs(contact.translation.width) >= abs(contact.translation.height) else { return }
        if origin == nil { origin = path.gainDB; fine = contact.modifiers.contains(.shift) }
        let delta = (Float(contact.translation.width) * (fine ? 0.25 : 2.5)).rounded() / 10
        let gain = max(-60, min(12, (origin ?? path.gainDB) + delta))
        model.changePath(path.id, key: "trim") { $0.gainDB = gain }
    }
}

/// A level pill growing into its editor. At 0 the shell is the pill's own
/// rectangle, where the pill sat. At 1 it is the editor. Apply it to the
/// editor before it is positioned, so the shell is drawn in the editor's space.
struct Unfold: ViewModifier, Animatable {
    var progress: CGFloat
    /// The pill's centre, from the editor's centre.
    let from: CGSize
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// The shell at this point in the unfold, in the editor's own space.
    nonisolated static func shell(_ progress: CGFloat, from: CGSize, full: CGSize) -> CGRect {
        let p = min(1, max(0, progress))
        let w = LevelTag.size.width + (full.width - LevelTag.size.width) * p
        let h = LevelTag.size.height + (full.height - LevelTag.size.height) * p
        let center = CGPoint(x: full.width / 2 + from.width * (1 - p), y: full.height / 2 + from.height * (1 - p))
        return CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }

    nonisolated static func radius(_ progress: CGFloat) -> CGFloat { LevelTag.radius + min(1, max(0, progress)) }

    func body(content: Content) -> some View {
        #if STUDIO_QA
            MotionLog.note(unfold: progress)
        #endif
        // The controls arrive once the shell has room for them, and never show outside it.
        return content.opacity(Double(min(1, max(0, (progress - 0.45) / 0.55))))
            .mask {
                GeometryReader { proxy in
                    let box = Self.shell(progress, from: from, full: proxy.size)
                    RoundedRectangle(cornerRadius: Self.radius(progress), style: .continuous)
                        .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                }
            }
            .background {
                GeometryReader { proxy in
                    let box = Self.shell(progress, from: from, full: proxy.size)
                    Surface(radius: Self.radius(progress), selected: true)
                        .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                }
            }
    }
}

/// One cable's level editor. It opens out of the pill that was clicked and
/// folds back into it, so the eye never has to find it again. The desk keeps
/// it in place until `closed` says the fold has finished.
private struct LevelEditor: View {
    @ObservedObject var model: CenterFieldViewModel
    let path: SignalPath
    let width: CGFloat
    /// The pill's centre, from the editor's centre.
    let from: CGSize
    let open: Bool
    let still: Bool
    let closed: () -> Void
    @State private var progress: CGFloat
    @State private var turn = 0

    init(model: CenterFieldViewModel, path: SignalPath, width: CGFloat, from: CGSize, open: Bool, resting: Bool, still: Bool,
         closed: @escaping () -> Void) {
        self.model = model
        self.path = path
        self.width = width
        self.from = from
        self.open = open
        self.still = still
        self.closed = closed
        _progress = State(initialValue: (resting || still) && open ? 1 : 0)
    }

    /// How far open to draw. The review build can hold it part-way.
    private var shown: CGFloat {
        #if STUDIO_QA
            MotionLog.unfoldPin ?? progress
        #else
            progress
        #endif
    }

    var body: some View {
        ConnectionControl(model: model, path: path, width: width)
            .modifier(Unfold(progress: shown, from: from))
            .allowsHitTesting(open)
            .onAppear(perform: move)
            .onChange(of: open) { move() }
    }

    private func move() {
        turn += 1
        let mine = turn, opening = open
        #if STUDIO_QA
            MotionLog.note(unfold: progress, start: true)
        #endif
        guard !still else {
            progress = opening ? 1 : 0
            if !opening { closed() }
            return
        }
        withAnimation(DeskMotion.unfold) { progress = opening ? 1 : 0 } completion: {
            // A later click may have turned it around on the way.
            if !opening, mine == turn { closed() }
        }
    }
}

struct PatchDrag {
    let id: UUID
    let point: CGPoint
    let over: DropTarget?
    let refusal: String?
    /// The one socket the hand is heading for. It wakes before the drop area
    /// is reached and never decides where a release lands.
    var aim: DropTarget?
    var target: DropTarget? { refusal == nil ? over : nil }
}

struct SignalDesk: View, Animatable {
    @ObservedObject var model: CenterFieldViewModel
    /// 0 is the desk. 1 is the listening room, open inside it.
    var room: CGFloat
    nonisolated var animatableData: CGFloat {
        get { room }
        set { room = newValue }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var patch: PatchDrag? {
        get { hand.patch }
        nonmutating set { hand.patch = newValue }
    }
    @ObservedObject private var hand: DeskPointer
    @State private var phonesNear = false
    init(model: CenterFieldViewModel, room: CGFloat = 0) {
        self.model = model
        self.room = room
        hand = model.pointer
    }

    private var hover: DeskHit? {
        patch == nil && !draggingPhones && model.editor == nil && room == 0 ? hand.near : nil
    }

    private var offeredSource: UUID? {
        if let id = patch?.id ?? model.pendingSource { return id }
        if case .sourceJack(let id) = hover { return id }
        if case .outputJack(let id) = hover, model.field.output(id)?.isVirtual == true { return id }
        return nil
    }
    @State private var cueLocation: CGPoint?
    @State private var target: ListenPoint?
    @State private var scrollY: CGFloat = 0
    @State private var previousCue: ListenPoint?
    @State private var draggingPhones = false
    @State private var quick = [FieldSource]()
    /// The cable whose level editor is folding back into its pill.
    @State private var folding: UUID?
    /// The editor that was open at the last change, so it is still on the
    /// desk in the same pass that closes it.
    @State private var kept: UUID?
    /// False until the desk has been drawn once. An editor that is already
    /// open then is simply there: nobody clicked, so nothing unfolds.
    @State private var seen = false
    /// The cable that was already selected before this pass. Its editor
    /// comes back from behind a drag without unfolding again.
    @State private var chosen: UUID?
    private var motion: Animation? { reduceMotion ? nil : DeskMotion.settle }
    private var focus: Set<UUID>? {
        switch model.selection {
        case .output(let id): return model.field.upstream(id)
        case .source(let id): return DeskHit.source(id).trace(in: model.field)
        default: return nil
        }
    }

    private var preview: Set<UUID>? {
        guard model.pendingSource == nil && model.listening == nil else { return nil }
        return hover?.trace(in: model.field)
    }

    private var highlighted: Set<UUID>? {
        if let point = target ?? model.listening {
            switch point {
            case .source(let id): return [id]
            case .path(let id):
                if let p = model.field.path(id) { return [id, p.from, p.to] }
            case .output(let id): return model.field.upstream(id)
            }
        }
        if let preview { return preview }
        if let path = model.selectedPath, model.field.paths.count > 2 {
            return [path.id, path.from, path.to]
        }
        return focus
    }

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width,
                              height: proxy.size.height - DeskLayout.column - DeskLayout.footer)
            let span = RoomSpan(progress: room, room: model.staged ?? model.field.room, field: model.field)
            let layout = DeskLayout(size: size, field: model.field, shortcuts: quick, room: span)
            #if STUDIO_QA
                let _ = MotionLog.note(room: room, layout: layout)
            #endif
            VStack(spacing: 0) {
                heading(layout).opacity(span.others)
                ScrollView(.vertical) {
                    graph(layout, span)
                        .frame(width: layout.width, height: layout.height)
                        .onGeometryChange(for: CGFloat.self) { view in
                            view.frame(in: .named("workbench")).minY
                        } action: { y in scrollY = y }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(room > 0)
                .frame(height: size.height)
                tray(layout).opacity(span.others)
            }
            // While the room is open the desk behind it is a picture of
            // where the sound comes from, not something to operate.
            .allowsHitTesting(room == 0)
            .accessibilityHidden(room > 0.5)
            .background(DeskGrid(showGrid: model.preferences.showGrid))
            .overlay(alignment: .topLeading) {
                if room > 0.001 {
                    RoomStage(model: model, span: span, from: stageOrigin(layout), size: proxy.size)
                }
            }
            .overlay(alignment: .topLeading) {
                if let location = cueLocation {
                    HeadphoneToken(active: target != nil, diameter: 53)
                        .shadow(color: .black.opacity(0.65), radius: 9, y: 7)
                        .position(location).allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "workbench")
            .onExitCommand { resetDrag(); model.cancel() }
            .onChange(of: scrollY) { hand.clear() }
            .onChange(of: model.editor) { hand.clear() }
            .onChange(of: size) { hand.clear() }
            .onChange(of: model.field.paths.map(\.id)) { hand.clear() }
            .onChange(of: model.selection) { hand.clear() }
            .onChange(of: model.pendingSource) { hand.clear() }
            .onChange(of: model.field.outputs.map(\.id)) { hand.clear() }
            .onChange(of: model.preferences.quickAdd) { updateChoices() }
            .onChange(of: model.field.sources) { updateChoices() }
            .onChange(of: model.inventory.processes) { if patch == nil { updateChoices() } }
            .onAppear { updateChoices() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                hand.clear(); phonesNear = false
                if draggingPhones || patch != nil { resetDrag() }
            }
        }
    }

    private func updateChoices() { quick = AppLibrary.shared.suggestions(model) }
    private func resetDrag(holding: ListenPoint? = nil) {
        if draggingPhones { model.listen(holding ?? previousCue) }
        previousCue = nil
        draggingPhones = false
        cueLocation = nil
        target = nil
        patch = nil
        hand.settle()
        model.cables.drop()
    }

    private func heading(_ l: DeskLayout) -> some View {
        HStack(spacing: 0) {
            column("Sources", hint: "Add source", width: l.nodeWidth) { model.editor = .source }
            Spacer()
            if let text = hintText(l) {
                Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(Ink.bright)
                    .truncationMode(.middle).minimumScaleFactor(0.9)
                    .frame(maxWidth: l.centerWidth - 34)
            } else {
                let count = model.field.paths.count
                DeskPicker(label: "All connections", value: "\(count) \(count == 1 ? "connection" : "connections")",
                           face: .quiet, width: 320, choices: model.field.paths.map { p in
                    DeskChoice(id: p.id.uuidString, title: "\(model.field.name(p.from)) → \(model.field.name(p.to))",
                               detail: p.muted ? "Muted" : "\(Ink.db(p.gainDB)) dB  ·  Filter \(Ink.hz(p.highPassHz))",
                               checked: model.selectedPath?.id == p.id) { model.select(.path(p.id)) }
                }).disabled(count == 0)
            }
            Spacer()
            column("Outputs", hint: "Add output", width: l.nodeWidth) { model.editor = .destination }
        }.padding(.horizontal, l.margin).frame(height: DeskLayout.column)
            .background(LinearGradient(colors: [Ink.dark.opacity(0.8), Ink.dark.opacity(0)], startPoint: .top, endPoint: .bottom))
    }

    private func hintText(_ layout: DeskLayout) -> String? {
        if let drag = patch {
            if let refusal = drag.refusal { return refusal }
            let name = model.field.source(drag.id)?.name ?? quick.first { $0.id == drag.id }?.name ?? model.field.name(drag.id)
            switch drag.target {
            case .output(let id): return "\(name) → \(model.field.name(id))"
            case .newInput: return "Create a Mac input for \(name)"
            case nil: return "Drag to an output"
            }
        }
        if let id = model.pendingSource {
            if let dest = hover?.destination, let reason = layout.rejection(from: id, to: dest) { return reason }
            return "Choose an output for \(model.field.name(id)) · Esc to cancel"
        }
        if draggingPhones {
            if let reason = auditionIssue { return reason }
            if target == nil { return "Drag to a signal · Release to return" }
        }
        if let point = target ?? model.listening { return listenName(point, field: model.field) }
        if !draggingPhones, let detail = hand.detail {
            return detail.explanation(in: model.field, missing: model.unavailable, quick: quick)
        }
        if case .output(let id) = model.selection {
            let count = model.field.incoming(id).count
            return "\(count) incoming \(count == 1 ? "path" : "paths")"
        }
        return nil
    }

    private func column(_ title: String, hint: String, width: CGFloat, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.paper)
            Spacer()
            Button(action: action) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .background(Surface(radius: 7, raised: true)).contentShape(.rect)
            }.buttonStyle(DeskPress()).accessibilityLabel(hint).help(hint)
        }.padding(.horizontal, 2).frame(width: width)
    }

    /// The cable whose level editor is open.
    private var editing: UUID? {
        patch == nil && !draggingPhones && room == 0 ? model.selectedPath?.id : nil
    }

    /// Where the room opens from: the output it belongs to.
    private func stageOrigin(_ l: DeskLayout) -> CGRect {
        let speakers = (model.staged ?? model.field.room)?.outputIDs ?? []
        let home = model.field.outputs.first { speakers.contains($0.id) } ?? model.field.monitors.first ?? model.field.outputs.first
        guard let id = home?.id, let p = l.restingOutputs[id] else {
            return CGRect(x: l.rightX, y: DeskLayout.column + 29, width: l.nodeWidth, height: OutputNode.height)
        }
        return CGRect(x: p.x, y: p.y - OutputNode.height / 2 + scrollY, width: l.nodeWidth, height: OutputNode.height)
    }

    private func graph(_ l: DeskLayout, _ span: RoomSpan) -> some View {
        let tags = l.tags(editing: model.selectedPath?.id)
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture { model.select(nil) }
            WireLayer(stage: model.cables, layout: l, highlighted: highlighted, selected: preview == nil ? model.selectedPath?.id : nil,
                      traced: (target ?? model.listening)?.id, missing: model.unavailable, hovered: hover?.path,
                      animated: model.preferences.animatedCables,
                      presence: { span.paths.contains($0.id) ? 1 : span.others })
            ForEach(model.field.paths) { path in
                if let c = l.cables[path.id] {
                    let area = c.drawing.strokedPath(.init(lineWidth: 24, lineCap: .round))
                    area.fill(.clear).contentShape(area)
                        .onTapGesture(coordinateSpace: .named("signalGraph")) { point in
                            let candidate = l.nearestCable(at: point, radius: 14, holding: hand.near?.path)
                            model.select(.path(candidate ?? path.id))
                        }
                }
            }
            sources(l)
            destinations(l, span)
            WireGlints(stage: model.cables, blocked: patch?.refusal != nil)
            ForEach(model.field.paths) { path in
                if let anchor = tags[path.id] {
                    LevelTag(model: model, path: path, highlighted: hover?.path == path.id || (target ?? model.listening)?.id == path.id)
                        .opacity(alpha(path.id) * span.others)
                        .position(anchor)
                }
            }
            let editing = editing
            ForEach([folding, kept, editing].compactMap { $0 }.reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { id in
                if let path = model.field.path(id), let center = l.editorCenter(id) {
                    let pill = l.tags(editing: nil)[id] ?? center
                    LevelEditor(model: model, path: path, width: l.inlineWidth,
                                from: CGSize(width: pill.x - center.x, height: pill.y - center.y),
                                open: id == editing, resting: !seen || id == chosen, still: DeskMotion.still(reduceMotion)) {
                        if folding == id { folding = nil }
                    }
                    .brightness(preview.map { $0.contains(id) ? 0 : -0.07 } ?? 0)
                    .position(center)
                    .transition(.identity)
                }
            }
        }
        .onChange(of: editing) { old, new in
            // An editor that was closed by choosing something else stays where
            // it is while it folds away. One that a drag or the room pushed
            // aside just goes: the hand is busy with something else.
            if let old, model.field.path(old) != nil, model.selectedPath?.id != old, !DeskMotion.still(reduceMotion) { folding = old }
            kept = new
        }
        .onChange(of: model.selectedPath?.id) { _, new in chosen = new }
        .onAppear {
            seen = true
            kept = editing
            chosen = model.selectedPath?.id
        }
        .frame(width: l.width, height: l.height)
        .coordinateSpace(name: "signalGraph")
        .background(DeskTracking { point, time in
            guard let point, model.editor == nil, patch == nil, !draggingPhones, room == 0 else { hand.clear(); return }
            let hit = l.hit(point, tags: tags, editing: model.selectedPath?.id, holding: hand.near)
            hand.move(to: hit, position: point, time: time)
        })
        .animation(reduceMotion ? nil : DeskMotion.reveal, value: hover)
        .animation(reduceMotion ? nil : DeskMotion.unfold, value: model.selection)
        .animation(motion, value: model.field.paths.map(\.id))
    }

    private func alpha(_ id: UUID) -> Double {
        if let set = highlighted, !set.contains(id), patch == nil, model.pendingSource == nil { return model.selectedPath == nil ? 0.5 : 0.72 }
        return 1
    }

    @ViewBuilder private func sources(_ l: DeskLayout) -> some View {
        ForEach(model.field.sources) { s in
            if let pos = l.sourcePoints[s.id] {
                let selected = model.selection == .source(s.id) || (target ?? model.listening)?.id == s.id
                // In the room's rail a source is its icon and its meter.
                let width = l.nodeWidth + (RoomSpan.tile - l.nodeWidth) * room
                SourceNode(model: model, source: s, emphasized: selected,
                           hover: hover == .source(s.id) || offeredSource == s.id, rail: room, full: l.nodeWidth) { model.select(.source(s.id)) }
                    .frame(width: width).opacity(alpha(s.id))
                    .overlay(jackGrip(s.id, l) { model.select(.source(s.id)) })
                    .position(x: pos.x - width / 2, y: pos.y)
                sourceJack(s, pos: pos, l: l, shortcut: false)
            }
        }
        if model.field.sources.isEmpty {
            Button("Add a source") { model.editor = .source }.buttonStyle(TactileButton())
                .position(x: l.margin + l.nodeWidth / 2, y: max(48, l.quickLabelY - 78))
        }
        if !l.shortcuts.isEmpty, room < 0.34 {
            LabelPlate("Quick add").frame(width: l.nodeWidth - 8, alignment: .leading)
                .position(x: l.margin + l.nodeWidth / 2, y: l.quickLabelY)
                .opacity(1 - room * 3)
            ForEach(l.shortcuts) { s in
                if let pos = l.shortcutPoints[s.id] {
                    SourceNode(model: model, source: s, emphasized: false, shortcut: true,
                               hover: hover == .shortcut(s.id) || offeredSource == s.id) { model.addSource(s) }
                        .frame(width: l.nodeWidth).overlay(jackGrip(s.id, l) { model.addSource(s) })
                        .position(x: pos.x - l.nodeWidth / 2, y: pos.y).opacity(1 - room * 3)
                    sourceJack(s, pos: pos, l: l, shortcut: true).opacity(1 - room * 3)
                }
            }
        }
    }

    private func sourceJack(_ s: FieldSource, pos: CGPoint, l: DeskLayout, shortcut: Bool) -> some View {
        let active = offeredSource == s.id || hover == .source(s.id) || hover == .shortcut(s.id)
        return Jack(connected: model.field.paths.contains(where: { $0.from == s.id }), hovered: active)
            .frame(width: 36, height: 40).contentShape(.rect)
            .overlay(jackGrip(s.id, l) {
                if shortcut { model.addSource(s) } else { model.beginConnection(s.id) }
            })
            .help(shortcut ? "Click to add \(s.name) or drag it straight to an output" : "Drag from \(s.name) to an output, or click to connect")
            .accessibilityElement().accessibilityLabel("Connect \(s.name)").accessibilityAddTraits(.isButton)
            .accessibilityAction { if shortcut { model.addSource(s) } else { model.beginConnection(s.id) } }
            .position(pos)
    }

    @ViewBuilder private func destinations(_ l: DeskLayout, _ span: RoomSpan) -> some View {
        ForEach(model.field.outputs) { output in
            if let p = l.outputPoints[output.id], let home = l.restingOutputs[output.id] {
                let state = offer(.output(output.id), layout: l)
                let near = hover?.destination == .output(output.id)
                let snap = state.accepts && state != .available
                let active = snap || model.selection == .output(output.id) || (target ?? model.listening)?.id == output.id
                OutputNode(model: model, dest: output, emphasized: active, hover: near && state != .blocked,
                           offer: state) { choose(output.id, layout: l) }
                    .frame(width: l.nodeWidth)
                    .opacity((state == .ineligible ? 0.62 : state.accepts ? 1 : alpha(output.id)) * span.others)
                    .position(x: home.x + l.nodeWidth / 2, y: home.y)
                Jack(connected: !model.field.incoming(output.id).isEmpty,
                     hovered: snap || (near && state != .blocked) || offeredSource == output.id, offer: state,
                     woken: patch?.aim == .output(output.id) && !snap)
                    .frame(width: 36, height: 40).contentShape(.rect)
                    .overlay {
                        if output.isVirtual {
                            jackGrip(output.id, l) { choose(output.id, layout: l) }
                        } else {
                            Grip(click: { _ in choose(output.id, layout: l) }, move: { _ in }, end: { _ in })
                        }
                    }
                    .help(output.isVirtual ? "Drag to a physical monitor or click to trace the input" : "Trace incoming paths")
                    .accessibilityElement().accessibilityLabel("Trace \(output.name)")
                    .accessibilityAddTraits(.isButton).accessibilityAction { choose(output.id, layout: l) }
                    // A room output keeps its socket, riding the room's edge.
                    .opacity(span.outputs.contains(output.id) ? 1 : span.others)
                    .position(p)
            }
        }
        if l.canAddInput {
            let state = offer(.newInput, layout: l)
            let snap = (state.accepts && state != .available) || (state == .idle && hover == .newInput)
            Button {
                if let id = model.pendingSource, let reason = l.rejection(from: id, to: .newInput) { model.report(reason) }
                else { model.editor = .input(model.pendingSource) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle").font(.system(size: 20))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("New Mac input").font(.system(size: 13, weight: .semibold))
                        Text(state.label ?? "Use a mix in other apps").font(.system(size: 11.5)).foregroundStyle(Ink.secondary)
                            .lineLimit(1).minimumScaleFactor(0.86)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 20)
                    .frame(width: l.nodeWidth, height: 66).foregroundStyle(snap ? Ink.bright : Ink.label)
                    .background(.black.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder((state.accepts || snap ? Ink.accent.opacity(snap ? 1 : 0.68) : .white.opacity(0.2)),
                                                                             style: .init(lineWidth: 1, dash: [4, 4])))
                    .contentShape(.rect)
            }.buttonStyle(DeskPress(lightsOnHover: false)).accessibilityLabel("New Mac input")
                .opacity((state == .ineligible ? 0.56 : 1) * span.others)
                .position(x: l.newInput.x + l.nodeWidth / 2, y: l.newInput.y)
        }
    }

    private func choose(_ output: UUID, layout: DeskLayout) {
        if let id = model.pendingSource, let message = layout.rejection(from: id, to: .output(output)) {
            model.report(message)
            return
        }
        let before = Set(model.field.paths.map(\.id))
        model.select(.output(output))
        // A cable made by clicking its socket seats closed, like one that was dropped.
        if model.field.paths.contains(where: { !before.contains($0.id) }) { model.select(nil) }
    }

    private func offer(_ destination: DropTarget, layout: DeskLayout) -> ConnectionOffer {
        guard let from = offeredSource else { return .idle }
        let near = patch?.over == destination || (model.pendingSource != nil && patch == nil && hover?.destination == destination)
        if layout.rejection(from: from, to: destination) != nil {
            if near { return .blocked }
            if destination == .output(from) { return .idle }
            return patch == nil && model.pendingSource == nil ? .idle : .ineligible
        }
        guard near else { return .available }
        let prefix = patch != nil ? "Release" : "Click"
        switch destination {
        case .newInput: return .ready("\(prefix) to name it")
        case .output(let id):
            if model.unavailable.contains(id) { return .ready("Save offline route") }
            return .ready("\(prefix) to " + (model.field.output(id)?.isVirtual == true ? "send" : "monitor"))
        }
    }

    private func visible(_ p: CGPoint, in layout: DeskLayout) -> Bool {
        let y = p.y + scrollY - DeskLayout.column
        return y >= 0 && y <= layout.viewportHeight && p.x >= 0 && p.x <= layout.width
    }

    private func graphPoint(_ c: Contact) -> CGPoint {
        CGPoint(x: c.window.x, y: c.window.y - DeskLayout.header - 1.65 - scrollY)
    }

    private func jackGrip(_ id: UUID, _ l: DeskLayout, click: @escaping () -> Void) -> some View {
        Grip(cursor: .openHand, threshold: 6, cancelled: { resetDrag() }, click: { _ in click() },
             move: { contact in
                 let loc = graphPoint(contact)
                 let seen = visible(loc, in: l)
                 let over = seen ? l.destination(at: loc, holding: patch?.over) : nil
                 let refusal = over.flatMap { l.rejection(from: id, to: $0) }
                 let velocity = hand.travel(to: loc, time: model.cables.now)
                 // Over a socket the aim is that socket. On the way there it is
                 // the one open socket the hand is heading for.
                 let aim = over != nil ? (refusal == nil ? over : nil) : !seen ? nil :
                     Aim.wake(hand: loc, velocity: velocity, sockets: l.sockets(for: id), holding: patch?.aim)
                 patch = PatchDrag(id: id, point: loc, over: over, refusal: refusal, aim: aim)
                 if let start = l.sourcePoints[id] ?? l.shortcutPoints[id] ?? l.outputPoints[id] {
                     model.cables.carry(from: start, to: loc, socket: refusal == nil ? l.point(for: over) : nil)
                 }
             }, end: { contact in finishDrag(id, at: graphPoint(contact), layout: l) })
    }

    private func finishDrag(_ id: UUID, at loc: CGPoint, layout l: DeskLayout) {
        let pace = hand.pace
        // A cable that found no socket goes back into its source.
        defer { patch = nil; hand.settle(); model.cables.drop() }
        guard visible(loc, in: l), let drop = l.destination(at: loc, holding: patch?.over), l.rejection(from: id, to: drop) == nil else { return }
        let before = Set(model.field.paths.map(\.id))
        if let shortcut = l.shortcuts.first(where: { $0.id == id }) {
            model.dropShortcut(shortcut, on: drop)
        } else {
            switch drop {
            case .output(let dest): model.connect(id, to: dest)
            case .newInput: model.editor = .input(id)
            }
        }
        guard let made = model.field.paths.first(where: { !before.contains($0.id) }) else { return }
        // The twang answers how hard the hand let go and how much sound the
        // cable is about to carry.
        let level = model.isRouteActive ? Ink.meter((model.meters.raw.peaks[made.from] ?? 0) * made.linearGain) : 0
        model.cables.seat(made.id, level: level, speed: pace,
                          delay: model.field.output(made.to).map { model.inventory.outputDelay($0, in: model.field) } ?? 0)
        // The hand placed a cable. It did not ask for that cable's level
        // editor, which opens when the cable or its pill is clicked.
        model.select(nil)
    }

    private func tray(_ layout: DeskLayout) -> some View {
        VStack(spacing: 0) {
            DividerLine()
            HStack(spacing: 14) {
                HeadphoneToken(active: model.listening != nil, diameter: 54)
                    .opacity(draggingPhones ? 0.26 : 1)
                    .contentShape(.circle)
                    .overlay(headphoneGrip(layout))
                    .overlay(Circle().strokeBorder(Ink.bright.opacity(phonesNear && !draggingPhones ? 0.65 : 0), lineWidth: 1.4)
                        .allowsHitTesting(false))
                    .onHover { phonesNear = $0 }
                    .help(auditionHint)
                    .accessibilityElement().accessibilityLabel("Headphone audition").accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.editor = .listen }
                VStack(alignment: .leading, spacing: 7) {
                    Button { model.editor = .listen } label: {
                        HStack(spacing: 6) {
                            Text(model.field.headphoneID.flatMap { model.field.output($0)?.name } ?? "Headphone listen")
                                .lineLimit(1).font(.system(size: 13.5, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.secondary)
                        }
                    }.buttonStyle(DeskPress()).accessibilityLabel("Choose headphone output")
                    if phonesNear && !draggingPhones || draggingPhones && target != nil {
                        Text(auditionHint).lineLimit(1).font(.system(size: 11.5)).foregroundStyle(Ink.bright)
                    } else if let point = target ?? model.listening {
                        Text(listenName(point, field: model.field)).lineLimit(1).foregroundStyle(Ink.bright).font(.system(size: 11.5))
                    } else {
                        Text(model.field.headphoneID == nil ? "Choose a monitor to listen privately" : "Drag onto a source, cable or output")
                            .lineLimit(1).font(.system(size: 11.5)).foregroundStyle(Ink.label)
                    }
                }.frame(maxWidth: 270, alignment: .leading)
                if model.field.headphoneID != nil {
                    Dial(value: Binding(get: { model.field.cueGainDB }, set: { v in model.change(key: "cue") { $0.cueGainDB = v } }),
                         range: -60 ... 0, label: "Headphone level", reset: -12, diameter: 44)
                }
                Spacer(minLength: 6)
                if let message = model.saveError ?? model.message {
                    Text(message).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.bright)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(message)
                } else if let sel = model.selectedOutput {
                    OutputStrip(model: model, dest: sel)
                } else {
                    Button("Add output") { model.editor = .destination }.buttonStyle(TactileButton())
                }
            }
            .padding(.horizontal, layout.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: DeskLayout.footer)
            .background(LinearGradient(colors: [Ink.slab, Color(red: 0.116, green: 0.122, blue: 0.131)], startPoint: .top, endPoint: .bottom))
    }

    private var auditionIssue: String? {
        guard let id = model.field.headphoneID else { return "Choose a headphone output to listen" }
        guard !model.unavailable.contains(id) else { return "Headphone output disconnected" }
        return model.isRouteActive ? nil : "Start audio to listen"
    }

    private var auditionHint: String {
        if draggingPhones && target != nil { return "Release to return · Option to hold" }
        if model.listening != nil { return "Click to stop listening" }
        if model.field.headphoneID == nil { return "Click to choose a headphone output" }
        if let issue = auditionIssue { return issue }
        return model.selection == nil ? "Drag to listen or click for settings" : "Click to hold the selection or drag to listen"
    }

    private func listenTarget(_ contact: Contact, layout: DeskLayout) -> ListenPoint? {
        let p = graphPoint(contact)
        guard auditionIssue == nil, visible(p, in: layout),
              let point = layout.listenPoint(at: p, holding: target),
              !model.unavailable.contains(point.id) else { return nil }
        if case .path(let id) = point, let path = model.field.path(id),
           model.unavailable.contains(path.from) { return nil }
        return point
    }

    private func headphoneGrip(_ layout: DeskLayout) -> some View {
        Grip(cursor: .openHand, threshold: 6, identifier: "ListenPhones", cancelled: { resetDrag() }, click: { _ in
            if model.listening != nil { model.listen(nil) }
            else if let selected = model.selection, model.field.headphoneID != nil {
                model.toggleListening(selected.point)
            } else { model.editor = .listen }
        }, move: { contact in
            if !draggingPhones {
                previousCue = model.listening; draggingPhones = true
            }
            cueLocation = CGPoint(x: contact.window.x, y: contact.window.y - DeskLayout.header - 1.65)
            let candidate = listenTarget(contact, layout: layout)
            if target != candidate {
                target = candidate
                if model.field.headphoneID != nil, model.isRouteActive { model.listen(candidate ?? previousCue) }
            }
        }, end: { c in
            // Commit the release location once. Holding a new listen must
            // never send even a moment of the old cue back to the monitor.
            let held = c.modifiers.contains(.option) ? listenTarget(c, layout: layout) : nil
            resetDrag(holding: held)
            if model.field.headphoneID == nil { model.editor = .listen }
            else if let issue = auditionIssue { model.report(issue) }
        })
    }
}

/// The listening room, growing out of the output it belongs to until it
/// fills the desk beside the source rail.
struct RoomStage: View {
    @ObservedObject var model: CenterFieldViewModel
    let span: RoomSpan
    let from: CGRect
    let size: CGSize

    var body: some View {
        let full = RoomSpan.full(in: size), box = span.box(from: from, in: size)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        RoomPanel(model: model, editor: model.room)
            .frame(width: full.width, height: full.height)
            .scaleEffect(box.width / full.width, anchor: .topLeading)
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            // The room's controls arrive once it has the space for them.
            .opacity(Double(min(1, max(0, (span.progress - 0.3) / 0.6))))
            .background(Ink.slab)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.85))
            .overlay(shape.stroke(Ink.seam, lineWidth: 1).padding(-0.5))
            .shadow(color: .black.opacity(0.42), radius: 14, y: 8)
            .offset(x: box.minX, y: box.minY)
            .allowsHitTesting(span.progress > 0.98)
            .accessibilityHidden(span.progress < 0.98)
    }
}

func listenName(_ point: ListenPoint, field: Field) -> String {
    switch point {
    case .source(let id): return "\(field.name(id)) · Before processing"
    case .path(let id):
        guard let p = field.path(id) else { return "Path" }
        return "\(field.name(p.from)) → \(field.name(p.to)) · After processing"
    case .output(let id): return "\(field.name(id)) · Output mix"
    }
}

struct HeadphoneToken: View {
    let active: Bool
    let diameter: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.76)).shadow(color: .white.opacity(0.23), radius: 0, y: 1)
            Circle().fill(.linearGradient(colors: [Color(white: 0.37), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.white.opacity(0.17), lineWidth: 0.8))
                .frame(width: diameter - 6, height: diameter - 6).shadow(color: .black, radius: 2, y: 1.5)
            Circle().inset(by: 6).strokeBorder(active ? Ink.accent : .black.opacity(0.35), lineWidth: 1.3)
            Image(systemName: "headphones").font(.system(size: diameter * 0.45, weight: .semibold))
                .foregroundStyle(active ? Ink.bright : Ink.paper)
        }.frame(width: diameter, height: diameter).drawingGroup()
    }
}

struct OutputStrip: View {
    @ObservedObject var model: CenterFieldViewModel
    let dest: Destination
    var body: some View {
        HStack(spacing: 17) {
            let layout = model.field.speakerLayout(dest)
            let center = layout.center != nil
            if !dest.isVirtual && layout.left != nil && layout.right != nil && (center || dest.channels == 2) {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(center ? "Center send" : "Dialogue focus").font(.system(size: 12.5, weight: .medium))
                    Text(center ? String(format: "%.2f×", dest.settings.centerSend) :
                        "\(Int((dest.settings.stereoCenterFocus * 100).rounded()))%")
                        .font(Ink.mono(12, .medium)).foregroundStyle(Ink.bright)
                }
                Dial(value: Binding(get: { center ? dest.settings.centerSend : dest.settings.stereoCenterFocus }, set: { value in
                    model.changeOutput(dest.id, key: "focus") { output in
                        if center { output.settings.centerSend = value }
                        else { output.settings.stereoCenterFocus = value }
                    }
                }), range: center ? 0 ... 6 : 0 ... 1, label: center ? "Center send" : "Dialogue focus", reset: 0)
                VerticalRule()
            }
            Button {
                model.editOutput(dest.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Output mix")
                }
            }.buttonStyle(TactileButton(height: 33))
                .help("Open \(dest.name) channels, presets and mixes")
        }
    }
}
