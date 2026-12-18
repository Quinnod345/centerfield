import AppKit
import AVFoundation
import CenterFieldCore
import CoreAudio
import Foundation
import SwiftUI

enum Selection: Equatable, Hashable {
    case source(UUID), path(UUID), output(UUID)
    var id: UUID {
        switch self { case .source(let id), .path(let id), .output(let id): id }
    }

    var point: ListenPoint {
        switch self { case .source(let id): .source(id); case .path(let id): .path(id); case .output(let id): .output(id) }
    }
}

enum Editor: Identifiable, Equatable {
    case source, destination, input(UUID?), rename(UUID), scenes, output(UUID), listen
    var id: String { String(describing: self) }
}

@MainActor final class MeterBank: ObservableObject {
    @Published private(set) var values = Levels()
    private(set) var raw = Levels()
    private(set) var history: [[UUID: Float]] = []
    func consume(_ next: Levels) {
        raw = next
        history.insert(next.peaks, at: 0)
        if history.count > 16 { history.removeLast() }
        var shown = next
        for (id, peak) in next.peaks {
            let held = (values.peaks[id] ?? 0) * 0.82
            shown.peaks[id] = max(peak, held > 0.0001 ? held : 0)
        }
        if let scope = next.spectrum, let previous = values.spectrum, scope.count == previous.count {
            shown.spectrum = zip(scope, previous).map { max($0, $1 - 3.5) }
        }
        values = shown
    }

    func clear() { history.removeAll(); values = Levels(); raw = Levels() }
}

@MainActor
final class CenterFieldViewModel: ObservableObject {
    @Published private(set) var document: StudioDocument
    @Published private(set) var inventory: Inventory
    @Published var selection: Selection?
    @Published var editor: Editor? {
        didSet {
            if oldValue != editor { outputPage = .mix; expandedFilter = nil; pointer.clear() }
            if case .input = editor {} else { draftSource = nil }
        }
    }
    @Published var outputPage: OutputPage = .mix {
        didSet { if oldValue != outputPage { expandedFilter = nil } }
    }
    @Published var expandedFilter: FilterTarget?
    @Published var equalizerTarget: EQTarget?
    @Published var measuring = false
    @Published var copiedEQ: Equalizer?
    var cancelMeasurement: (() -> Void)?
    var lastCutoff: [FilterTarget: Float] = [:]
    private var lastGesture: UUID?
    private struct PointerEdit {
        let id = UUID()
        let document: StudioDocument
        let undo: [StudioDocument]
        let redo: [StudioDocument]
        let lastCutoff: [FilterTarget: Float]
    }
    private var pointerEdit: PointerEdit?
    @Published var preferredMix: [UUID: OutputMixChoice] = [:]
    var present: (StudioPanel) -> Void = { _ in }
    @Published var status = ""
    @Published private(set) var activeRoute: UUID? {
        didSet { if activeRoute != oldValue { playbackChanged?() } }
    }
    var playbackChanged: (() -> Void)?
    @Published private(set) var isChangingRoute = false
    @Published private(set) var listening: ListenPoint?
    @Published private(set) var testingSpeaker: SpeakerAddress?
    var testingChannel: Int? {
        guard testingSpeaker?.output == selectedOutput?.id else { return nil }
        return testingSpeaker?.channel
    }
    @Published private(set) var saveError: String?
    @Published private(set) var title = "Current mix"
    @Published private(set) var dirty = false
    @Published var pendingSource: UUID?
    private(set) var draftSource: FieldSource?
    @Published var message: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var preferences: DeskPreferences {
        didSet {
            guard preferences != oldValue else { return }
            preferences.save(in: defaults)
            if oldValue.showStatusItem != preferences.showStatusItem { statusVisibilityChanged?() }
        }
    }
    private let defaults: UserDefaults?
    private var stopAfterStart = false
    var statusVisibilityChanged: (() -> Void)?
    let pointer = DeskPointer()
    let meters = MeterBank()
    let cables = CableStage()
    /// The listening room opens inside the desk, in the same window.
    @Published private(set) var roomOpen = false
    private(set) lazy var room = RoomEditor(self)
    /// Lets the window make space for the room and give it back afterwards.
    var roomChanged: ((Bool) -> Void)?
    let store: StudioStore
    let isReview: Bool
    private let rack = AudioRack()
    private var fallbackMix = CenterMixSettings(centerBassGuardHz: 120)
    private var readOnly = false
    private var undoStack = [StudioDocument]()
    private var redoStack = [StudioDocument]()
    private var lastKey: String?
    private var lastChange = Date.distantPast
    private var lastSaved: StudioDocument?
    private var saveTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var deviceTask: Task<Void, Never>?
    private var deviceEvent: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var calibrator: SpeakerCalibrator?
    private var testTimeoutTask: Task<Void, Never>?
    private var didShutDown = false

