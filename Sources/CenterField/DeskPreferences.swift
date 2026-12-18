import Foundation
import CenterFieldCore

/// These choices follow the Mac, independent of the active scene and audio devices.
struct DeskPreferences: Equatable, Codable {
    enum Step: String, CaseIterable, Codable {
        case fine, normal, coarse
        var decibels: Float {
            switch self { case .fine: 0.5; case .normal: 1; case .coarse: 2 }
        }
        var label: String { "\(decibels.formatted()) dB" }
    }

    var showStatusItem = true
    var keepPlaying = true
    var quickAdd = true
    var animatedCables = true
    var showGrid = true
    var step = Step.normal
    private var personalizationPaused: Bool?
    private var focusedPresets: Bool?
    // Optional storage keeps existing v1 settings readable when upgrading.
    var learnPresets: Bool {
        get { personalizationPaused != true }
        set { personalizationPaused = newValue ? nil : true }
    }
    var suggestOnly: Bool {
        get { focusedPresets == true }
        set { focusedPresets = newValue ? true : nil }
    }

    private static let key = "CenterField.DeskPreferences.v1"

    static func read(from defaults: UserDefaults?) -> Self {
        guard let data = defaults?.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func save(in defaults: UserDefaults?) {
        if let data = try? JSONEncoder().encode(self) { defaults?.set(data, forKey: Self.key) }
    }
}

extension CenterFieldViewModel {
    func adjustSelectedPath(_ direction: Float) {
        guard let path = selectedPath else { return }
        let delta = preferences.step.decibels * direction
        changePath(path.id, key: "level") { $0.gainDB = min(12, max(-60, $0.gainDB + delta)) }
    }

    func closeDesk() {
        stopChannelTest()
        listen(nil)
        flushSave()
        if !preferences.keepPlaying { stopForClosedDesk() }
    }

    /// Choosing a cue device must leave the selected cable and any unfinished patch intact.
    func setHeadphones(_ device: AudioDeviceSummary?) {
        guard let device else { change { $0.headphoneID = nil }; return }
        guard device.outputChannelCount >= 2 else { return }
        let monitor = field.monitors.first { $0.deviceUID == device.uid } ??
            Destination(device, profile: document.profiles.first { $0.deviceUID == device.uid })
        guard monitor.channels == device.outputChannelCount else {
            report("Remove the disconnected monitor and add it again with its new channel count.")
            return
        }
        change { graph in
            if graph.output(monitor.id) == nil { graph.outputs.append(monitor) }
            graph.headphoneID = monitor.id
        }
    }
}
