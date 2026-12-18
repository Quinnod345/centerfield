#if STUDIO_QA
    import AppKit
    import CenterFieldCore

    extension ReviewRun {
        static var testingPanels: Bool { mode.hasPrefix("acoustic-") }
        static var fixtureInventory: Inventory {
            func output(_ i: UInt32, _ name: String, _ count: Int, _ transport: AudioTransport, _ ms: Double) -> AudioDeviceSummary {
                .init(id: 0xff00_0000 + i, uid: "review.\(i)", name: name, outputChannelCount: count,
                      speakerMap: count == 6 ? .init(center: 2, lfe: 3) : .fallback(channelCount: count),
                      sampleRate: 48_000, transport: transport, latencyMS: ms)
            }
            let items = [output(1, "Living Room AVR", 6, .hdmi, 37.2), output(2, "Ceiling pair", 2, .airPlay, 1_864),
                         output(3, "Studio headphones", 2, .usb, 9), output(4, "Kitchen", 2, .airPlay, 2_022)]
            let apps = ["Music", "TV"].enumerated().map { index, name in
                AudioProcessSummary(id: 0xfe00_0000 + UInt32(index), pid: -1, name: name,
                                    bundleID: "com.apple." + name, isRunningOutput: true)
            }
            let mic = InputDevice(id: 0xff00_1111, name: "Studio microphone", uid: "review.mic", channels: 2, rate: 48_000,
                                  speakerMap: .fallback(channelCount: 2))
            return Inventory(outputs: items, inputs: [mic], processes: apps, defaultID: items[0].id)
        }

        static func preparePanels(_ store: StudioStore) throws {
            let source = FieldSource(name: "Music", kind: .application("com.apple.Music"))
            let movie = FieldSource(name: "TV", kind: .application("com.apple.TV"))
            let devices = fixtureInventory.outputs
            var monitor = Destination(devices[0])
            monitor.settings.channelSends.sends = [.init(sourceChannel: 0, destinationChannel: 4,
                                                        gainDecibels: -16, highPassHz: 100)]
            let pair = Destination(devices[1])
            var field = Field(sources: [source,movie], outputs: [monitor,pair])
            field.connect(source.id, to: monitor.id)
            field.connect(movie.id, to: monitor.id, gainDB: -6)
            try store.write(.init(field: field))
        }

        func acousticExercise(_ command: String) async -> Bool {
            guard Self.testingPanels else { return false }
            guard let output = model.field.monitors.first, let source = model.field.sources.first,
                  let path = model.field.paths.first else { return false }
            let panels = menus.panels
            // The room fills the desk beside the rail, so the desk window sets its size.
            func desk(room size: CGSize) -> NSSize {
                NSSize(width: RoomSpan.window.width - RoomSpan.minimum.width + size.width,
                       height: RoomSpan.window.height - RoomSpan.minimum.height + size.height)
            }
            switch command {
            case "room-small": window.setContentSize(desk(room: RoomSpan.minimum))
            case "room-large": window.setContentSize(desk(room: .init(width: 1100, height: 726)))
            case "close-room": model.closeRoom()
            case "room-network-denied": panels.room.nearby.preview(denied: true)
            case "mic-away", "mic-return":
                var next = Self.fixtureInventory
                next.inputs = [InputDevice(id: 0xff00_1111, name: "Travel microphone", uid: "review.travel",
                                           channels: 1, rate: 48_000)]
                if command == "mic-return" {
                    var reversed = SpeakerChannelMap.unassigned(2)
                    reversed.left = 1
                    reversed.right = 0
                    next.inputs.append(.init(id: 0xff00_2318, name: "Studio microphone", uid: "review.mic",
                                             channels: 2, rate: 44_100, speakerMap: reversed))
                }
                model.useInventory(next)
                panels.room.refresh()
            case "receiver-changed":
                var next = Self.fixtureInventory
                let receiver = AudioDeviceSummary(id: 0xff00_10a0, uid: "review.wide", name: "AVR HDMI 2",
                                                  outputChannelCount: 8, speakerMap: .fallback(channelCount: 8),
                                                  sampleRate: 48_000, transport: .hdmi, latencyMS: 44)
                next.outputs[0] = receiver
                next.defaultID = receiver.id
                model.useInventory(next)
            case "room-try", "room-exit", "repair-preview", "repair-exit":
                let id = command.hasPrefix("repair") ? "RoomRepair" : "RoomSuggestion"
                guard model.roomOpen, let content = window.contentView, let view = find(id, in: content),
                      let event = mouse(.mouseMoved, view: view,
                                        point: .init(x: view.bounds.midX, y: view.bounds.midY), flags: []) else { return false }
                if !command.hasSuffix("exit") { view.mouseMoved(with: event) }
                else { view.mouseExited(with: event) }
            case "learn-speakers", "switch-speakers":
                let editor = panels.room
                guard let mic = editor.microphone else { return false }
                do {
                    let visit = try RoomScan.fixture(editor.room, input: mic, channel: editor.micChannel,
                                                     swapped: command == "switch-speakers")
                    try editor.acceptScan(visit, input: mic, channel: editor.micChannel, remember: editor.rememberPositions)
                } catch { return false }
            case "room-proof":
                // This fixture exercises only presentation. The live test
                // obtains a second set of physical driver samples in RoomCheck.
                let editor = panels.room
                var readings = [SpeakerAddress: SpeakerTiming]()
                for (index, speaker) in editor.room.speakers.enumerated() {
                    readings[speaker.address] = .init(basis: .microphone, arrivalMS: 1901 + (index == 1 ? 0.18 : 0),
                                                      levelDB: -54, confidence: 0.99)
                }
                do { try editor.acceptVerification(.init(readings: readings)) }
                catch { return false }
            case "room-drag", "room-escape", "room-preview", "room-outside":
                guard model.roomOpen, let content = window.contentView,
                      let left = find("Room left ", in: content), let right = find("Room right ", in: content) else { return false }
                let a = CGPoint(x: left.bounds.midX, y: left.bounds.midY)
                let b = command == "room-outside" ? CGPoint(x: -100, y: -10) :
                    left.convert(CGPoint(x: right.bounds.midX, y: right.bounds.midY), from: right)
                if command == "room-preview", let down = mouse(.leftMouseDown, view: left, point: a, flags: []),
                   let move = mouse(.leftMouseDragged, view: left, point: b, flags: []) {
                    left.window?.sendEvent(down)
                    left.window?.sendEvent(move)
                } else { await pull(left, from: a, to: b, cancel: command == "room-escape") }
            case "room-cancel": GripView.cancelActive()
            case "room-trim", "room-trim-cancel":
                guard model.roomOpen, let content = window.contentView,
                      let view = find("Number Trim", in: content) else { return false }
                let start = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
                await pull(view, from: start, to: CGPoint(x: start.x, y: start.y-25),
                           cancel: command == "room-trim-cancel")
            case "eq-input": panels.show(.equalizer(.channel(source, 1)))
            case "eq-source": panels.show(.equalizer(.source(source.id)))
            case "eq-path": panels.show(.equalizer(.path(path.id)))
            case "eq-output": panels.show(.equalizer(.output(output.id)))
            case "eq-channel": panels.show(.equalizer(.channel(output, output.map.center ?? 0)))
            case "eq-send":
                guard let send = output.settings.channelSends.sends.first else { return false }
                panels.show(.equalizer(.send(output.id, send.id)))
            case "eq-small": panels.eqWindow?.setContentSize(.init(width: 810, height: 527))
            case "eq-large": panels.eqWindow?.setContentSize(.init(width: 990, height: 650))
            case "close-eq": panels.eqWindow?.close()
            case "eq-drag", "eq-escape", "eq-q", "eq-probe":
                guard let panel = panels.eqWindow, let content = panel.contentView else { return false }
                let id = command == "eq-probe" ? "EQGraphHover" : "EqualizerGraph"
                guard let view = find(id, in: content) else { return false }
                let plot = EQPlot(size: view.bounds.size)
                let p = plot.center(Equalizer.flat.bands[4])
                let end = CGPoint(x: p.x + 40, y: p.y - 44)
                let flags: NSEvent.ModifierFlags = command == "eq-q" ? .option : []
                if command == "eq-probe" {
                    let event = self.mouse(.mouseMoved, view: view, point: end, flags: flags)
                    if let event { view.mouseMoved(with: event) }
                } else {
                    await pull(view, from: p, to: end, flags: flags, cancel: command == "eq-escape")
                }
            default: return false
            }
            return true
        }

        func find(_ name: String, in view: NSView) -> NSView? {
            if view.identifier?.rawValue == name { return view }
            for subview in view.subviews { if let part = find(name, in: subview) { return part } }
            return nil
        }

        func mouse(_ type: NSEvent.EventType, view: NSView, point: CGPoint,
                   flags: NSEvent.ModifierFlags) -> NSEvent? {
            guard let panel = view.window else { return nil }
            return NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: flags,
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }

        func pull(_ view: NSView, from: CGPoint, to: CGPoint, flags: NSEvent.ModifierFlags = [], cancel: Bool = false) async {
            guard let panel = view.window else { return }
            func emit(_ type: NSEvent.EventType, _ point: CGPoint) {
                if let event = mouse(type, view: view, point: point, flags: flags) {
                    panel.sendEvent(event)
                }
            }
            emit(.leftMouseDown, from)
            await pause(40)
            for i in 1...18 {
                let t = Double(i) / 18
                emit(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x)*t, y: from.y + (to.y - from.y)*t))
                await pause(17)
            }
            if cancel { GripView.cancelActive() }
            emit(.leftMouseUp, to)
        }
    }
#endif