    init(store legacyStore: ConfigurationStore? = nil, observeLifecycle: Bool = true,
         devices: Inventory? = nil, review: Bool = false, preferenceStore: UserDefaults? = nil) {
        isReview = review
        let defaults = preferenceStore ?? (legacyStore == nil && !review ? .standard : nil)
        self.defaults = defaults
        preferences = .read(from: defaults)
        let old = legacyStore ?? ConfigurationStore()
        let config = old.load()
        let lookup = devices ?? (observeLifecycle ? try? Inventory.read() : nil) ?? Inventory()
        inventory = lookup
        let disk = StudioStore(beside: old)
        store = disk
        var imported = StudioDocument(importing: config, devices: lookup.outputs,
                                      defaultID: lookup.defaultID, processes: lookup.processes)
        if imported.mixes.isEmpty, legacyStore == nil,
           let data = UserDefaults.standard.data(forKey: "centerfield.userScenes.v1"),
           let migrated = try? JSONDecoder().decode([SavedScene].self, from: data) {
            imported.mixes = migrated
        }
        var errorReading: String?
        var current = imported
        do {
            if let saved = try disk.read() { current = saved; lastSaved = saved }
            else if observeLifecycle { try disk.write(imported); lastSaved = imported }
        } catch {
            errorReading = "Can’t open studio.json. Original file protected. \(error.localizedDescription)"
        }
        current.field = lookup.resolvingMonitors(in: current.field)
        // Opening and closing a legacy document must not rewrite the original
        // just because we learned more about its devices at launch.
        if lastSaved != nil { lastSaved = current }
        document = current
        saveError = errorReading
        readOnly = errorReading != nil
        if let scene = current.scenes.first(where: { lookup.resolvingMonitors(in: $0.field) == current.field }) {
            title = scene.name
        }
        // The desk opens with nothing chosen. A level editor opens when a
        // hand chooses its cable, never by itself.
        if observeLifecycle { watchDevices() }
    }

    var field: Field { document.field }
    var unavailable: Set<UUID> { inventory.unavailable(field) }
    var isRouteActive: Bool { activeRoute != nil }
    var selectedPath: SignalPath? {
        if case .path(let id) = selection { return field.path(id) }
        return nil
    }

    var selectedOutput: Destination? {
        if case .output(let id) = selection { return field.output(id) }
        if let path = selectedPath { return field.output(path.to) }
        return field.monitors.first ?? field.outputs.first
    }

    var currentSpeakerMap: SpeakerChannelMap {
        selectedOutput.map(field.speakerLayout) ?? .fallback(channelCount: max(2, fallbackMix.channelControls.controls.count))
    }

    var currentOutputChannelCount: Int { currentSpeakerMap.channelCount }
    var hasMappedCenter: Bool { currentSpeakerMap.center != nil }
    var settings: CenterMixSettings {
        get { selectedOutput?.settings ?? fallbackMix }
        set {
            guard let dest = selectedOutput else { fallbackMix = newValue; return }
            changeOutput(dest.id, key: "mix") { $0.settings = newValue.aligned(channelCount: $0.channels) }
        }
    }

    var processes: [AudioProcessSummary] {
        get { inventory.processes }
        set { inventory.processes = newValue }
    }

    var selectedProcessIDs: Set<AudioObjectID> {
        get {
            let ids = Set(field.sources.compactMap { s -> String? in
                if case .application(let id) = s.kind { return id }; return nil
            })
            return Set(processes.filter { ids.contains($0.bundleID ?? "") }.map(\.id))
        }
        set {
            let apps = processes.filter { newValue.contains($0.id) }
            replaceSources(apps.compactMap { app in
                app.bundleID.map { FieldSource(name: app.name, kind: .application($0)) }
            })
        }
    }

