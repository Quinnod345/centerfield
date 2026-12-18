import SwiftUI
import CenterFieldCore

struct FilterMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @MainActor var reduced: Bool {
        #if STUDIO_QA
        if ReviewRun.reduceFilterMotion { return true }
        #endif
        return system
    }
}

private struct FilterOrigins: PreferenceKey {
    static var defaultValue: [FilterTarget: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [FilterTarget: Anchor<CGRect>], nextValue: () -> [FilterTarget: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

/// Keep the list mounted at its original scroll position. A single, opaque
/// response grows from the selected row and returns to that same row on Escape.
struct FilterStage: ViewModifier, Animatable {
    let model: CenterFieldViewModel
    let target: FilterTarget?
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(max(0, 1 - progress * 2.4))
            .allowsHitTesting(model.expandedFilter == nil)
            .accessibilityHidden(model.expandedFilter != nil)
            .overlayPreferenceValue(FilterOrigins.self) { origins in
                if let target, progress > 0 || model.expandedFilter != nil, target.value(in: model.field) != nil {
                    GeometryReader { proxy in
                        let source = origins[target].map { proxy[$0] } ?? CGRect(
                            x: proxy.size.width / 2 - 55, y: proxy.size.height / 2 - 15, width: 110, height: 30)
                        FilterEditor(model: model, target: target, source: source, progress: progress) {
                            model.expandedFilter = nil
                        }
                        .allowsHitTesting(model.expandedFilter != nil)
                    }
                }
            }
    }
}

extension FilterPlot {
    /// Starting on the handle keeps the grab offset. Shift always moves
    /// relative to the current cutoff, including when the curve is bypassed.
    func adjustedCutoff(at contact: Contact, from hz: Float, fine: Bool, compact: Bool = false) -> Float {
        if fine { return min(scale.maximum, max(0, hz + Float(contact.translation.width / 3).rounded())) }
        let offset = contact.local.x - contact.translation.width - x(Double(hz))
        let nearPin = hz > 0 && abs(offset) < (compact ? 6 : 12)
        return scale.cutoff(fraction(at: contact.local.x - (nearPin ? offset : 0)))
    }
}

/// The hollow handle is a comparison only. Crossing the row quickly does
/// nothing. Tapping a button still works before the dwell has elapsed.
struct CutoffComparison: ViewModifier {
    let value: Int
    @Binding var candidate: Float?
    @State private var inside = false
    func body(content: Content) -> some View {
        content
            .background(DeskTracking(identifier: "CutoffStop\(value)") { point, _ in
                if inside != (point != nil) { inside = point != nil }
            })
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                inside = false
            }
            .task(id: inside) {
                if inside {
                    do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
                    if !Task.isCancelled { candidate = Float(value) }
                } else if candidate == Float(value) { candidate = nil }
            }
    }
}

private struct Sweep {
    let id = UUID()
    let hz: Float
    let fine: Bool
}

/// Drag on either size of the trace. A click on the small one opens it, and
/// a click on the ruler sets a cutoff. Each mouse-down owns one undo step.
private struct FilterGraph: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: FilterTarget
    var compact = false
    var progress = 1.0
    var focusRequest = 0
    var tinted = true
    var candidate: Float?
    var open: (() -> Void)?
    @State private var sweep: Sweep?
    @State private var probe: CGFloat?
    @FocusState private var focus: Bool
    private var motion = FilterMotion()
    private var hz: Float { target.value(in: model.field) ?? 0 }

