#if STUDIO_QA
    import AppKit
    import CenterFieldCore
    import CoreAudio
    import Foundation

    /// Native acceptance fixture. Only the dedicated review target compiles this
    /// code. Events stay in its own window, with no global input or focus change.
    @MainActor final class ReviewRun {
        static var directory: URL? {
            guard Bundle.main.bundleIdentifier == "dev.centerfield.review",
                  let root = Bundle.main.object(forInfoDictionaryKey: "CFReviewRoot") as? String else { return nil }
            let base = URL(fileURLWithPath: root, isDirectory: true)
            if let folder = try? String(contentsOf: base.appendingPathComponent("suite"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines), ["small", "large", "preview"].contains(folder) {
                return base.appendingPathComponent(folder, isDirectory: true)
            }
            return base
        }

        static var mode: String {
            guard let root = directory else { return "" }
            return (try? String(contentsOf: root.appendingPathComponent("fixture"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        static let reduceFilterMotion = mode == "desktop-preview"

        static func prepare(_ legacy: ConfigurationStore) throws {
            let store = StudioStore(beside: legacy)
            guard try store.read() == nil else { return }
            if testingPanels { try preparePanels(store); return }
            if mode.hasPrefix("desktop-") {
                let app = FieldSource(name: "Music", kind: .application("com.apple.Music"))
                let second = FieldSource(name: "Presentation", kind: .tone(750))
                let count = mode == "desktop-small" ? 2 : 6
                let map = SpeakerChannelMap.fallback(channelCount: count)
                let monitor = Destination(name: count == 2 ? "Studio speakers" : "Studio receiver",
                                          deviceUID: "dev.centerfield.review.offline", map: map)
                let input = Destination(name: "Call mix")
                var field = Field(sources: [app, second], outputs: [monitor, input], headphoneID: monitor.id)
                field.connect(app.id, to: monitor.id, gainDB: -9)
                field.connect(second.id, to: input.id)
                let mixes = [("Evening", MixPreset.night), ("Speech", .dialogue), ("Living room", .frontWash)].map { name, preset in
                    SavedScene(name: name, channelCount: 6, settings: preset.settings(for: .fallback(channelCount: 6)))
                }
                try store.write(.init(field: field, mixes: mixes))
                return
            }
            guard ["small", "large"].contains(mode) else { return }
            let inv = try Inventory.read()
            guard let device = inv.outputs.first(where: { $0.name == "BlackHole 2ch" }),
                  try !AudioHardwareDevice(id: device.id).isRunningInAProcess, device.id != inv.defaultID,
                  try device.id != AudioHardwareSystem.shared.defaultInputDevice?.id else {
                throw FieldError("Needs an idle dedicated loopback for the UI fixture.")
            }
            let a = FieldSource(name: "750 Hz", kind: .tone(750))
            let b = FieldSource(name: "1500 Hz", kind: .tone(1500))
            let out = Destination(device)
            var f = Field(sources: [a, b], outputs: [out], headphoneID: out.id, cueGainDB: -12)
            f.connect(a.id, to: out.id, gainDB: -9)
            try store.write(.init(field: f))
        }

        let window: StudioWindow
        let model: CenterFieldViewModel
        let root: URL
        let original: StudioDocument
        let menus: StudioMenus
        init(window: StudioWindow, model: CenterFieldViewModel, menus: StudioMenus) {
            self.menus = menus
            self.window = window
            self.model = model
            self.original = model.document
            self.root = Self.directory!
            guard Self.testingPanels || ["small", "large", "desktop-small", "desktop-large", "desktop-preview"].contains(Self.mode) else { return }
            let size = Self.mode.hasSuffix("small") ? NSSize(width: 920, height: 600) : NSSize(width: 1280, height: 800)
            window.setContentSize(size)
            window.center()
            Task {
                await pause(750)
                snapshot("launch")
                // Finite review run. Requests select from the fixed actions below.
                for _ in 0 ..< 9000 {
                    await pause(100)
                    let request = root.appendingPathComponent("action")
                    guard let command = try? String(contentsOf: request, encoding: .utf8)
                        .trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else { continue }
                    try? FileManager.default.removeItem(at: request)
                    await exercise(command)
                    await pause(360)
                    snapshot(command)
                }
            }
        }

        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        var size: CGSize { window.contentView!.bounds.size }
        var layout: DeskLayout {
            let height = size.height - DeskLayout.header - 1.65 - DeskLayout.column - DeskLayout.footer
            return DeskLayout(size: CGSize(width: size.width, height: height), field: model.field,
                              shortcuts: AppLibrary.shared.suggestions(model))
        }

        func windowPoint(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x, y: p.y + DeskLayout.header + 1.65 + DeskLayout.column)
        }

        var lastHit = ""
        var heldPoint: CGPoint?
        func send(_ type: NSEvent.EventType, at p: CGPoint, flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            if let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: size.height - p.y), modifierFlags: flags,
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, eventNumber: 1, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) {
                if let root = window.contentView?.superview {
                    let hit = root.hitTest(event.locationInWindow)
                    lastHit = String(describing: Swift.type(of: hit ?? root))
                }
                window.sendEvent(event)
            }
        }

        func key(_ code: UInt16, _ string: String = "") {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: string, charactersIgnoringModifiers: string, isARepeat: false, keyCode: code) {
                    window.sendEvent(event)
                }
            }
        }

        func drag(from: CGPoint, to: CGPoint, steps: Int = 18) async {
            send(.leftMouseDown, at: from)
            await pause(40)
            for i in 1 ... steps {
                let t = CGFloat(i) / CGFloat(steps)
                send(.leftMouseDragged, at: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
                await pause(19)
            }
            await pause(80)
            send(.leftMouseUp, at: to)
        }

        private func filterExercise(_ command: String) async {
            handled = false
            guard let sheet = window.attachedSheet, let content = sheet.contentView else { return }
            func key(_ code: UInt16, _ value: String, _ flags: NSEvent.ModifierFlags = []) {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                            context: nil, characters: value, charactersIgnoringModifiers: value,
                            isARepeat: false, keyCode: code) {
                        sheet.sendEvent(event)
                    }
                }
            }
            func mouse(_ type: NSEvent.EventType, _ position: NSPoint, fine: Bool = false) {
                if let event = NSEvent.mouseEvent(with: type, location: position,
                        modifierFlags: fine ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: sheet.windowNumber, context: nil, eventNumber: 1,
                        clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                    sheet.sendEvent(event)
                }
            }
            handled = true
            switch command {
            case "filter-inc": key(124, "\u{f703}"); return
            case "filter-ten": key(124, "\u{f703}", .shift); return
            case "filter-space": key(49, " "); return
            case "filter-escape": key(53, "\u{1b}"); return
            case "filter-return": key(36, "\r"); return
            default: break
            }
            let compact = command == "filter-open" || command == "filter-scrub"
            let tag = compact ? "FilterStrip" : "FilterGraph"
            func children(_ parent: NSView) -> [NSView] { [parent] + parent.subviews.flatMap { children($0) } }
            guard let graph = children(content).filter({ $0.identifier?.rawValue == tag && !$0.isHiddenOrHasHiddenAncestor })
                .sorted(by: { $0.convert(.zero as CGPoint, to: nil).y > $1.convert(.zero as CGPoint, to: nil).y }).first
            else { handled = false; return }
            func point(_ t: Double) -> CGPoint {
                let margin: CGFloat = compact ? 6 : 39
                let width = graph.bounds.width - margin - (compact ? 6 : 14)
                let pt = CGPoint(x: margin + width * t, y: graph.bounds.midY)
                return graph.convert(pt, to: nil)
            }
            if ["filter-preview", "filter-leave", "filter-flyby", "filter-preview-off"].contains(command) {
                let name = command == "filter-preview-off" ? "CutoffStop0" : "CutoffStop200"
                guard let tracker = children(content).first(where: { $0.identifier?.rawValue == name }) as? DeskTrackingView
                else { handled = false; return }
                func track(_ inside: Bool) {
                    let local = inside ? CGPoint(x: tracker.bounds.midX, y: tracker.bounds.midY)
                        : CGPoint(x: tracker.bounds.minX - 6, y: tracker.bounds.minY - 6)
                    if let event = NSEvent.mouseEvent(with: .mouseMoved, location: tracker.convert(local, to: nil),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: sheet.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0) {
                        lastHit = name
                        if command == "filter-leave" { tracker.mouseExited(with: event) }
                        else { tracker.mouseMoved(with: event) }
                    }
                }
                track(command != "filter-leave")
                if command == "filter-flyby" { await pause(20); track(false) }
                return
            }
            if command == "filter-field" {
                let field = graph.convert(CGPoint(x: graph.bounds.width - 61, y: -25), to: nil)
                mouse(.leftMouseDown, field)
                await pause(60)
                mouse(.leftMouseUp, field)
                await pause(120)
                handled = sheet.firstResponder is NSTextView
                return
            }
            if command == "filter-type" {
                guard let editor = sheet.firstResponder as? NSTextView else { handled = false; return }
                editor.selectAll(nil)
                key(18, "1")
                key(20, "3")
                key(25, "9")
                return
            }
            let fine = command == "filter-fine"
            let start = point(0.35)
            var end = point(0.50)
            if fine { end = CGPoint(x: start.x + 15, y: start.y) }
            if command == "filter-open" { end = start }
            lastHit = String(describing: type(of: content.superview?.hitTest(start) ?? content))
            mouse(.leftMouseDown, start, fine: fine)
            await pause(40)
            if end != start {
                for i in 1 ... 18 {
                    let t = Double(i) / 18
                    let at = CGPoint(x: start.x + t * (end.x - start.x), y: start.y)
                    mouse(.leftMouseDragged, at, fine: fine)
                    await pause(19)
                }
            }
            if command == "filter-cancel" {
                key(53, "\u{1b}")
                await pause(80)
            }
            mouse(.leftMouseUp, end, fine: fine)
        }

        func exercise(_ command: String) async {
            if await motionExercise(command) { handled = true; return }
            if await acousticExercise(command) { handled = true; return }
            if command.hasPrefix("pointer-") { handled = await pointerExercise(String(command.dropFirst(8))); return }
            if command.hasPrefix("filter-") { await filterExercise(command); return }
            if menuExercise(command) { return }
            let desk = layout
            guard let b = model.field.sources.last,
                  let out = model.field.monitors.first, let socket = desk.sourcePoints[b.id],
                  let dest = desk.outputPoints[out.id], let path = model.field.paths.last,
                  let cable = desk.cables[path.id] else { return }
            let end = windowPoint(dest)
            let origin = windowPoint(socket)
            let mid = windowPoint(cable.middle)
            switch command {
            case "connect":
                await drag(from: origin, to: CGPoint(x: end.x - 19, y: end.y + 11))
            case "cancel":
                await drag(from: origin, to: CGPoint(x: end.x - 118, y: end.y + 99))
            case "trace":
                let target = end
                send(.leftMouseDown, at: target); await pause(80); send(.leftMouseUp, at: target)
            case "select":
                send(.leftMouseDown, at: mid); await pause(75); send(.leftMouseUp, at: mid)
            case "source-click":
                send(.leftMouseDown, at: origin); await pause(65); send(.leftMouseUp, at: origin)
            case "level", "level-centered":
                // Drag either by the edge or by the center of the same thumb.
                let unity = (desk.inlineWidth - 44) * 0.26
                let x = command == "level-centered" ? unity : 50
                await drag(from: CGPoint(x: mid.x + x, y: mid.y - 2), to: CGPoint(x: mid.x + 19, y: mid.y - 2))
            case "audition":
                let base = CGPoint(x: desk.margin + 27, y: size.height - DeskLayout.footer / 2)
                send(.leftMouseDown, at: base)
                await pause(60)
                send(.leftMouseDragged, at: CGPoint(x: base.x + 4, y: base.y - 20))
                await pause(90)
                for (name, point) in [("before", origin), ("after", mid), ("sum", end)] {
                    send(.leftMouseDragged, at: point)
                    await pause(500)
                    snapshot(name)
                }
                send(.leftMouseUp, at: end)
            case "mute": key(46, "m")
            case "tab": key(48, "\t")
            case "up": key(126)
            case "down": key(125)
            case "escape": key(53)
            case "delete": key(51)
            case "listen": key(37, "l")
            default: break
            }
        }

        private var handled = false
        private func menuExercise(_ command: String) -> Bool {
            guard let main = NSApp.mainMenu else { return false }
            let key: String
            var modifiers: NSEvent.ModifierFlags = .command
            switch command {
            case "picker-down", "picker-return", "picker-escape":
                let target = NSApp.windows.first {
                    $0.isVisible && String(describing: type(of: $0)).localizedCaseInsensitiveContains("popover")
                }
                handled = false
                if let target {
                    let code: UInt16 = command == "picker-down" ? 125 : command == "picker-return" ? 36 : 53
                    let text = command == "picker-down" ? "\u{f701}" : command == "picker-return" ? "\r" : "\u{1b}"
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                                                       context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
                                                       keyCode: code) {
                            target.sendEvent(event)
                            handled = true
                        }
                    }
                }
                return true
            case "equalizer": key = "e"
            case "room": key = "r"
            case "settings": key = ","
            case "help": key = "?"; modifiers.insert(.shift)
            case "shortcuts": key = "/"
            case "headphones": key = "l"; modifiers.insert(.option)
            case "output": key = "M"; modifiers.insert(.shift)
            case "add-output": key = "o"
            case "signal": key = "I"; modifiers.insert(.shift)
            case "find": key = "f"
            case "desk": key = "1"
            case "scenes": key = "s"
            case "input": key = "i"
            case "undo": key = "z"
            case "redo": key = "Z"; modifiers.insert(.shift)
            case "about", "grid", "status-mute", "status-scenes", "status-settings":
                let bar = command.hasPrefix("status-") ? menus.statusMenu : main
                handled = false
                let target: StudioCommand = switch command {
                case "about": .about
                case "grid": .grid
                case "status-scenes": .scenes
                case "status-settings": .settings
                default: .mute(model.field.paths.first?.id)
                }
                func dispatch(_ menu: NSMenu) {
                    menus.menuNeedsUpdate(menu)
                    for (i, item) in menu.items.enumerated() {
                        if let c = item.representedObject as? StudioCommand, c == target, menus.validateMenuItem(item) {
                            menu.performActionForItem(at: i)
                            handled = true
                            return
                        }
                        if let sub = item.submenu, sub.delegate === menus { dispatch(sub) }
                        if handled { return }
                    }
                }
                dispatch(bar)
                return true
            case "dismiss-panels":
                for panel in NSApp.windows where ["Settings", "About CenterField", "CenterField Help"].contains(panel.title) {
                    panel.close()
                }
                handled = true
                return true
            default: return false
            }
            handled = false
            let codes: [String: UInt16] = ["e": 14, ",": 43, "?": 44, "/": 44, "l": 37, "M": 46, "I": 34, "i": 34, "f": 3, "1": 18, "s": 1, "z": 6, "Z": 6]
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: codes[key] ?? 0) {
                handled = main.performKeyEquivalent(with: event)
            }
            return true
        }

        func snapshot(_ step: String) {
            var report: [String: Any] = [
                "handled": handled, "frontLevel": model.settings.dryGain, "limiter": model.settings.hardLimit,
                "typing": window.attachedSheet?.firstResponder is NSTextView, "reducedFilters": Self.reduceFilterMotion,
                "curve": model.expandedFilter?.title(in: model.field) ?? "",
                "hz": model.expandedFilter?.value(in: model.field) ?? -1,
                "cutoffs": model.settings.channelSends.sends.map(\.highPassHz),
                "bass": model.settings.centerBassGuardHz,
                "sends": model.settings.channelSends.sends.count, "scenes": model.document.scenes.count,
                "firstMuted": model.field.paths.first?.muted ?? false, "firstLevel": model.field.paths.first?.gainDB ?? 0,
                "types": NSApp.windows.filter(\.isVisible).map { String(describing: type(of: $0)) },
                "outputPage": model.outputPage.title, "grid": model.preferences.showGrid,
                "quickAdd": model.preferences.quickAdd, "stepSize": model.preferences.step.decibels,
                "keepPlaying": model.preferences.keepPlaying, "menuBar": model.preferences.showStatusItem,
                "windows": NSApp.windows.filter(\.isVisible).map(\.title),
                "savedSounds": model.document.tones?.saved.count ?? 0,
                "lastChoices": model.document.tones?.choices.count ?? 0,
                "learning": model.preferences.learnPresets, "suggested": model.preferences.suggestOnly,
                "guide": menus.panels.guide.place.topic?.rawValue ?? "", "query": menus.panels.guide.place.query,
                "step": step, "lastHit": lastHit, "width": Int(size.width), "height": Int(size.height), "pid": getpid(),
                "paths": model.field.paths.count, "sources": model.field.sources.count, "outputs": model.field.outputs.count,
                "selection": String(describing: model.selection), "status": model.status, "running": model.isRouteActive,
                "listening": String(describing: model.listening), "blocks": model.meters.values.blocks,
                "late": model.meters.values.late, "underruns": model.meters.values.underruns, "overruns": model.meters.values.overruns,
                "keyWindow": window.isKeyWindow, "active": NSApp.isActive
            ]
            if let target = model.equalizerTarget, let eq = target.equalizer(in: model.field) {
                report["eqKind"] = target.stage
                report["eqActive"] = eq.activeCount
                report["eqGain"] = eq.bands[4].gainDB
                report["eqFrequency"] = eq.bands[4].frequency
                report["eqQ"] = eq.bands[4].q
                report["eqBypass"] = eq.bypassed
                report["eqHistory"] = model.document.tones?.choices.count ?? 0
                report["eqSaved"] = model.document.tones?.saved.count ?? 0
            }
            if Self.testingPanels {
                report["airPlayChoices"] = model.field.monitors.compactMap(model.inventory.device).filter(\.isAirPlay).map(\.name)
            }
            if Self.testingPanels {
                // The room lives in the desk window, so its draft reports whether it is open or not.
                let editor = model.room
                report["roomTry"] = editor.preview?.room.layout.title ?? ""
                report["roomMeasured"] = editor.verification?.spreadMS ?? -1
                report["roomArmed"] = editor.rememberPositions
                report["roomLearned"] = editor.room.speakerReference?.count ?? 0
                report["roomMic"] = editor.microphone?.uid ?? ""
                report["roomMicChannel"] = editor.measurementInput?.channel ?? -1
                report["roomMicSaved"] = editor.savedMic?.channel ?? -1
                report["roomRecheck"] = editor.draft.recheck?.repair.moves.count ?? 0
                report["roomSend"] = model.field.monitors.first?.settings.channelSends.sends.first?.sourceChannel ?? -1
                report["roomProposedLeft"] = editor.preview?.room.speakers.first { $0.role == .left }?.channel ?? -1
                report["draftCenter"] = editor.room.speakers.first { $0.role == .center }?.channel ?? -1
                report["deskCenter"] = model.field.room?.speakers.first { $0.role == .center }?.channel ?? -1
                report["deskWidth"] = model.field.monitors.first?.channels ?? 0
                report["deskOffline"] = model.field.monitors.filter { model.unavailable.contains($0.id) }.count
                report["roomSourceCount"] = editor.room.sources.count
                report["roomDeskCount"] = model.field.room?.sources.count ?? 0
                report["roomEvidence"] = editor.room.speakers.map { editor.draft.timing($0.address).basis.rawValue }
                report["roomSize"] = editor.room.speakers.count
                report["roomNumber"] = editor.room.layout.title
                report["roomPage"] = editor.page.title
                report["roomSelected"] = editor.draft.selected.count
                report["roomApplied"] = model.field.room?.speakers.count ?? 0
                report["roomLeft"] = editor.room.speakers.first { $0.role == .left }?.channel ?? -1
                report["roomDelay"] = editor.room.speakers.map { editor.draft.timing($0.address).delayMS }.max() ?? -1
                report["roomTrim"] = editor.room.speakers.map { editor.draft.timing($0.address).trimDB }.max() ?? -25
                report["roomWarning"] = editor.warning ?? ""
                report["measuring"] = model.measuring
                report["audition"] = model.testingSpeaker != nil
            }
            report.merge(pointerReport) { _, right in right }
            report.merge(motionReport) { _, right in right }
            if let p = model.field.paths.last {
                report["lastID"] = p.id.uuidString; report["from"] = p.from.uuidString; report["to"] = p.to.uuidString
                report["db"] = p.gainDB; report["filter"] = p.highPassHz; report["muted"] = p.muted
                report["mapping"] = p.mapping?.count ?? -1
            }
            if let dest = model.field.monitors.first {
                report["incoming"] = model.field.incoming(dest.id).count
                report["peak"] = model.meters.raw.peaks[dest.id] ?? 0
                report["consumed"] = model.meters.raw.consumed[dest.id] ?? 0
            }
            guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return }
            try? data.write(to: root.appendingPathComponent(step + ".json"), options: .atomic)
        }
    }
#endif