    var captureUsesSystemMix: Bool { field.sources.contains { $0.kind == .system } }
    var captureSelectionUnavailable: Bool { !field.sources.contains { !unavailable.contains($0.id) } }
    var captureName: String {
        if captureUsesSystemMix { return "System mix" }
        let names = field.sources.filter { !unavailable.contains($0.id) }.map(\.name)
        return names.isEmpty ? "Saved apps unavailable" : names.joined(separator: ", ")
    }

    var outputName: String {
        guard let selectedOutput, !unavailable.contains(selectedOutput.id) else { return "Output unavailable" }
        return selectedOutput.name
    }

    var sceneName: String { dirty ? title + "  •" : title }
    func selectSystemMix() { replaceSources([.init(name: "System audio", kind: .system)]) }
    private func replaceSources(_ sources: [FieldSource]) {
        change { graph in
            for source in graph.sources { graph.remove(source.id) }
            for s in sources where !graph.sources.contains(where: { $0.kind == s.kind }) {
                graph.sources.append(s)
                if let out = graph.outputs.first { graph.connect(s.id, to: out.id) }
            }
        }
    }

    // MARK: Changes and history

    /// Continuous controls own their whole gesture, even when the user pauses
    /// on a value. Cancelling must leave both sides of the undo stack intact.
    func beginPointerEdit() {
        pointerEdit = PointerEdit(document: document, undo: undoStack, redo: redoStack, lastCutoff: lastCutoff)
    }

    func finishPointerEdit(cancelled: Bool) {
        guard let start = pointerEdit else { return }
        pointerEdit = nil
        guard cancelled || start.document.field == field else { return }
        undoStack = start.undo
        redoStack = start.redo
        lastCutoff = start.lastCutoff
        lastGesture = nil
        lastKey = nil
        commit(start.document, history: false)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func change(key: String? = nil, gesture: UUID? = nil, _ edit: (inout Field) -> Void) {
        var next = document
        edit(&next.field)
        guard next.field != field else { return }
        for out in next.field.monitors where field.output(out.id) != out { next.remember(out) }
        commit(next, key: key, gesture: pointerEdit?.id ?? gesture)
    }

    func resetPath(_ id: UUID) {
        changePath(id) { $0.gainDB = 0; $0.highPassHz = 0; $0.equalizer = nil; $0.muted = false; $0.mapping = nil }
    }

    func changePath(_ id: UUID, key: String? = nil, _ body: (inout SignalPath) -> Void) {
        change(key: key.map { id.uuidString + $0 }) { graph in
            guard let i = graph.paths.firstIndex(where: { $0.id == id }) else { return }
            body(&graph.paths[i])
        }
    }

    func changeOutput(_ id: UUID, key: String? = nil, _ body: (inout Destination) -> Void) {
        change(key: key.map { id.uuidString + $0 }) { graph in
            guard let i = graph.outputs.firstIndex(where: { $0.id == id }) else { return }
            body(&graph.outputs[i])
        }
    }

    func commit(_ candidate: StudioDocument, key: String? = nil, gesture: UUID? = nil, history: Bool = true) {
        var next = candidate
        next.field = inventory.resolvingMonitors(in: candidate.field)
        guard next != document else { return }
        do { try next.field.validate() } catch { report(error.localizedDescription); return }
        if history {
            let sameDrag = gesture != nil && gesture == lastGesture
            if !sameDrag && (gesture != nil || key == nil || key != lastKey || Date().timeIntervalSince(lastChange) > 0.45) {
                undoStack.append(document)
                if undoStack.count > 80 { undoStack.removeFirst() }
            }
            redoStack = []
        }
        canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty
        lastGesture = gesture
        lastKey = key; lastChange = Date()
        let previous = field
        let updated = next.field
        let endpointsChanged = previous.sources.map(\.captureEndpoint) != updated.sources.map(\.captureEndpoint) ||
            previous.sources.map(\.speakerMap) != updated.sources.map(\.speakerMap) ||
            previous.outputs.map(\.map) != updated.outputs.map(\.map) ||
            previous.outputs.map(\.labelled) != updated.outputs.map(\.labelled) ||
            previous.room?.outputIDs != updated.room?.outputIDs ||
            previous.outputs.map(\.id) != updated.outputs.map(\.id) ||
            previous.outputs.map(\.name) != updated.outputs.map(\.name) ||
            previous.outputs.map(\.channels) != updated.outputs.map(\.channels) ||
            previous.paths.map(\.id) != updated.paths.map(\.id) ||
            previous.outputs.map(\.uid) != updated.outputs.map(\.uid)
        if endpointsChanged || previous.headphoneID != updated.headphoneID {
            listening = nil
            stopChannelTest()
        }
        if let expandedFilter, expandedFilter.value(in: updated) == nil { self.expandedFilter = nil }
        if let target = equalizerTarget, target.equalizer(in: updated) == nil {
            equalizerTarget = updated.sources.first.map { .source($0.id) } ?? updated.outputs.first.map { .output($0.id) }
        }
        document = next
        // What was selected is gone, so nothing is. Choosing another cable
        // here would open its level editor with no hand on it.
        if let selected = selection, !contains(selected.id) { selection = nil }
        if let scene = next.scenes.first(where: { inventory.resolvingMonitors(in: $0.field) == updated }) {
            title = scene.name
            dirty = false
        } else if !next.scenes.contains(where: { $0.name == title }) {
            title = "Current mix"
            dirty = false
        } else if previous != updated { dirty = true }
        if updated != previous { syncAudio(reconnect: endpointsChanged) }
        scheduleSave()
    }

    var previousField: Field? { undoStack.last?.field }
    var nextField: Field? { redoStack.last?.field }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        commit(previous, history: false)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        commit(next, history: false)
    }

