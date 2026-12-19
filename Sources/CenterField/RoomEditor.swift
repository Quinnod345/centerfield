import AppKit
import AVFoundation
import CenterFieldCore
import SwiftUI

enum RoomPage: CaseIterable, DeskTab {
    case layout, timing, measure
    var title: String {
        switch self { case .layout: "Layout"; case .timing: "Timing"; case .measure: "Measure" }
    }
    var symbol: String {
        switch self { case .layout: "hifispeaker.2"; case .timing: "waveform.path"; case .measure: "mic" }
    }
}

private enum RoomPass: Sendable {
    case correction(RoomScan), check(RoomVerification)
}

@MainActor final class RoomEditor: ObservableObject {
    let model: CenterFieldViewModel
    let nearby = AirPlaySearch()
    @Published private(set) var draft: RoomDraft { didSet { model.stage(draft.room) } }
    private(set) var suggested: RoomDraft?
    @Published private(set) var previewing = false
    @Published var rememberPositions = false
    var preview: RoomDraft? { previewing ? suggested : nil }
    @Published var page: RoomPage = .layout { didSet { if page != oldValue { endReplay() } } }
    @Published private(set) var seat = RoomSeat(role: .left)
    @Published var hover: RoomSeat?
    @Published var hoverDevice: UUID?
    @Published var note: String?
    @Published var warning: String?
    @Published private(set) var measurementInput: RoomMicrophone?
    private var chosenMic: RoomMicrophone?
    var microphone: InputDevice? { measurementInput?.input }
    var micChannel: Int { measurementInput?.channel ?? 0 }
    var savedMic: RoomMicrophone? { room.speakerReference?.originalMicrophone(in: model.inventory) }
    @Published private var latestCheck: RoomVerification?
    var verification: RoomVerification? { scrubOrigin == nil ? latestCheck : nil }
    @Published private(set) var checking = false
    private var verifiedDevices: [AudioDeviceSummary] = []
    @Published private(set) var progress: Double = 0
    @Published private(set) var sounding: RoomSpeaker?
    /// True while a faint speaker is swept again, louder.
    @Published private(set) var listeningAgain = false
    /// Seconds of sweeping left in the pass that is playing.
    @Published private(set) var secondsLeft: Double = 0
    @Published private(set) var cancelling = false
    @Published private(set) var connecting: String?
    private var measurement: Task<Void, Never>?
    private var connection: Task<Void, Never>?
    @Published private var scrubOrigin: RoomDraft?
    private var undoStack = [RoomDraft]()
    private var redoStack = [RoomDraft]()
    private var lastEdit: (key: String, time: Date)?
    private(set) var visible = false
    /// The arrivals being played back, while the replay has the stage.
    @Published private(set) var replay: RoomReplay?
    @Published private(set) var take = RoomReplay.Take.measured
    /// One playing of a take. Nil while the speakers are still starting.
    @Published private(set) var run: ReplayRun?
    @Published private(set) var playing = false
    /// The room has drawn its lock for this run.
    @Published private(set) var locked = false
    /// Locks drawn so far. Each one ticked the trackpad once.
    private(set) var locks = 0
    /// Whether the last take went out through the speakers as well.
    private(set) var audible = false
    private var following: RoomReplay.Take?
    private var pacing: Task<Void, Never>?
    private var ticking: Task<Void, Never>?

    init(_ model: CenterFieldViewModel) {
        self.model = model
        draft = RoomDraft(document: model.document, inventory: model.inventory)
    }

    var room: ListeningRoom { draft.room }
    var speaker: RoomSpeaker? { draft.speaker(seat) }
    var current: Bool { draft.isCurrent(model.field) }
    var canUndo: Bool { scrubOrigin == nil && !model.measuring && (!undoStack.isEmpty || model.canUndo) }
    var canRedo: Bool { scrubOrigin == nil && !model.measuring && (!redoStack.isEmpty || (undoStack.isEmpty && model.canRedo)) }
    var dirty: Bool { !undoStack.isEmpty || (scrubOrigin != nil && scrubOrigin != draft) }
    var canMeasure: Bool {
        !model.measuring && !model.isChangingRoute && !model.isRouteActive &&
            current && !room.speakers.isEmpty && draft.recheck == nil
    }

    func open() {
        visible = true
        // A room someone was still working on is exactly where they left it.
        guard !dirty else { model.stage(draft.room); refresh(); return }
        page = .layout
        chosenMic = nil
        reload()
    }

    func close() {
        visible = false
        endReplay()
        nearby.stop()
        previewing = false
        latestCheck = nil
        model.stopChannelTest()
        cancel()
        connection?.cancel()
        hover = nil
        hoverDevice = nil
    }

