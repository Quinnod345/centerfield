import CenterFieldCore
import SwiftUI

extension EQTarget {
    var stage: String {
        switch self {
        case .source: "Source"
        case .inputChannel: "Input channel"
        case .path: "Path"
        case .output: "Output"
        case .speaker: "Channel"
        case .send: "Send"
        }
    }
    func title(_ field: Field) -> String {
        switch self {
        case .source(let id), .output(let id): return field.name(id)
        case .inputChannel(let id, _, _):
            guard let source = field.source(id), let n = index(in: source) else { return "Missing input" }
            let detail = source.speakerMap?.role(for: n)?.displayName ?? "Input \(n+1)"
            return "\(source.name) · \(detail)"
        case .path(let id):
            guard let p = field.path(id) else { return "Missing path" }
            return "\(field.name(p.from)) → \(field.name(p.to))"
        case .speaker(let id, _, _):
            guard let out = field.output(id), let i = index(in: out) else { return "Missing speaker" }
            return "\(out.name) · \(field.speakerName(id, i))"
        case .send(let id, let uuid):
            guard let out = field.output(id),
                  let send = out.settings.channelSends.sends.first(where: { $0.id == uuid }) else { return "Missing send" }
            return "\(out.name) · \(field.speakerName(id, send.sourceChannel)) → \(field.speakerName(id, send.destinationChannel))"
        }
    }
    func cutoff(_ field: Field) -> Float {
        switch self {
        case .path(let id): return field.path(id)?.highPassHz ?? 0
        case .send(let id, let uuid):
            return field.output(id)?.settings.channelSends.sends.first { $0.id == uuid }?.highPassHz ?? 0
        case .speaker(let id, _, _):
            if let out = field.output(id), let center = field.speakerLayout(out).center, index(in: out) == center {
                return out.settings.centerBassGuardHz
            }
            return 0
        default: return 0
        }
    }
}

extension Field {
    func speakerName(_ outputID: UUID, _ channel: Int) -> String {
        if let position = room?.speakers.first(where: { $0.address == .init(outputID, channel) }) {
            return position.role.displayName
        }
        return output(outputID).map { speakerLayout($0).displayName(for: channel) } ?? "Channel \(channel + 1)"
    }
    var eqTargets: [EQTarget] {
        var result = sources.map { EQTarget.source($0.id) } + paths.map { EQTarget.path($0.id) }
        result.append(contentsOf: outputs.map { .output($0.id) })
        for output in outputs {
            result += (0..<output.channels).map { .channel(output, $0) }
        }
        for output in outputs {
            result += output.settings.channelSends.sends.map { .send(output.id, $0.id) }
        }
        for source in sources where source.channels > 1 {
            result += (0..<source.channels).map { .channel(source, $0) }
        }
        return result
    }
}

extension CenterFieldViewModel {
    var selectedEQ: EQTarget? {
        switch selection {
        case .source(let id): return .source(id)
        case .path(let id): return .path(id)
        case .output(let id): return .output(id)
        case nil: return field.eqTargets.first
        }
    }

    func changeEQ(_ target: EQTarget, key: String? = nil, _ edit: (inout Equalizer) -> Void) {
        guard var eq = target.equalizer(in: field) else { return }
        edit(&eq)
        guard eq.valid else { return }
        change(key: key.map { "\(target).\($0)" }) { target.write(eq, to: &$0) }
    }

    var toneHistory: [SoundChoice] { preferences.learnPresets ? (document.tones?.choices ?? []) : [] }

    func applySound(_ preset: SoundPreset, to target: EQTarget) {
        guard let current = target.equalizer(in: field), current != preset.eq else { return }
        let context = SoundContext(target: target, field: field, inventory: inventory)
        var next = document
        target.write(preset.eq, to: &next.field)
        if preferences.learnPresets {
            var library = next.tones ?? .init()
            library.learn(.init(preset, for: context))
            next.tones = library
        }
        if let out = next.field.output(target.endpoint) { next.remember(out) }
        commit(next)
    }