    var body: some View {
        GeometryReader { proxy in
            let plot = FilterPlot(size: proxy.size, scale: target.scale, expansion: compact ? 0 : progress)
            FilterTrace(hz: Double(hz), scale: target.scale, expansion: compact ? 0 : progress, original: sweep?.hz,
                        candidate: candidate, probe: probe, bypassHint: model.restingCutoff(target), tinted: tinted)
                .animation(motion.reduced || sweep != nil ? nil : DeskMotion.toggle, value: hz)
                .overlay(Grip(cursor: compact ? .pointingHand : .resizeLeftRight, threshold: compact ? 3 : 0,
                              identifier: compact ? "FilterStrip" : "FilterGraph",
                              editsMix: true, cancelled: { sweep = nil; probe = nil },
                              click: { _ in open?() },
                              move: { move($0, plot) },
                              end: { event in move(event, plot); sweep = nil }))
                .onContinuousHover { point in
                    guard !compact, progress >= 0.999 else { return }
                    switch point {
                    case .active(let p): probe = plot.bounds.insetBy(dx: 0, dy: -6).contains(p) ? p.x : nil
                    case .ended: probe = nil
                    }
                }
        }
        .focusable(!compact).focusEffectDisabled().focused($focus)
        .overlay {
            if focus && !compact && progress >= 0.999 {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Ink.bright.opacity(0.44)).allowsHitTesting(false)
            }
        }
        .onAppear { if !compact { focus = true } }
        .onChange(of: focusRequest) { focus = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
            guard key.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
            let up = key.key == .upArrow || key.key == .rightArrow
            let step: Float = key.modifiers.contains(.shift) ? 10 : 1
            model.setFilter(target, to: hz + (up ? step : -step))
            return .handled
        }
        .onKeyPress(.space) { model.toggleFilter(target); return .handled }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { hz }, set: { model.setFilter(target, to: $0) }),
                   in: 0 ... target.scale.maximum, step: 1) { Text("Filter frequency") }
                .accessibilityValue(Ink.hz(hz))
                .accessibilityHint("Adjust the high-pass cutoff for \(target.title(in: model.field))")
        }
    }

    private func move(_ contact: Contact, _ plot: FilterPlot) {
        if !compact { focus = true }
        let session = sweep ?? Sweep(hz: hz, fine: contact.modifiers.contains(.shift))
        if sweep == nil { sweep = session }
        let value = plot.adjustedCutoff(at: contact, from: session.hz, fine: session.fine, compact: compact)
        model.setFilter(target, to: value, gesture: session.id)
    }
}

struct FilterStrip: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: FilterTarget
    var tinted = true
    @State private var hover = false
    private var motion = FilterMotion()
    private var hz: Float { target.value(in: model.field) ?? 0 }

    private func expand() {
        model.expandedFilter = target
    }

    var body: some View {
        Button(action: expand) {
            HStack(spacing: 10) {
                if case .send = target {
                    Text("Filter").font(.system(size: 12.5, weight: .medium)).foregroundStyle(hover ? Ink.paper : Ink.label)
                }
                FilterGraph(model: model, target: target, compact: true, tinted: tinted, open: expand)
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .anchorPreference(key: FilterOrigins.self, value: .bounds) { [target: $0] }
                Text(Ink.hz(hz)).font(Ink.mono(12, .semibold)).frame(width: 60, alignment: .trailing)
                    .foregroundStyle(hz > 0 && tinted ? Ink.bright : Ink.label)
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hover ? Ink.bright : Ink.secondary)
                    .scaleEffect(hover && !motion.reduced ? 1.12 : 1)
            }
            .padding(.vertical, 1).contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false)).onHover { hover = $0 }
        .animation(motion.reduced ? nil : DeskMotion.reveal, value: hover)
        .accessibilityLabel("Filter for \(target.title(in: model.field))")
        .accessibilityValue(Ink.hz(hz))
        .accessibilityHint("Open the high-pass filter editor")
        .help("Click to expand the filter. Drag the curve to adjust it here.")
    }
}