    func reload(keepingSeat: Bool = false) {
        guard !model.measuring else { return }
        model.stopChannelTest()
        let preferred = model.selectedPath?.from ?? model.selection?.id
        let next = RoomDraft(document: model.document, inventory: model.inventory, preferred: preferred)
        endReplay()
        scrubOrigin = nil
        latestCheck = nil
        undoStack.removeAll()
        redoStack.removeAll()
        lastEdit = nil
        draft = next
        rememberPositions = false
        previewing = false
        suggested = next.alternative()
        resetHint()
        refreshMic()
        if !keepingSeat || !draft.seats.contains(seat) {
            seat = next.seats.first(where: { $0.role == .center }) ?? next.seats.first ?? .init(role: .left)
        }
    }

    func refresh() {
        guard visible else { return }
        if !current && !dirty && !model.measuring { reload(keepingSeat: true) }
        draft.includeNewDevices(model.inventory, document: model.document)
        if previewing && !canSuggest && !canRepair { previewing = false }
        if verification != nil, verifiedDevices != currentDevices { latestCheck = nil; resetHint() }
        refreshMic()
    }

    var canSuggest: Bool {
        draft.recheck == nil && suggested != nil && current && page == .layout && !model.measuring && model.testingSpeaker == nil &&
            draft.included.allSatisfy { draft.issue($0, inventory: model.inventory) == nil }
    }

    var canRepair: Bool {
        guard let pending = draft.recheck else { return false }
        return current && !model.measuring && suggested != nil && currentDevices == pending.devices &&
            microphone == pending.microphone && micChannel == pending.channel
    }

    func decideRepair(_ accept: Bool) {
        guard let pending = draft.recheck, !accept || canRepair else { return }
        previewing = false
        edit { state in
            if accept { try state.acceptMoves() }
            else { state.recheck = nil }
        }
        if let move = pending.repair.moves.first, let item = draft.assigned(accept ? move.to : move.from) {
            select(draft.position(item))
        }
        note = accept ? "Matched positions in the draft. Test the new order before applying." :
            "Kept your positions and the fresh timing readings."
    }

    func showSuggestion(_ on: Bool) {
        guard on != previewing, !on || canSuggest || canRepair else { return }
        previewing = on
    }

    func useSuggestion() {
        guard canSuggest, let layout = suggested?.room.layout else { return }
        previewing = false
        edit { $0.suggest(layout, retaining: $0.room) }
    }

    private var currentDevices: [AudioDeviceSummary] {
        draft.included.filter { room.outputIDs.contains($0.id) }.compactMap(model.inventory.device)
    }

    func acceptVerification(_ check: RoomVerification) throws {
        guard current, Set(check.readings.keys) == Set(room.speakers.map(\.address)),
              currentDevices.count == room.outputIDs.count else {
            throw FieldError("The room changed. Check these speakers again.")
        }
        verifiedDevices = currentDevices
        latestCheck = check
        page = .timing
        if let spread = check.spreadMS {
            note = String(format: "Measured %.2f ms apart at your seat. %@", spread,
                          spread <= 1 ? "Timing checked." : "Measure again to update the delays.")
        }
    }

    func displayTiming(_ address: SpeakerAddress) -> SpeakerTiming {
        let correction = draft.timing(address)
        return verification?.observed(address, with: correction) ?? correction
    }

    func chooseMic(_ input: InputDevice, channel: Int? = nil) {
        guard !model.measuring, model.inventory.measurementInputs.contains(input) else { return }
        let preferred = savedMic.flatMap { $0.input.uid == input.uid ? $0.channel : nil }
        guard let selection = RoomMicrophone(input, channel: channel ?? preferred ?? 0) else { return }
        chosenMic = selection
        refreshMic()
        resetHint()
    }

    private func refreshMic() {
        let next: RoomMicrophone?
        if let chosenMic {
            next = chosenMic.resolved(in: model.inventory)
        } else if room.speakerReference != nil {
            next = savedMic
        } else if let live = measurementInput?.resolved(in: model.inventory) {
            next = live
        } else {
            let inputs = model.inventory.measurementInputs
            let input = inputs.first { $0.name.localizedCaseInsensitiveContains("mic") } ?? inputs.first
            next = input.flatMap { RoomMicrophone($0, channel: 0) }
        }
        guard measurementInput != next else { return }
        measurementInput = next
        latestCheck = nil
        resetHint()
    }

    func resetHint() { note = nil; warning = nil }