    @discardableResult func storeSound(_ name: String, for target: EQTarget) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48, let eq = target.equalizer(in: field) else { return false }
        var next = document
        var library = next.tones ?? .init()
        guard !library.saved.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return false }
        library.saved.append(.init(name: name, eq: eq))
        next.tones = library
        commit(next)
        return true
    }

    @discardableResult func storeOutputMix(_ name: String, output: UUID) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48, let out = field.output(output),
              !document.mixes.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return false }
        var mix = SavedScene(name: name, channelCount: out.channels, settings: out.settings)
        mix.speakerMap = field.speakerLayout(out)
        var next = document
        next.mixes.append(mix)
        preferredMix[out.id] = .saved(mix.id)
        commit(next)
        return true
    }

    func forgetToneChoices() {
        guard document.tones?.choices.isEmpty == false else { return }
        var next = document
        next.tones?.choices = []
        commit(next)
    }

    func deleteTone(_ id: UUID) {
        var next = document
        next.tones?.saved.removeAll { $0.id == id }
        commit(next)
    }
}

/// A single gesture snaps back with Escape anywhere on the desk. Single click
/// opens precise entry, double click resets and Shift makes scrubbing finer.
struct NumberWell: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let reset: Double
    var digits = 1
    var unit = ""
    var logarithmic = false
    var roomEditor: RoomEditor?
    var scrub: Double? = nil
    @State private var initial: Double?
    @State private var hover = false
    @State private var typing = false
    @State private var draft = ""
    @State private var selection: TextSelection?
    @FocusState private var focus: Bool
    @FocusState private var keys: Bool
    @Environment(\.isEnabled) var enabled

    var text: String { String(format: "%.*f", digits, value).replacingOccurrences(of: "-", with: "−") }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .medium))
                .foregroundStyle(enabled && (hover || focus || initial != nil) ? Ink.bright : Ink.label).lineLimit(1)
            HStack(spacing: 4) {
                if typing {
                    TextField("", text: $draft, selection: $selection)
                        .textFieldStyle(.plain).focused($focus)
                        .onSubmit { commit() }
                        .onExitCommand { typing = false; focus = false }
                        .onAppear { focus = true; selection = .init(range: draft.startIndex..<draft.endIndex) }
                        .onChange(of: focus) { _, current in if !current && typing { commit() } }
                } else { Text(text).lineLimit(1).minimumScaleFactor(0.8) }
                Spacer(minLength: 0)
                if !unit.isEmpty { Text(unit).font(.system(size: 10.5)).foregroundStyle(Ink.secondary) }
            }
            .font(Ink.mono(12.5, .semibold)).padding(.horizontal, 10).frame(height: 32)
            .background(Recess(radius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.accent.opacity(focus || keys || initial != nil ? 0.9 : hover && enabled ? 0.44 : 0)))
            .overlay {
                if !typing {
                    Grip(cursor: .resizeUpDown, identifier: "Number \(title)", editsMix: roomEditor == nil,
                         cancelled: { roomEditor?.endScrub(cancelled: true); initial = nil },
                         click: { contact in
                        if contact.clicks > 1 || contact.modifiers.contains(.option) { set(reset) }
                        else { begin() }
                    }, move: move, end: { contact in
                        move(contact)
                        roomEditor?.endScrub(cancelled: false)
                        initial = nil
                    })
                }
            }
            .focusable(!typing).focusEffectDisabled().focused($keys)
            .onKeyPress(.upArrow) { set(value + step); return .handled }
            .onKeyPress(.downArrow) { set(value - step); return .handled }
            .onKeyPress(.return) { if typing { return .ignored }; begin(); return .handled }
            .onHover { hover = $0 }
        }
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: typing ? .contain : .ignore)
        .accessibilityLabel(title).accessibilityValue("\(text) \(unit)")
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? step : -step)) }
        .help("Drag vertically to adjust \(title.lowercased()). Hold Shift for fine changes, click to type, or Option-click to reset.")
    }

    private func begin() {
        draft = String(format: "%.*f", digits, value)
        typing = true
    }
    private func set(_ number: Double) {
        guard number.isFinite else { return }
        value = min(range.upperBound, max(range.lowerBound, (number/step).rounded()*step))
    }
    private func commit() {
        typing = false
        focus = false
        let normalized = draft.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".")
        if let n = Double(normalized) { set(n) }
    }
    private func move(_ contact: Contact) {
        if initial == nil { roomEditor?.beginScrub(); initial = value }
        let drag = (contact.translation.width - contact.translation.height) * (contact.modifiers.contains(.shift) ? 0.1 : 1)
        let start = initial ?? value
        if logarithmic { set(start * exp(drag / 72)) }
        else { set(start + drag * (scrub ?? step)) }
    }
}
