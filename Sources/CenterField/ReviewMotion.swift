#if STUDIO_QA
    import AppKit
    import CenterFieldCore

    /// What the review build records about motion in the running app. The
    /// numbers come from the frames the app drew, not from a model of them.
    @MainActor enum MotionLog {
        /// Hold the room this far open, so one frame of the way there can be captured.
        static var roomPin: CGFloat?
        /// Arrive without travelling, as Reduce Motion would.
        static var reduced = false
        /// Every frame the desk laid out: when, how far open the room was, and
        /// the widest gap between a room cable's end and the socket it belongs to.
        private(set) static var room = [(time: TimeInterval, progress: CGFloat, apart: CGFloat)]()
        /// Hold a level editor this far out of its pill, for the same reason.
        static var unfoldPin: CGFloat?
        /// Every step a level editor drew on its way out of its pill.
        private(set) static var unfold = [(time: TimeInterval, progress: CGFloat)]()
        static var frames = 0, haptics = 0, seats = 0, locks = 0
        /// How long the last settle took to stop, and to get every plug home.
        static var settleMS = -1.0, seatMS = -1.0

        static func note(room progress: CGFloat, layout: DeskLayout) {
            var apart: CGFloat = 0
            for path in layout.field.paths where layout.room?.paths.contains(path.id) == true {
                guard let cable = layout.cables[path.id], let from = layout.sourcePoints[path.from],
                      let to = layout.outputPoints[path.to] else { continue }
                apart = max(apart, hypot(cable.start.x - from.x, cable.start.y - from.y),
                            hypot(cable.end.x - to.x, cable.end.y - to.y))
            }
            room.append((ProcessInfo.processInfo.systemUptime, progress, apart))
            if room.count > 2400 { room.removeFirst(room.count - 2400) }
        }

        /// Record one drawn step of a level editor, or where it stood when it was told to move.
        static func note(unfold progress: CGFloat, start: Bool = false) {
            if start || unfold.last?.progress != progress { unfold.append((ProcessInfo.processInfo.systemUptime, progress)) }
            if unfold.count > 600 { unfold.removeFirst(unfold.count - 600) }
        }

        /// The last time a level pill opened into its editor, or an editor
        /// folded back: the steps it drew between the two, and how long it
        /// took to cover 95% of the way.
        static func unfolded(opening: Bool) -> [String: Any] {
            func covered(_ p: CGFloat) -> CGFloat { opening ? p : 1 - p }
            guard let start = unfold.lastIndex(where: { covered($0.progress) <= 1e-6 }), start + 1 < unfold.count else { return [:] }
            let run = Array(unfold[start...])
            let reached = run.first { covered($0.progress) >= 0.95 }
            return [
                "frames": run.filter { covered($0.progress) > 1e-4 && covered($0.progress) < 0.9999 }.count,
                "ms95": reached.map { ($0.time - run[0].time) * 1000 } ?? -1,
                "first": Double(covered(run[0].progress)), "last": Double(covered(run[run.count - 1].progress)),
                "peak": Double(run.map { covered($0.progress) }.max() ?? 0)
            ]
        }

        static func reset(_ model: CenterFieldViewModel) {
            room.removeAll()
            unfold.removeAll()
            frames = model.cables.frames
            haptics = Haptic.fired
            seats = model.cables.seats
            locks = model.roomOpen ? model.room.locks : 0
            settleMS = -1
        }

        /// The last time the room opened or closed: how long the stage took
        /// to cover 95% of the way, and what it did on the way there.
        static var morph: [String: Any] {
            guard let last = room.last else { return [:] }
            let opening = last.progress > 0.5
            let rest: CGFloat = opening ? 0 : 1
            guard let start = room.lastIndex(where: { abs($0.progress - rest) < 1e-6 }), start + 1 < room.count else { return [:] }
            let run = Array(room[start...])
            func covered(_ p: CGFloat) -> CGFloat { opening ? p : 1 - p }
            let reached = run.first { covered($0.progress) >= 0.95 }
            let moving = run.filter { covered($0.progress) > 1e-4 && covered($0.progress) < 0.9999 }
            return [
                "opening": opening,
                "ms95": reached.map { ($0.time - run[0].time) * 1000 } ?? -1,
                "frames": moving.count,
                "peak": Double(run.map { covered($0.progress) }.max() ?? 0),
                "apart": Double(run.map(\.apart).max() ?? 0),
                "curve": run.prefix(40).map { [($0.time - run[0].time) * 1000, Double($0.progress)] }
            ]
        }
    }

    extension ReviewRun {
        func motionExercise(_ command: String) async -> Bool {
            let stage = model.cables
            if command.hasPrefix("motion-step-"), let ms = Double(command.dropFirst(12)) {
                guard stage.manual != nil else { return false }
                stage.advance(ms / 1000)
                if model.roomOpen { model.room.settle(at: stage.now) }
                return true
            }
            if command.hasPrefix("room-pin-"), let percent = Double(command.dropFirst(9)) {
                MotionLog.roomPin = CGFloat(percent / 100)
                model.objectWillChange.send()
                return true
            }
            if command.hasPrefix("unfold-pin-"), let percent = Double(command.dropFirst(11)) {
                MotionLog.unfoldPin = CGFloat(percent / 100)
                model.objectWillChange.send()
                return true
            }
            switch command {
            case "motion-reset": MotionLog.reset(model)
            case "motion-freeze": stage.manual = stage.now
            case "motion-thaw": stage.manual = nil
            case "motion-settle":
                // Step a frozen clock until no cable would draw a different frame.
                guard stage.manual != nil else { return false }
                var elapsed = 0.0
                MotionLog.seatMS = -1
                func home() -> Bool {
                    stage.strands.values.allSatisfy { $0.phase == .seated || $0.phase == .hanging } && stage.loose.isEmpty
                }
                if home() { MotionLog.seatMS = 0 }
                while stage.wantsFrames, elapsed < 4 {
                    stage.advance(1.0 / 120)
                    elapsed += 1.0 / 120
                    if MotionLog.seatMS < 0, home() { MotionLog.seatMS = elapsed * 1000 }
                }
                MotionLog.settleMS = elapsed * 1000
            case "motion-reduced-on", "motion-reduced-off":
                MotionLog.reduced = command.hasSuffix("on")
                model.objectWillChange.send()
            case "room-unpin":
                MotionLog.roomPin = nil
                model.objectWillChange.send()
            case "unfold-unpin":
                MotionLog.unfoldPin = nil
                model.objectWillChange.send()
            case "replay": model.room.beginReplay()
            case "replay-measured": model.room.play(.measured)
            case "replay-synced": model.room.play(.synced)
            case "replay-end": model.room.endReplay()
            case "receiver-back":
                guard Self.testingPanels else { return false }
                model.useInventory(Self.fixtureInventory)
            default: return false
            }
            return true
        }

        var motionReport: [String: Any] {
            let stage = model.cables
            let time = stage.now
            var cables = [[String: Any]]()
            for path in model.field.paths {
                guard let strand = stage.strands[path.id] else { continue }
                cables.append([
                    "phase": String(describing: strand.phase), "resting": strand.resting,
                    "dx": Double(strand.tip.x - strand.socket.x), "dy": Double(strand.tip.y - strand.socket.y),
                    "transitMS": strand.transit * 1000, "reach": strand.reach(at: time),
                    "landsInMS": strand.landing.map { ($0 - time) * 1000 } ?? -1,
                    "level": stage.level(path.id),
                    "delayMS": (model.field.output(path.to).map { model.inventory.outputDelay($0, in: model.field) } ?? 0) * 1000
                ])
            }
            let costs = stage.costs.sorted()
            var report: [String: Any] = [
                "roomOpen": model.roomOpen, "windowCount": NSApp.windows.filter(\.isVisible).count,
                "frameWidth": Double(window.frame.width), "frameHeight": Double(window.frame.height),
                "cableFrames": stage.frames - MotionLog.frames, "cableActive": stage.active, "cableLag": stage.lagging,
                "wantsFrames": stage.wantsFrames, "frozen": stage.manual != nil,
                "seats": stage.seats - MotionLog.seats, "haptics": Haptic.fired - MotionLog.haptics,
                "carrying": stage.carried != nil, "loose": stage.loose.count, "cables": cables,
                "settleMS": MotionLog.settleMS, "seatMS": MotionLog.seatMS, "reduced": MotionLog.reduced, "roomMorph": MotionLog.morph,
                "unfold": MotionLog.unfolded(opening: true), "fold": MotionLog.unfolded(opening: false),
                "aim": String(describing: model.pointer.patch?.aim),
                "drawMedianMS": costs.isEmpty ? -1 : costs[costs.count / 2] * 1000,
                "drawWorstMS": (costs.last ?? -0.001) * 1000
            ]
            if model.roomOpen {
                let editor = model.room
                report["roomDirty"] = editor.dirty
                report["replaying"] = editor.replay != nil
                report["replayTake"] = editor.take.rawValue
                report["replayPlaying"] = editor.playing
                report["replayLocked"] = editor.locked
                report["replayLocks"] = editor.locks - MotionLog.locks
                if let replay = editor.replay {
                    report["replaySlow"] = replay.slow
                    report["replaySpread"] = replay.spreadMS(editor.take)
                    report["replayVoices"] = replay.voices.count
                    if let run = editor.run {
                        report["replayLanded"] = replay.voices.filter { run.landed($0, at: time) }.count
                        report["replayInFlight"] = replay.voices.filter { (run.travel($0, at: time) ?? 1) < 1 }.count
                        report["replayToLastMS"] = (run.lastLanding - time) * 1000
                        report["replayLandsMS"] = replay.voices.map { (run.lands($0) - run.origin) * 1000 }
                        report["replayDueMS"] = replay.voices.map { replay.offset($0, editor.take) * 1000 }
                    }
                }
            }
            return report
        }
    }
#endif