    func select(_ item: RoomSeat) {
        guard draft.seats.contains(item), !model.measuring else { return }
        if seat != item { model.stopChannelTest() }
        seat = item
        lastEdit = nil
        resetHint()
    }

    private func restore(_ state: RoomDraft) {
        // A replay shows the timing it started with, so a change ends it.
        if state != draft { endReplay() }
        resetHint()
        model.stopChannelTest()
        if scrubOrigin == nil { latestCheck = nil }
        let referenceChanged = state.room.speakerReference != room.speakerReference
        draft = state
        if referenceChanged { refreshMic() }
        previewing = false
        if scrubOrigin == nil { suggested = state.alternative() }
        if state.recheck != nil { page = .layout }
        hover = nil
        hoverDevice = nil
        if !draft.seats.contains(seat) { seat = draft.seats.first ?? .init(role: .left) }
    }

    // The reading, its provenance and redo history all belong to the gesture.
    // A slow drag can pause for seconds while the user listens or checks a value.
    func beginScrub() {
        guard !model.measuring, scrubOrigin == nil else { return }
        lastEdit = nil
        scrubOrigin = draft
    }

    func endScrub(cancelled: Bool) {
        guard let before = scrubOrigin else { return }
        if cancelled {
            restore(before)
        } else if before != draft {
            latestCheck = nil
            record(before)
        }
        scrubOrigin = nil
    }