    func contains(_ id: UUID) -> Bool { field.source(id) != nil || field.output(id) != nil || field.path(id) != nil }
    func select(_ value: Selection?) {
        if case .output(let id) = value, let source = pendingSource {
            connect(source, to: id)
            return
        }
        pendingSource = nil
        selection = value
    }

    func editOutput(_ id: UUID, page: OutputPage = .mix) {
        guard field.output(id) != nil else { return }
        pendingSource = nil
        select(.output(id))
        editor = .output(id)
        outputPage = page
    }

    /// The room on the stage as far as the desk draws it: the sources it
    /// plays and the outputs it plays them on. A draft counts before it is applied.
    @Published private(set) var staged: ListeningRoom?
    func stage(_ room: ListeningRoom) {
        guard staged?.sources != room.sources || staged?.outputIDs != room.outputIDs else { return }
        staged = room
    }

    func openRoom() {
        guard !roomOpen else { return }
        pendingSource = nil
        pointer.clear()
        room.open()
        roomOpen = true
        roomChanged?(true)
    }

    /// Closing the room keeps whatever was being worked on in it.
    func closeRoom() {
        guard roomOpen else { return }
        room.close()
        roomOpen = false
        roomChanged?(false)
    }

    /// Escape steps back one thing at a time: a measurement, a test tone, a replay, then the room.
    func leaveRoom() {
        if measuring { room.cancel() }
        else if testingSpeaker != nil { stopChannelTest() }
        else if room.replay != nil { room.endReplay() }
        else { closeRoom() }
    }

    func beginConnection(_ id: UUID) {
        pendingSource = pendingSource == id ? nil : id
        selection = field.source(id) != nil ? .source(id) : .output(id)
    }

    func connect(_ from: UUID, to: UUID) {
        pendingSource = nil
        if let existing = field.paths.first(where: { $0.from == from && $0.to == to }) {
            selection = .path(existing.id)
            return
        }
        guard field.canConnect(from, to: to) else {
            report("This connection would create feedback or exceed the path limit.")
            return
        }
        var id: UUID?
        change { g in
            let microphone = g.containsInputDevice(from)
            let monitored = g.output(to)?.isVirtual == false || g.paths.contains { $0.from == to }
            id = g.connect(from, to: to, gainDB: microphone && monitored ? -24 : 0)
        }
        if let id { selection = .path(id) }
    }