/// Shared by the cable popover and the send and center editors.
struct FilterEditor: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: FilterTarget
    var source: CGRect?
    var progress = 1.0
    let close: () -> Void
    @State private var focusRequest = 0
    @State private var comparison: Float?
    private var candidate: Float? { comparison == hz || progress < 0.995 ? nil : comparison }
    private var muted: Bool { target.isSilent(in: model.field) }

    private var popover: Bool { source == nil }
    private var controlsOpacity: Double { max(0, min(1, progress * 1.75 - 0.75)) }
    private var hz: Float { target.value(in: model.field) ?? 0 }
    private var back: String { if case .center = target { return "Mix" }; return "Sends" }

    var body: some View {
        VStack(alignment: .leading, spacing: popover ? 12 : 10) {
            HStack(spacing: 12) {
                if !popover {
                    Button(action: close) { Label(back, systemImage: "chevron.left") }
                        .buttonStyle(TactileButton(height: 28)).accessibilityLabel("Back to \(back)")
                }
                Text(popover ? "High-pass filter" : target.title(in: model.field))
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if muted {
                    Image(systemName: "speaker.slash.fill").foregroundStyle(Ink.label)
                        .accessibilityLabel("Route silent").help("This route is silent. Adjustments are still saved.")
                }
                Spacer(minLength: 0)
                if popover {
                    ToolButton("questionmark.circle", "Filter help", size: 24) { model.present(.help(.filters)) }
                }
                Toggle("High-pass", isOn: Binding(get: { hz > 0 }, set: { _ in model.toggleFilter(target) }))
                    .toggleStyle(DeskSwitch(iconOnly: popover)).accessibilityLabel("Enable high-pass filter")
                FrequencyField(model: model, target: target) { focusRequest += 1 }
            }.frame(height: 30).opacity(controlsOpacity)
            if popover {
                Text(target.title(in: model.field)).font(.system(size: 12.5)).foregroundStyle(Ink.label)
                    .lineLimit(1).truncationMode(.middle)
            }
            if let source {
                GeometryReader { geometry in
                    let size = geometry.size
                    let t = progress
                    FilterGraph(model: model, target: target, progress: t, focusRequest: focusRequest, tinted: !muted, candidate: candidate)
                        .frame(width: source.width + (size.width - source.width) * t,
                               height: source.height + (size.height - source.height) * t)
                        .position(x: source.midX * (1 - t) + size.width / 2 * t,
                                  y: (source.midY - 40) * (1 - t) + size.height / 2 * t)
                }.zIndex(1)
            } else {
                FilterGraph(model: model, target: target, focusRequest: focusRequest, tinted: !muted, candidate: candidate).frame(height: 151)
            }
            HStack(spacing: 6) {
                ForEach([0, 60, 80, 100, 120, 160, 200], id: \.self) { preset in
                    if !popover || ![60, 160].contains(preset) {
                        let title = preset == 0 ? "Off" : "\(preset) Hz"
                        Button(title) { model.setFilter(target, to: Float(preset)) }
                            .buttonStyle(TactileButton(primary: hz == Float(preset), height: 27))
                            .modifier(CutoffComparison(value: preset, candidate: $comparison))
                            .accessibilityLabel(title).accessibilityAddTraits(hz == Float(preset) ? .isSelected : [])
                    }
                }
                if !popover {
                    Spacer(minLength: 0)
                    if let eq { EQLauncher(model: model, target: eq, mini: true, title: "Full EQ") }
                    slope
                }
            }.opacity(controlsOpacity)
            if popover {
                HStack {
                    slope
                    Spacer()
                    if let eq { EQLauncher(model: model, target: eq, title: "Full EQ") }
                    Button("Done", action: close).buttonStyle(TactileButton(height: 28))
                }
            }
        }
        .foregroundStyle(Ink.paper)
    }

    private var eq: EQTarget? {
        switch target {
        case .send(let out, let uuid): .send(out, uuid)
        case .path(let path): .path(path)
        case .center(let out):
            if let d = model.field.output(out), let i = model.field.speakerLayout(d).center { EQTarget.channel(d, i) }
            else { nil }
        }
    }

    private var slope: some View {
        Text(candidate.map { "Preview · " + Ink.hz($0) } ?? "24 dB/octave")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(candidate == nil ? Ink.label : Ink.paper)
            .lineLimit(1).minimumScaleFactor(0.9)
            .help(candidate == nil ? "Each octave below the cutoff rolls off by about 24 dB" : "Click to use the dashed curve")
    }
}

private struct FrequencyField: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: FilterTarget
    let finish: () -> Void
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var hover = false
    @FocusState private var typing: Bool
    private var hz: Float { target.value(in: model.field) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ToolButton("minus", "Lower cutoff by 1 Hz", size: 24) { adjust(-1) }.disabled(hz <= 0)
            TextField("Hz", text: $draft, selection: $selection)
            .textFieldStyle(.plain).multilineTextAlignment(.center)
            .font(Ink.mono(13, .semibold)).foregroundStyle(hz > 0 || typing ? Ink.bright : Ink.label)
            .frame(width: 68).onHover { hover = $0 }.focused($typing).accessibilityLabel("Cutoff in Hz")
            .onAppear { draft = Ink.hz(hz) }
            .onChange(of: hz) { _, value in
                draft = Ink.hz(value)
                if typing { typing = false }
            }
            .onChange(of: typing) { _, on in
                if on {
                    draft = hz > 0 ? "\(Int(hz.rounded()))" : ""
                    selection = TextSelection(range: draft.startIndex ..< draft.endIndex)
                } else { commit() }
            }
            .onSubmit { commit(); typing = false; finish() }
            .onExitCommand { draft = Ink.hz(hz); typing = false; finish() }
            ToolButton("plus", "Raise cutoff by 1 Hz", size: 24) { adjust(1) }.disabled(hz >= target.scale.maximum)
        }
        .padding(3).background(Recess(radius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(typing ? Ink.accent : hover ? Ink.secondary.opacity(0.54) : .clear).allowsHitTesting(false))
        .help("Type a cutoff from 0 to \(Int(target.scale.maximum)) Hz. Zero turns the filter off.")
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Float(text), value.isFinite, value >= 0 {
            model.setFilter(target, to: value)
        }
        draft = Ink.hz(hz)
    }

    private func adjust(_ delta: Float) {
        let current = typing ? Float(draft) ?? hz : hz
        draft = ""
        typing = false
        model.setFilter(target, to: current + delta)
        finish()
    }
}