    private func record(_ before: RoomDraft) {
        undoStack.append(before)
        if undoStack.count > 64 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func edit(_ key: String? = nil, _ change: (inout RoomDraft) throws -> Void) {
        guard !model.measuring else { return }
        var next = draft
        do { try change(&next) } catch { warning = error.localizedDescription; return }
        guard next != draft else { return }
        if scrubOrigin != nil { restore(next); return }
        let merge = key != nil && key == lastEdit?.key && Date().timeIntervalSince(lastEdit?.time ?? .distantPast) < 0.6
        if !merge {
            record(draft)
        } else if next == undoStack.last {
            undoStack.removeLast()
            lastEdit = nil
            restore(next)
            return
        }
        lastEdit = key.flatMap { undoStack.isEmpty ? nil : ($0, Date()) }
        redoStack.removeAll()
        restore(next)
    }

    func undo() {
        guard canUndo else { return }
        lastEdit = nil
        if let previous = undoStack.popLast() {
            redoStack.append(draft)
            restore(previous)
        } else { model.undo(); reload(keepingSeat: true) }
    }

    func redo() {
        guard canRedo else { return }
        lastEdit = nil
        if let following = redoStack.popLast() {
            undoStack.append(draft)
            restore(following)
        } else { model.redo(); reload(keepingSeat: true) }
    }

    func apply() {
        guard scrubOrigin == nil, !model.measuring, !model.isChangingRoute else { return }
        do {
            let field = try draft.candidate(model.field, inventory: model.inventory)
            model.stopChannelTest()
            model.change { $0 = field }
            guard model.field == field else { throw FieldError("The desk changed. Reload this room.") }
            let count = room.speakers.count
            let proof = verification
            reload(keepingSeat: true)
            if let proof, verifiedDevices == currentDevices { try? acceptVerification(proof) }
            note = "Room applied to \(count) \(count == 1 ? "speaker" : "speakers")."
        } catch { warning = error.localizedDescription }
    }

    func remove() {
        guard !model.measuring else { return }
        model.stopChannelTest()
        model.change { $0.removeRoom() }
        reload()
        note = "Original connections restored. Output EQ and timing kept."
    }

    func swap(_ from: RoomSeat, _ to: RoomSeat) {
        guard draft.canMove(from, to: to) else { return }
        edit { $0.move(from, to: to) }
        select(to)
    }

    func audition() {
        guard let speaker, let out = draft.output(speaker.output) else { return }
        resetHint()
        do { try model.audition(out, channel: speaker.channel) }
        catch { warning = error.localizedDescription }
    }

    func resetTiming() {
        edit { state in
            for item in state.room.speakers { state.setTiming(.init(), at: item.address) }
        }
    }

    func adjust(_ address: SpeakerAddress, _ key: WritableKeyPath<SpeakerTiming, Double>, value: Double) {
        edit("\(address).\(key)") { state in
            var timing = state.timing(address)
            guard timing[keyPath: key] != value else { return }
            timing.basis = .manual
            timing[keyPath: key] = value
            state.setTiming(timing, at: address)
        }
    }

    func estimate() {
        resetHint()
        do {
            let field = try draft.candidate(model.field, inventory: model.inventory)
            let plan = try TimingPlan.estimated(for: room, in: field, inventory: model.inventory)
            edit { try $0.accept(plan) }
            page = .timing
            note = "Estimated from device delays. Measure at your seat for acoustic timing."
        } catch { warning = error.localizedDescription }
    }

    func connect(_ receiver: AirPlayReceiver) {
        guard !model.measuring, connecting == nil, !model.isReview else { return }
        resetHint()
        connecting = receiver.id
        connection = Task {
            defer { connecting = nil }
            do {
                try await model.connectReceiver(receiver)
                try Task.checkCancellation()
                refresh()
                note = "Choose \(receiver.name) to include it in the room."
            } catch is CancellationError {} catch { warning = error.localizedDescription }
        }
    }

    func cancel() {
        guard measurement != nil else { return }
        cancelling = true
        measurement?.cancel()
    }

    // MARK: Replay

    /// The arrivals a replay would play, when every speaker has one.
    var replayable: RoomReplay? {
        guard draft.recheck == nil else { return nil }
        return RoomReplay(draft.seats.compactMap(draft.speaker).map { ($0.address, displayTiming($0.address)) })
    }

    /// Take the stage: what the microphone heard, then the same room with its delays.
    func beginReplay() {
        guard !model.measuring, scrubOrigin == nil, let next = replayable else { return }
        model.stopChannelTest()
        showSuggestion(false)
        page = .timing
        replay = next
        play(.measured, then: next.voices.contains { $0.delayMS != 0 } ? .synced : nil)
    }

    func play(_ next: RoomReplay.Take, then after: RoomReplay.Take? = nil) {
        guard let replay else { return }
        halt()
        take = next
        following = after
        playing = true
        let clock = model.cables
        let field = try? draft.candidate(model.field, inventory: model.inventory)
        // The ticks use the real speakers, so they wait for a desk that is not playing.
        guard let field, !model.isReview, clock.manual == nil, !model.isRouteActive, !model.isChangingRoute else {
            audible = false
            start(ReplayRun(replay, take: next, origin: clock.now + RoomReplay.lead + 0.05))
            return
        }
        audible = true
        let inventory = model.inventory
        let began: @Sendable (TimeInterval) -> Void = { [weak self] ran in
            let origin = RoomTicks.origin(ran: ran, replay: replay, take: next, in: field, inventory: inventory)
            Task { @MainActor in
                guard let self, self.replay == replay, self.take == next, self.run == nil, self.playing else { return }
                self.start(ReplayRun(replay, take: next, origin: origin))
            }
        }
        ticking = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try RoomTicks.play(in: field, replay: replay, take: next, ran: began)
            }
            do {
                try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            } catch is CancellationError {} catch {
                guard let self, !Task.isCancelled, self.replay == replay else { return }
                // The picture is still true without the speakers.
                self.audible = false
                self.warning = error.localizedDescription
                if self.run == nil { self.start(ReplayRun(replay, take: next, origin: clock.now + RoomReplay.lead + 0.05)) }
            }
        }
    }

    private func start(_ next: ReplayRun) {
        run = next
        locked = false
        pacing?.cancel()
        let clock = model.cables
        guard clock.manual == nil else { return }
        pacing = Task { [weak self] in
            for moment in [next.lastLanding, next.ends] {
                try? await Task.sleep(for: .seconds(max(0, moment - clock.now)))
                guard !Task.isCancelled, let self else { return }
                self.settle(at: max(moment, clock.now))
            }
        }
    }

    /// Move the replay on to whatever `time` has reached. The clock calls
    /// this at each landing, and so does a review that steps time by hand.
    func settle(at time: TimeInterval) {
        guard let run, playing else { return }
        if run.locks, !locked, time >= run.lastLanding {
            // The lock is drawn from this same moment, so the tick has something to go with.
            locked = true
            locks += 1
            Haptic.lock()
            // The lock is a picture and a tick in the trackpad. A screen reader needs to be told.
            AccessibilityNotification.Announcement("In sync").post()
        }
        guard time >= run.ends else { return }
        if let next = following { play(next) } else { playing = false; pacing = nil }
    }

    private func halt() {
        pacing?.cancel()
        pacing = nil
        ticking?.cancel()
        ticking = nil
        run = nil
        locked = false
        playing = false
        following = nil
    }

    func endReplay() {
        guard replay != nil else { return }
        halt()
        replay = nil
        take = .measured
    }

    func measure() { startMeasurement(check: false) }
    func checkSync() { startMeasurement(check: true) }

    func acceptScan(_ scan: RoomScan, input: InputDevice, channel: Int, remember: Bool) throws {
        guard current, input == microphone, channel == micChannel, draft.recheck == nil else {
            throw FieldError("The measurement setup changed. Measure this room again.")
        }
        var next = draft
        try next.accept(scan.timing)
        var result = "Measured \(scan.timing.corrections.count) speakers. Review the corrections or check sync before applying."
        if let reference = room.speakerReference {
            switch reference.compare(room: room, scan: scan) {
            case .matched: result = "Matched \(reference.count) speaker positions. Review timing before applying."
            case .otherMicrophone: result = "Timing measured. Use the original microphone and channel to compare positions."
            case .uncertain, .changedLayout:
                result = "Timing measured. Couldn’t confirm the speaker order. Check positions with Test."
            case .moved(let repair):
                next.recheck = .init(repair: repair, devices: currentDevices, microphone: input, channel: channel)
                result = "Possible channel change. Compare the suggested positions before applying."
            }
        } else if remember {
            if let reference = SpeakerReference(room: room, scan: scan) {
                next.room.useReference(reference)
                result = "Apply room to remember \(reference.count) positions. Repeat from this seat to check for swaps."
            } else {
                result = "Timing measured. The reflections were too similar to remember these speakers."
            }
        }
        rememberPositions = false
        edit { $0 = next }
        page = draft.recheck == nil ? .timing : .layout
        note = result
    }

    private func startMeasurement(check: Bool) {
        guard canMeasure, let mic = microphone, model.inventory.inputs.contains(mic),
              (0..<mic.channels).contains(micChannel) else { return }
        guard !model.isReview else {
            #if STUDIO_QA
                presentReviewPass(check: check)
            #endif
            return
        }
        resetHint()
        let field: Field
        do { field = try draft.candidate(model.field, inventory: model.inventory) }
        catch { warning = error.localizedDescription; return }

        let channel = micChannel
        let remember = rememberPositions && room.speakerReference == nil && SpeakerReference.canLearn(room)
        let snapshot = room
        let devices = currentDevices
        checking = check
        latestCheck = nil
        model.stopChannelTest()
        progress = 0
        cancelling = false
        model.measuring = true
        model.cancelMeasurement = { [weak self] in self?.cancel() }
        measurement = Task { [self] in
            defer {
                model.measuring = false
                checking = false
                model.cancelMeasurement = nil
                sounding = nil
                listeningAgain = false
                secondsLeft = 0
                measurement = nil
                cancelling = false
            }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw FieldError("Allow Microphone access for CenterField in Privacy & Security, then try again.")
                }
                try Task.checkCancellation()
                let onProgress: @Sendable (MeasurementProgress) -> Void = { [weak self] report in
                    Task { @MainActor in
                        guard let self, self.model.measuring, !self.cancelling else { return }
                        self.sounding = report.speaker
                        self.progress = report.completed
                        self.listeningAgain = report.again
                        self.secondsLeft = report.secondsLeft
                    }
                }
                let worker = Task.detached(priority: .userInitiated) { () throws -> RoomPass in
                    if check {
                        return .check(try RoomMeasurement.verify(in: field, input: mic, channel: channel, progress: onProgress))
                    }
                    return .correction(try RoomMeasurement.scan(in: field, input: mic, channel: channel, progress: onProgress))
                }
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard current, snapshot == room, visible, devices == currentDevices, microphone == mic, micChannel == channel else {
                    throw FieldError("The desk changed. Check the layout and measure again.")
                }
                _ = try draft.candidate(model.field, inventory: model.inventory)
                model.measuring = false
                switch result {
                case .check(let proof):
                    try acceptVerification(proof)
                case .correction(let scan):
                    try acceptScan(scan, input: mic, channel: channel, remember: remember)
                }
                // Show what the microphone just heard, then the room in step.
                if draft.recheck == nil { beginReplay() }
            } catch is CancellationError {
                note = "Measurement cancelled. Existing timing kept."
            } catch { warning = error.localizedDescription }
        }
    }

    #if STUDIO_QA
        // Hold the isolated review window midway through a pass. No permission
        // prompt, audio driver or synthetic measurement enters the saved mix.
        private func presentReviewPass(check: Bool) {
            guard ReviewRun.testingPanels else { return }
            checking = check
            sounding = room.speakers[room.speakers.count / 2]
            progress = 0.5
            secondsLeft = (RoomMeasurement.duration(of: room, outputs: draft.included, inventory: model.inventory,
                                                    corrected: check) ?? 0) * 0.5
            model.measuring = true
            measurement = Task {
                try? await Task.sleep(for: .seconds(30))
                model.measuring = false
                checking = false
                sounding = nil
                secondsLeft = 0
                measurement = nil
                cancelling = false
            }
        }
    #endif
}
