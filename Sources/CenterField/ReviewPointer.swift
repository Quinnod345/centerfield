#if STUDIO_QA
    import AppKit
    import CenterFieldCore

    extension ReviewRun {
        var pointerReport: [String: Any] {
            let hand = model.pointer
            func name<T>(_ value: T?) -> String {
                guard let value else { return "" }
                return String(String(describing: value).prefix { $0 != "(" })
            }
            return [
                "unchanged": model.document == original,
                "near": name(hand.near), "detail": name(hand.detail),
                "traceCount": hand.near?.trace(in: model.field)?.count ?? 0,
                "hint": hand.detail?.explanation(in: model.field, missing: model.unavailable, quick: layout.shortcuts) ?? "",
                "dragging": hand.patch != nil, "target": name(hand.patch?.target),
                "refusal": hand.patch?.refusal ?? "", "draft": model.draftSource != nil,
                "pending": model.pendingSource != nil, "editor": name(model.editor),
                "canUndo": model.canUndo, "canRedo": model.canRedo,
                "cueGain": model.field.cueGainDB, "receiving": model.listening != nil
            ]
        }

        /// The review app stays behind the user's windows. Deliver positions
        /// to its own tracking view, and clicks and drags to its NSWindow.
        func pointerExercise(_ command: String) async -> Bool {
            if let held = heldPoint, ["drop", "cancel", "hold-listen", "release-outside"].contains(command) {
                if command == "cancel" { key(53, "\u{1b}"); await pause(55) }
                let outside = command == "release-outside"
                let release = outside ? CGPoint(x: 1, y: -8) : held
                send(.leftMouseUp, at: release, flags: command == "hold-listen" || outside ? .option : [])
                heldPoint = nil
                return true
            }
            let desk = layout
            guard let content = window.contentView,
                  let source = model.field.sources.last, let socket = desk.sourcePoints[source.id],
                  let monitor = model.field.monitors.first, let outlet = desk.outputPoints[monitor.id],
                  let input = model.field.outputs.last, let bus = desk.outputPoints[input.id],
                  let edge = model.field.paths.last, let wire = desk.cables[edge.id] else { return false }
            func children(_ parent: NSView) -> [NSView] { [parent] + parent.subviews.flatMap { children($0) } }
            let views = children(content)
            guard let tracking = views.compactMap({ $0 as? DeskTrackingView }).first else { return false }
            func grip(_ name: String) -> CGPoint? {
                guard let target = views.first(where: { $0.identifier?.rawValue == name && !$0.isHiddenOrHasHiddenAncestor }) else { return nil }
                let p = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
                return CGPoint(x: p.x, y: size.height - p.y)
            }
            func hover(_ point: CGPoint) {
                let p = windowPoint(point)
                if let event = NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: p.x, y: size.height - p.y),
                                                  modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 1, clickCount: 0, pressure: 0) {
                    tracking.mouseMoved(with: event)
                }
            }
            func hold(_ start: CGPoint, _ end: CGPoint, fine: Bool = false) async {
                let flags: NSEvent.ModifierFlags = fine ? .shift : []
                send(.leftMouseDown, at: start, flags: flags)
                await pause(36)
                for index in 1 ... 12 {
                    let t = Double(index) / 12
                    let p = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                    send(.leftMouseDragged, at: p, flags: flags)
                    await pause(14)
                }
                heldPoint = end
            }
            let body = CGPoint(x: socket.x - 60, y: socket.y)
            let empty = CGPoint(x: desk.width / 2, y: -42)
            let tags = desk.tags(editing: model.selectedPath?.id)
            switch command {
            case "flyby":
                hover(empty)
                hover(body)
                await pause(12)
                hover(wire.point(at: 0.24))
                await pause(12)
                hover(empty)
            case "leave": hover(empty)
            case "source": hover(body)
            case "socket": hover(socket)
            case "output": hover(CGPoint(x: bus.x + 65, y: bus.y))
            case "out-socket": hover(bus)
            case "new": hover(CGPoint(x: desk.newInput.x + 45, y: desk.newInput.y))
            case "wire": hover(wire.point(at: 0.26))
            case "label", "trim", "fine":
                guard let spot = tags[edge.id] else { return false }
                if command == "label" { hover(spot) }
                else {
                    let start = windowPoint(spot)
                    await hold(start, CGPoint(x: start.x - 40, y: start.y), fine: command == "fine")
                    return true
                }
            case "more":
                guard var end = heldPoint else { return false }
                end.x -= 20
                send(.leftMouseDragged, at: end)
                heldPoint = end
                return true
            case "approach":
                // Stop short of the socket, where the jack is awake but has not taken the plug.
                await hold(windowPoint(body), windowPoint(CGPoint(x: outlet.x - 76, y: outlet.y + 34)))
                return true
            case "seat", "plug":
                // The first source to the Mac input: a connection that does not exist yet, to an output that is there.
                guard let first = model.field.sources.first, let from = desk.sourcePoints[first.id] else { return false }
                await hold(windowPoint(CGPoint(x: from.x - 60, y: from.y)), windowPoint(bus))
                if command == "plug" {
                    // A hand lets go as the plug arrives, with the cable still swinging behind it.
                    send(.leftMouseUp, at: windowPoint(bus))
                    heldPoint = nil
                }
                return true
            case "compatible", "duplicate", "outside":
                let to = command == "outside" ? empty : (command == "compatible" ? outlet : bus)
                await hold(windowPoint(body), windowPoint(to))
                return true
            case "self":
                await hold(windowPoint(bus), windowPoint(CGPoint(x: bus.x + 63, y: bus.y)))
                return true
            case "quick", "quick-input", "quick-drop", "quick-cancel":
                guard let id = desk.shortcuts.first?.id, let pt = desk.shortcutPoints[id] else { return false }
                let item = CGPoint(x: pt.x - 50, y: pt.y)
                if command == "quick" { hover(item) }
                else {
                    let to = command == "quick-cancel" ? empty : command == "quick-input" ? desk.newInput : outlet
                    await hold(windowPoint(item), windowPoint(to))
                    return true
                }
            case "fader", "fader-fine", "dial", "dial-fine", "phones", "phones-output":
                let isDial = command.hasPrefix("dial")
                let isPhone = command.hasPrefix("phones")
                guard let start = grip(isDial ? "Dial" : isPhone ? "ListenPhones" : "Fader") else { return false }
                let end = isPhone ? windowPoint(command == "phones" ? socket : outlet)
                    : CGPoint(x: start.x + (isDial ? 0 : -32), y: start.y + (isDial ? 30 : 0))
                await hold(start, end, fine: command.hasSuffix("-fine"))
                return true
            case "small-move":
                let start = windowPoint(socket)
                await drag(from: start, to: CGPoint(x: start.x + 2, y: start.y + 1), steps: 3)
                return true
            default: return false
            }
            await pause(185)
            return true
        }
    }
#endif
