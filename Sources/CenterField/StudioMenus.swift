import AppKit
import CenterFieldCore

/// Both menu bars resolve against the live desk. Only identity travels in a menu item.
enum StudioCommand: Equatable {
    case about, settings, help(HelpTopic), findHelp, back, forward
    case show, close, undo, redo, equalizer, room
    case transport, source, destination, input, scenes, recall(UUID), refresh
    case cycle(Bool), path(UUID), mute(UUID?), gain(Bool), reset, disconnect
    case output(OutputPage), inspect(UUID), preset(MixPreset), savedMix(UUID)
    case headphones, listen, stopListening, hear(ListenPoint)
    case quickAdd, grid, animation
}

@MainActor final class StudioMenus: NSObject, NSMenuDelegate, NSMenuItemValidation {
    let model: CenterFieldViewModel
    let desk: StudioWindow
    let panels: StudioPanels
    private(set) var statusItem: NSStatusItem?
    private(set) var statusMenu = NSMenu(title: "CenterField")
    private var sections: [NSMenu: Section] = [:]
    private enum Section { case paths, outputs, scenes, mixes, mute, listen, status }
    private lazy var helpIndex = GuideIndex { [weak self] topic, query in
        if let topic { self?.panels.show(.help(topic)) } else { self?.panels.search(query) }
    }

    init(model: CenterFieldViewModel, desk: StudioWindow, panels: StudioPanels) {
        self.model = model
        self.desk = desk
        self.panels = panels
    }

    private func submenu(_ title: String, in parent: NSMenu, section: Section? = nil) -> NSMenu {
        let child = NSMenu(title: title)
        child.delegate = self
        if let section { sections[child] = section }
        parent.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
        return child
    }

    // AppKit matches the character produced by Shift (M, Z, ?) even if the modifier
    // mask contains Shift. Using a lowercase key would intercept the unshifted command.
    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ command: StudioCommand, _ key: String = "",
                                        _ modifiers: NSEvent.ModifierFlags = .command, icon: String? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: #selector(performCommand(_:)), keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        item.representedObject = command
        if let icon { item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        update(item, command)
        return item
    }

    private func system(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String = "",
                        _ modifiers: NSEvent.ModifierFlags = .command) {
        let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
    }