    func remove(_ id: UUID) {
        pendingSource = nil
        change { $0.remove(id) }
    }

    func addSource(_ s: FieldSource) {
        if let existing = field.sources.first(where: { $0.kind == s.kind }) { select(.source(existing.id)); return }
        change { $0.sources.append(s) }
        if field.source(s.id) != nil { beginConnection(s.id) }
    }

    /// A Quick Add drag creates one undoable change. If the destination still
    /// needs a name, leave the source off the desk until that form is accepted.
    func dropShortcut(_ source: FieldSource, on target: DropTarget) {
        guard !field.sources.contains(where: { $0.kind == source.kind }) else { return }
        switch target {
        case .newInput:
            draftSource = source
            editor = .input(source.id)
        case .output(let output):
            var candidate = field
            candidate.sources.append(source)
            guard let id = candidate.connect(source.id, to: output) else { return }
            change { $0 = candidate }
            if field.path(id) != nil { pendingSource = nil; selection = .path(id) }
        }
    }

    func connectReceiver(_ receiver: AirPlayReceiver) async throws {
        let devices = try await rack.connectReceiver(receiver)
        for _ in 0..<12 {
            try Task.checkCancellation()
            await refresh()
            if inventory.outputs.contains(where: { $0.isAirPlay && devices.contains($0.id) }) { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        if inventory.outputs.contains(where: { $0.isAirPlay && $0.name == receiver.name }) { return }
        throw FieldError("Still waiting for \(receiver.name). Choose it in Control Center → Sound, then add it here.")
    }

    func addMonitor(_ device: AudioDeviceSummary, cue: Bool = false) {
        if cue { pendingSource = nil }
        let out = field.monitors.first(where: { $0.uid == device.uid }) ??
            Destination(device, profile: document.profiles.first { $0.deviceUID == device.uid })
        change { graph in
            if graph.output(out.id) == nil { graph.outputs.append(out) }
            if cue { graph.headphoneID = out.id }
        }
        if field.output(out.id) != nil { select(.output(out.id)) }
    }

    @discardableResult func addInput(_ name: String, from: UUID? = nil) -> Bool {
        let bus = Destination(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        var path: UUID?
        change { graph in
            var candidate = graph
            if let draftSource, draftSource.id == from { candidate.sources.append(draftSource) }
            candidate.outputs.append(bus)
            if let from {
                path = candidate.connect(from, to: bus.id)
                guard path != nil else { report("This source can’t connect to a new input."); return }
            }
            graph = candidate
        }
        guard field.output(bus.id) != nil else { return false }
        pendingSource = nil
        selection = path.map(Selection.path) ?? .output(bus.id)
        return true
    }

    func setLayout(_ source: UUID, channels: Int) {
        change { g in
            guard let i = g.sources.firstIndex(where: { $0.id == source }) else { return }
            guard g.sources[i].channels != channels else { return }
            g.sources[i].channels = channels
            // Switching a device tap to a stereo mix changes the meaning
            // of its numbered channels. Leave the full source EQ in place.
            g.sources[i].channelEQ = nil
            g.sources[i].speakerMap = nil
            for j in g.paths.indices where g.paths[j].from == source { g.paths[j].mapping = nil }
        }
    }

    // MARK: Scenes

    func saveScene(named name: String, replacing id: UUID? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        var next = document
        let scene = FieldScene(id: id ?? UUID(), name: title, field: field)
        if let i = next.scenes.firstIndex(where: { $0.id == scene.id }) { next.scenes[i] = scene }
        else { next.scenes.append(scene) }
        commit(next)
        self.title = title; dirty = false
        report("Saved \(title)")
    }

    func recall(_ scene: FieldScene) {
        var next = document
        next.field = scene.field
        for out in next.field.monitors { next.remember(out) }
        pendingSource = nil
        commit(next)
        title = scene.name; dirty = false
        selection = nil
    }

    func applyMix(_ scene: SavedScene) {
        guard let out = selectedOutput else { report("Add an output first."); return }
        stopChannelTest()
        preferredMix[out.id] = .saved(scene.id)
        changeOutput(out.id) { $0.settings = scene.settings.transferred(from: scene.speakerMap, to: field.speakerLayout($0)) }
        selection = .output(out.id)
        report("\(scene.name) applied to \(out.name)")
    }

    func deleteScene(_ id: UUID) {
        var next = document
        next.scenes.removeAll { $0.id == id }
        next.mixes.removeAll { $0.id == id }
        commit(next)
        if !next.scenes.contains(where: { $0.name == title }) { title = "Current mix"; dirty = false }
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            self?.flushSave()
        }
    }

    func flushSave() {
        saveTask?.cancel()
        guard !readOnly, lastSaved != document || saveError != nil else { return }
        do { try store.write(document); lastSaved = document; saveError = nil }
        catch { saveError = "Couldn’t save your mix. \(error.localizedDescription)" }
    }

    func report(_ text: String) {
        status = text; message = text
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.message = nil }
        }
    }