    func install() {
        let bar = NSMenu()
        let app = submenu("CenterField", in: bar)
        add(app, "About CenterField", .about)
        app.addItem(.separator())
        add(app, "Settings…", .settings, ",")
        app.addItem(.separator())
        NSApp.servicesMenu = submenu("Services", in: app)
        app.addItem(.separator())
        system(app, "Hide CenterField", #selector(NSApplication.hide(_:)), "h")
        system(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        system(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        system(app, "Quit CenterField", #selector(NSApplication.terminate(_:)), "q")

        let mix = submenu("Mix", in: bar)
        add(mix, "Start Audio", .transport, "d")
        mix.addItem(.separator())
        add(mix, "Listening Room…", .room, "r")
        add(mix, "Equalizer…", .equalizer, "e")
        add(mix, "Add Source…", .source, "n")
        add(mix, "Add Output…", .destination, "o")
        add(mix, "New Mac Input…", .input, "i")
        mix.addItem(.separator())
        add(mix, "Scenes…", .scenes, "s")
        _ = submenu("Recall Scene", in: mix, section: .scenes)
        mix.addItem(.separator())
        add(mix, "Refresh Audio Devices", .refresh, "r", [.command, .option])

        let edit = submenu("Edit", in: bar)
        add(edit, "Undo", .undo, "z")
        add(edit, "Redo", .redo, "Z", [.command, .shift])
        edit.addItem(.separator())
        system(edit, "Cut", #selector(NSText.cut(_:)), "x")
        system(edit, "Copy", #selector(NSText.copy(_:)), "c")
        system(edit, "Paste", #selector(NSText.paste(_:)), "v")
        system(edit, "Delete", #selector(NSText.delete(_:)))
        system(edit, "Select All", #selector(NSText.selectAll(_:)), "a")

        let connection = submenu("Connection", in: bar)
        _ = submenu("Select Connection", in: connection, section: .paths)
        add(connection, "Next Connection", .cycle(false))
        add(connection, "Previous Connection", .cycle(true))
        connection.addItem(.separator())
        add(connection, "Raise Level", .gain(true))
        add(connection, "Lower Level", .gain(false))
        add(connection, "Mute Connection", .mute(nil))
        add(connection, "Reset Path", .reset)
        connection.addItem(.separator())
        add(connection, "Disconnect", .disconnect)

        let output = submenu("Output", in: bar)
        add(output, "Output Mix…", .output(.mix), "M", [.command, .shift])
        add(output, "Channel Trims…", .output(.channels))
        add(output, "Channel Sends…", .output(.sends))
        add(output, "Signal…", .output(.signal), "I", [.command, .shift])
        output.addItem(.separator())
        _ = submenu("Edit Output", in: output, section: .outputs)
        _ = submenu("Apply Preset", in: output, section: .mixes)

        let listen = submenu("Listen", in: bar)
        add(listen, "Headphone Output…", .headphones, "l", [.command, .option])
        add(listen, "Listen to Selection", .listen)
        _ = submenu("Listen To", in: listen, section: .listen)
        add(listen, "Return to Monitor Mix", .stopListening, ".", .command)

        let view = submenu("View", in: bar)
        add(view, "Show Quick Add", .quickAdd)
        add(view, "Show Dot Grid", .grid)
        add(view, "Animate Signal on Cables", .animation)
        view.addItem(.separator())
        system(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let windows = submenu("Window", in: bar)
        add(windows, "Close", .close, "w")
        system(windows, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        system(windows, "Zoom", #selector(NSWindow.performZoom(_:)))
        windows.addItem(.separator())
        add(windows, "Show CenterField", .show, "1")
        system(windows, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = windows

        let help = submenu("Help", in: bar)
        add(help, "CenterField Help", .help(.start), "?", .command)
        add(help, "Keyboard Shortcuts", .help(.shortcuts), "/")
        help.addItem(.separator())
        add(help, "Search Help…", .findHelp, "f")
        add(help, "Back", .back, "[")
        add(help, "Forward", .forward, "]")
        help.addItem(.separator())
        add(help, "Create a Mac Input", .help(.macInput))
        add(help, "Share Audio on a Call", .help(.calls))
        add(help, "Connect an AirPlay Speaker", .help(.airPlay))
        add(help, "Build a Listening Room", .help(.room))
        add(help, "Sync Speaker Timing", .help(.sync))
        add(help, "Measure at Your Seat", .help(.measure))
        add(help, "Watch the Replay", .help(.replay))
        add(help, "Edit an EQ Curve", .help(.equalizer))
        add(help, "Find the Right Sound", .help(.suggestions))
        add(help, "Tune a High-Pass Filter", .help(.filters))
        add(help, "Check Your Speakers", .help(.channels))
        add(help, "Troubleshoot Audio", .help(.silent))
        add(help, "Audio Permissions", .help(.privacy))
        NSApp.mainMenu = bar
        NSApp.helpMenu = help
        NSApp.registerUserInterfaceItemSearchHandler(helpIndex)

        statusMenu.delegate = self
        sections[statusMenu] = .status
        model.statusVisibilityChanged = { [weak self] in self?.configureStatus() }
        model.playbackChanged = { [weak self] in self?.updateIcon() }
        configureStatus()
    }

    func uninstall() {
        NSApp.unregisterUserInterfaceItemSearchHandler(helpIndex)
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        model.statusVisibilityChanged = nil
        model.playbackChanged = nil
    }

    private func configureStatus() {
        guard !model.isReview else { return }
        if model.preferences.showStatusItem {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.menu = statusMenu
                statusItem = item
            }
            updateIcon()
        } else if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let active = model.isRouteActive
        let image = NSImage(size: NSSize(width: active ? 26 : 20, height: 18), flipped: false) { _ in
            NSColor.black.set()
            for n in 0 ..< 3 {
                let y = CGFloat(3 + n * 4)
                let track = NSBezierPath()
                track.move(to: .init(x: 2, y: y))
                track.line(to: .init(x: 5, y: y))
                track.curve(to: .init(x: 15, y: y + 4), controlPoint1: .init(x: 9, y: y), controlPoint2: .init(x: 11, y: y + 4))
                track.line(to: .init(x: 18, y: y + 4))
                track.lineWidth = 1.9
                track.lineCapStyle = .round
                track.stroke()
            }
            if active { NSBezierPath(ovalIn: .init(x: 21, y: 7, width: 4, height: 4)).fill() }
            return true
        }
        image.isTemplate = true
        button.image = image
        button.setAccessibilityLabel("CenterField")
        button.toolTip = active ? "CenterField · Audio running" : "CenterField · Audio stopped"
    }

    private func fillStatus(_ menu: NSMenu) {
        let state = model.isChangingRoute ? "Switching audio…" : model.isRouteActive ? "Audio running" : "Audio stopped"
        let status = "\(state)  ·  \(model.field.paths.count) \(model.field.paths.count == 1 ? "path" : "paths")"
        if !menu.items.isEmpty { menu.items[0].title = status; return }
        menu.addItem(.sectionHeader(title: status))
        add(menu, "Show CenterField", .show, icon: "macwindow")
        add(menu, "Start Audio", .transport)
        menu.addItem(.separator())
        add(menu, "Listening Room…", .room, icon: "hifispeaker.2")
        add(menu, "Equalizer…", .equalizer, icon: "waveform")
        _ = submenu("Mute Connections", in: menu, section: .mute)
        _ = submenu("Output Mixes", in: menu, section: .outputs)
        _ = submenu("Recall Scene", in: menu, section: .scenes)
        add(menu, "Scenes…", .scenes)
        menu.addItem(.separator())
        _ = submenu("Listen To", in: menu, section: .listen)
        add(menu, "Return to Monitor Mix", .stopListening)
        add(menu, "Headphone Output…", .headphones)
        menu.addItem(.separator())
        add(menu, "Settings…", .settings, icon: "gearshape")
        add(menu, "CenterField Help", .help(.start), icon: "questionmark.circle")
        system(menu, "Quit CenterField", #selector(NSApplication.terminate(_:)))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if let section = sections[menu] {
            if section == .status { fillStatus(menu) } else { fill(menu, section) }
        }
        for item in menu.items {
            if let command = item.representedObject as? StudioCommand { update(item, command) }
        }
    }

    private func fill(_ menu: NSMenu, _ section: Section) {
        menu.removeAllItems()
        let field = model.field
        func name(_ path: SignalPath) -> String { "\(field.name(path.from)) → \(field.name(path.to))" }
        switch section {
        case .status: return
        case .paths, .mute:
            for p in field.paths {
                add(menu, name(p), section == .mute ? .mute(p.id) : .path(p.id))
            }
            if field.paths.isEmpty { menu.addItem(.sectionHeader(title: "No connections")) }
        case .outputs:
            for d in field.outputs { add(menu, d.name, .inspect(d.id)) }
            if field.outputs.isEmpty { add(menu, "Add Output…", .destination) }
        case .scenes:
            for scene in model.document.scenes { add(menu, scene.name, .recall(scene.id)) }
            if model.document.scenes.isEmpty {
                menu.addItem(.sectionHeader(title: "No saved scenes"))
                add(menu, "Save Scene…", .scenes)
            }
        case .mixes:
            if let selected = model.selectedOutput {
                menu.addItem(.sectionHeader(title: selected.name))
                for preset in MixPreset.allCases where preset.supported(on: model.field.speakerLayout(selected)) { add(menu, preset.title, .preset(preset), icon: preset.systemImage) }
                if !model.document.mixes.isEmpty { menu.addItem(.separator()) }
                for mix in model.document.mixes { add(menu, mix.name, .savedMix(mix.id)) }
            } else { add(menu, "Add Output…", .destination) }
        case .listen:
            if field.headphoneID == nil {
                add(menu, "Choose Headphone Output…", .headphones)
            } else {
                if !field.sources.isEmpty { menu.addItem(.sectionHeader(title: "Before processing")) }
                for source in field.sources { add(menu, source.name, .hear(.source(source.id))) }
                if !field.paths.isEmpty { menu.addItem(.sectionHeader(title: "After processing")) }
                for path in field.paths { add(menu, name(path), .hear(.path(path.id))) }
                menu.addItem(.sectionHeader(title: "Output mixes"))
                for output in field.outputs { add(menu, output.name, .hear(.output(output.id))) }
            }
        }
    }

    private var textEditor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    private func update(_ item: NSMenuItem, _ command: StudioCommand) {
        var checked = false
        switch command {
        case .transport:
            item.title = model.isChangingRoute ? "Switching Audio…" : model.isRouteActive ? "Stop Audio" : "Start Audio"
            if item.menu == statusMenu {
                item.image = NSImage(systemSymbolName: model.isRouteActive ? "stop.fill" : "play.fill", accessibilityDescription: nil)
            }
        case .mute(let id):
            if let id { checked = model.field.path(id)?.muted == true }
            else { item.title = model.selectedPath?.muted == true ? "Unmute Connection" : "Mute Connection" }
        case .gain(let up): item.title = "\(up ? "Raise" : "Lower") Level by \(model.preferences.step.label)"
        case .listen: item.title = model.listening != nil && model.listening == model.selection?.point ? "End Listening" : "Listen to Selection"
        case .path(let id): checked = model.selectedPath?.id == id
        case .inspect(let id): checked = model.selectedOutput?.id == id
        case .recall(let id): checked = model.document.scenes.first(where: { $0.id == id })?.name == model.title && !model.dirty
        case .preset(let preset):
            if let dest = model.selectedOutput { checked = model.matchingMix(for: dest) == .factory(preset) }
        case .savedMix(let id):
            if let dest = model.selectedOutput { checked = model.matchingMix(for: dest) == .saved(id) }
        case .hear(let point): checked = model.listening == point
        case .grid: checked = model.preferences.showGrid
        case .quickAdd: checked = model.preferences.quickAdd
        case .animation: checked = model.preferences.animatedCables
        case .close: item.title = desk.attachedSheet != nil && !panels.helpFocused ? "Close Sheet" : "Close Window"
        default: break
        }
        item.state = checked ? .on : .off
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = item.representedObject as? StudioCommand else { return false }
        update(item, command)
        return available(command)
    }

    func available(_ command: StudioCommand) -> Bool {
        let free = model.editor == nil && desk.attachedSheet == nil
        switch command {
        case .settings, .show, .room, .about, .help, .findHelp, .grid, .animation, .quickAdd: return true
        case .back: return panels.helpFocused && panels.guide.canGoBack
        case .forward: return panels.helpFocused && panels.guide.canGoForward
        case .close: return NSApp.keyWindow != nil
        case .undo, .redo:
            if let editor = textEditor { return command == .undo ? editor.undoManager?.canUndo == true : editor.undoManager?.canRedo == true }
            if roomHasKeys {
                return command == .undo ? panels.room.canUndo : panels.room.canRedo
            }
            if !free {
                guard case .output = model.editor else { return false }
                let stack = command == .undo ? model.previousField : model.nextField
                guard let id = model.selectedOutput?.id, stack?.output(id) != nil else { return false }
            }
            return command == .undo ? model.canUndo : model.canRedo
        case .equalizer: return model.selectedEQ != nil
        case .transport: return !model.measuring && !model.isChangingRoute && (model.isRouteActive || free)
        case .refresh: return !model.isChangingRoute
        case .source, .destination, .input, .scenes, .headphones: return free
        case .recall(let id): return free && model.document.scenes.contains { $0.id == id }
        case .cycle: return free && !model.field.paths.isEmpty
        case .path(let id): return free && model.field.path(id) != nil
        case .mute(let id): return free && (id.map { model.field.path($0) != nil } ?? (model.selectedPath != nil))
        case .gain, .reset, .disconnect: return free && model.selectedPath != nil
        case .inspect(let id): return free && model.field.output(id) != nil
        case .output, .preset, .savedMix: return free && model.selectedOutput != nil
        case .listen: return free && model.selection != nil && model.isRouteActive
        case .hear(let point): return free && model.isRouteActive && model.field.headphoneID != nil &&
            model.contains(point.id) && !model.unavailable.contains(point.id)
        case .stopListening: return model.listening != nil
        }
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? StudioCommand, available(command) else { return }
        execute(command)
    }

    /// Undo, Redo and Close belong to the room while it is open in the desk.
    private var roomHasKeys: Bool {
        model.roomOpen && desk.attachedSheet == nil && (desk.isKeyWindow || model.isReview)
    }

    private func showDesk() {
        if !model.isReview { NSApp.activate() }
        if desk.isMiniaturized { desk.deminiaturize(nil) }
        desk.makeKeyAndOrderFront(nil)
    }

    private func edit(_ editor: Editor) {
        showDesk()
        model.editor = editor
    }

    func execute(_ command: StudioCommand) {
        switch command {
        case .equalizer: if let target = model.selectedEQ { panels.show(.equalizer(target)) }
        case .room:
            if model.roomOpen { model.closeRoom() } else { panels.show(.room) }
        case .about: panels.show(.about)
        case .settings: panels.show(.settings)
        case .help(let topic): panels.show(.help(topic))
        case .findHelp:
            if panels.helpFocused { panels.guide.focusSearch() }
            else { panels.search("") }
        case .back: panels.guide.back()
        case .forward: panels.guide.forward()
        case .show: showDesk()
        case .close:
            if let sheet = desk.attachedSheet, NSApp.keyWindow === sheet || NSApp.keyWindow === desk {
                model.editor = nil
            } else if roomHasKeys { model.closeRoom() }
            else { NSApp.keyWindow?.performClose(nil) }
        case .undo:
            if let textEditor { textEditor.undoManager?.undo() }
            else if roomHasKeys { panels.room.undo() }
            else { model.undo() }
        case .redo:
            if let textEditor { textEditor.undoManager?.redo() }
            else if roomHasKeys { panels.room.redo() }
            else { model.redo() }
        case .transport:
            Task { [weak self] in
                guard let self else { return }
                let starting = !model.isRouteActive
                await model.toggleRoute()
                if starting && !model.isRouteActive && !model.isChangingRoute { showDesk() }
            }
        case .source: edit(.source)
        case .destination: edit(.destination)
        case .input: edit(.input(model.pendingSource))
        case .scenes: edit(.scenes)
        case .headphones: edit(.listen)
        case .recall(let id):
            if let scene = model.document.scenes.first(where: { $0.id == id }) { model.recall(scene) }
        case .refresh: Task { await model.refresh() }
        case .cycle(let backwards):
            showDesk()
            _ = model.handle(key: 48, characters: "\t", reverse: backwards)
        case .path(let id): showDesk(); model.select(.path(id))
        case .mute(let id):
            if let pathID = id ?? model.selectedPath?.id { model.changePath(pathID) { $0.muted.toggle() } }
        case .gain(let up): model.adjustSelectedPath(up ? 1 : -1)
        case .reset:
            if let path = model.selectedPath { model.resetPath(path.id) }
        case .disconnect:
            if let path = model.selectedPath { model.remove(path.id) }
        case .output(let page):
            if let out = model.selectedOutput { showDesk(); model.editOutput(out.id, page: page) }
        case .inspect(let id): showDesk(); model.editOutput(id)
        case .preset(let preset): model.applyPreset(preset)
        case .savedMix(let id):
            if let mix = model.document.mixes.first(where: { $0.id == id }) { model.applyMix(mix) }
        case .listen:
            if let selection = model.selection {
                if model.field.headphoneID == nil { showDesk() }
                model.toggleListening(selection.point)
            }
        case .stopListening: model.listen(nil)
        case .hear(let point): model.toggleListening(point)
        case .quickAdd: model.preferences.quickAdd.toggle()
        case .grid: model.preferences.showGrid.toggle()
        case .animation: model.preferences.animatedCables.toggle()
        }
    }
}