    // MARK: Devices and transport

    var needsMicrophone: Bool {
        field.sources.contains { s in
            if case .input = s.kind { return field.paths.contains { $0.from == s.id } }
            return false
        }
    }

    func toggleRoute() async {
        if isRouteActive { await destroyRoute() } else { await startRoute() }
    }

    func startRoute() async {
        guard !isRouteActive, !isChangingRoute, !didShutDown, !measuring else { return }
        if captureSelectionUnavailable {
            if field.sources.contains(where: { $0.channels > 2 && ($0.kind == .system || $0.isApp) }) {
                report("Reconnect your multichannel output or right-click the source and choose Stereo mixdown.")
            } else { report("Open a saved source app or choose another source.") }
            return
        }
        if field.outputs.allSatisfy({ unavailable.contains($0.id) }) {
            report("Connect your output device or choose another output."); return
        }
        guard field.paths.contains(where: { !unavailable.contains($0.from) && !unavailable.contains($0.to) }) else {
            report("Drag from a source to an output first."); return
        }
        isChangingRoute = true
        stopAfterStart = false
        defer { isChangingRoute = false; stopAfterStart = false }
        let hint = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.report("Waiting for macOS. A device may request audio access.") }
        }
        defer { hint.cancel() }
        if needsMicrophone {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                report("Allow microphone access for CenterField in Privacy & Security."); return
            }
        }
        guard !didShutDown, !stopAfterStart else { return }
        do {
            // Permissions can stay open while the user moves to another dock.
            await refresh()
            guard !didShutDown, !stopAfterStart else { return }
            let opening = field
            try await rack.start(opening, inventory: inventory)
            guard !didShutDown else { rack.shutdown(); return }
            if stopAfterStart { await rack.stop(); status = "Stopped"; return }
            activeRoute = UUID()
            if opening != field { syncAudio(reconnect: true) }
            status = "Running"; message = nil
            watchMeters()
        } catch { report(error.localizedDescription) }
    }

    func stopForClosedDesk() {
        if isChangingRoute { stopAfterStart = true }
        else if isRouteActive { Task { await destroyRoute() } }
    }

    func destroyRoute() async {
        guard !isChangingRoute else { return }
        isChangingRoute = true
        clearPlayback()
        await rack.stop()
        isChangingRoute = false
        status = "Stopped"
    }

    private func clearPlayback() {
        activeRoute = nil; listening = nil
        meterTask?.cancel(); meters.clear()
        cables.halt()
        stopChannelTest()
    }

    func syncAudio(reconnect: Bool = false) {
        guard let id = activeRoute, !didShutDown else { return }
        if reconnect, needsMicrophone, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
            clearPlayback()
            Task { await rack.stop() }
            report("Start audio again to allow this microphone.")
            return
        }
        rack.set(field, inventory: reconnect ? inventory : nil, listening: listening) { [weak self] error in
            guard let self, id == activeRoute else { return }
            clearPlayback()
            report(error)
        }
    }

    func listen(_ point: ListenPoint?) {
        guard listening != point else { return }
        if let point {
            guard let output = field.headphoneID, !unavailable.contains(output) else {
                report("Choose a connected headphone output to listen."); return
            }
            guard isRouteActive else { report("Start audio to listen."); return }
            guard contains(point.id), !unavailable.contains(point.id) else { return }
        }
        listening = point
        syncAudio()
    }

    func toggleListening(_ point: ListenPoint) {
        if field.headphoneID == nil { editor = .listen; return }
        listen(listening == point ? nil : point)
    }

    func cancel() {
        if editor != nil { editor = nil }
        else if listening != nil { listen(nil) }
        else if pendingSource != nil { pendingSource = nil }
        else { selection = nil }
        stopChannelTest()
    }

    func watchMeters() {
        meterTask?.cancel()
        let id = activeRoute
        meterTask = Task { [weak self, rack] in
            while !Task.isCancelled {
                do {
                    let update = try await rack.poll(analyzing: self?.equalizerTarget)
                    guard let self, !Task.isCancelled, activeRoute == id else { return }
                    if update.recovered { report("Mac input reconnected. Check the input selection in your other app.") }
                    meters.consume(update.levels)
                    cables.feed(update.levels, field: field, missing: unavailable) { [inventory, field] in inventory.outputDelay($0, in: field) }
                } catch {
                    guard let self, !Task.isCancelled, activeRoute == id else { return }
                    clearPlayback()
                    report(error.localizedDescription)
                    return
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func watchDevices() {
        rack.observe(inventory) { [weak self] in
            Task { @MainActor in self?.deviceChanged() }
        }
        // Some USB drivers never publish layout events. This also refreshes
        // applications and AirPlay endpoints that appear between notifications.
        deviceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    private func deviceChanged() {
        guard !didShutDown, deviceEvent == nil else { return }
        deviceEvent = Task { [weak self] in
            // Bound the delay even if a driver sends repeated notifications.
            try? await Task.sleep(for: .milliseconds(35))
            guard let self, !Task.isCancelled, !didShutDown else { return }
            deviceEvent = nil
            await refresh()
        }
    }

    func refresh() async {
        do { useInventory(try await rack.discover()) }
        catch { report(error.localizedDescription) }
    }

    func useInventory(_ next: Inventory) {
        guard !didShutDown else { return }
        let before = inventory
        let changed = before.outputs != next.outputs || before.defaultID != next.defaultID ||
            before.inputs != next.inputs || before.processes != next.processes || before.receivers != next.receivers
        guard changed else { return }
        if before.outputs != next.outputs { stopChannelTest() }
        inventory = next
        if let headphones = field.headphoneID, unavailable.contains(headphones) { listen(nil) }
        let resolved = next.resolvingMonitors(in: field)
        if resolved != field {
            document.field = resolved
            for item in resolved.monitors { document.remember(item) }
            stopChannelTest()
            scheduleSave()
        }
        if let dest = selectedOutput, unavailable.contains(dest.id) { stopChannelTest() }
        syncAudio(reconnect: true)
    }

    func toggleChannelTest(_ channel: Int) {
        guard let target = selectedOutput else { return }
        do { try audition(target, channel: channel) } catch { report(error.localizedDescription) }
    }

    func audition(_ target: Destination, channel: Int) throws {
        let address = SpeakerAddress(target.id, channel)
        if testingSpeaker == address { stopChannelTest(); return }
        guard !measuring, !isChangingRoute, !didShutDown, !isReview,
              let device = inventory.device(for: target), (0..<target.channels).contains(channel) else {
            throw FieldError("Reconnect this speaker and stop any measurement first.")
        }
        stopChannelTest()
        let tone = SpeakerCalibrator(outputDeviceID: device.id, sampleRate: device.sampleRate ?? 48_000)
        try tone.start(channel: channel, expecting: device)
        testingSpeaker = address
        calibrator = tone
        let tail = device.isAirPlay ? 3.6 : 0.35
        let time = 1.1 + max(tail, min(6, (device.latencyMS ?? 0) / 1000))
        testTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(time))
            if !Task.isCancelled { self?.stopChannelTest() }
        }
    }

    func stopChannelTest() {
        testTimeoutTask?.cancel()
        calibrator?.stop(); calibrator = nil
        testingSpeaker = nil
    }

    func shutdown() {
        didShutDown = true
        cancelMeasurement?()
        deviceTask?.cancel(); deviceEvent?.cancel(); messageTask?.cancel()
        clearPlayback()
        flushSave()
        rack.shutdown()
    }
}
