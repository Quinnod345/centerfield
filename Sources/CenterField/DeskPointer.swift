import AppKit
import CenterFieldCore
import CenterFieldDSP
import SwiftUI

enum DeskHit: Equatable {
    case source(UUID), shortcut(UUID), sourceJack(UUID), output(UUID), outputJack(UUID)
    case cable(UUID), gain(UUID), newInput

    var path: UUID? {
        switch self {
        case .cable(let id), .gain(let id): id
        default: nil
        }
    }

    var destination: DropTarget? {
        switch self {
        case .output(let id), .outputJack(let id): .output(id)
        case .newInput: .newInput
        default: nil
        }
    }

    func trace(in field: Field) -> Set<UUID>? {
        switch self {
        case .source(let id), .sourceJack(let id):
            guard field.source(id) != nil else { return nil }
            let direct = field.paths.filter { $0.from == id }
            let outputs = Set(direct.map(\.to))
            let returns = field.paths.filter { outputs.contains($0.from) }
            return Set((direct + returns).flatMap { [$0.id, $0.to] }).union([id])
        case .output(let id), .outputJack(let id):
            return field.output(id) == nil ? nil : field.upstream(id)
        case .cable(let id), .gain(let id):
            guard let p = field.path(id) else { return nil }
            return [id, p.from, p.to]
        default: return nil
        }
    }

    func explanation(in field: Field, missing: Set<UUID>, quick: [FieldSource]) -> String? {
        switch self {
        case .source(let id):
            guard let source = field.source(id) else { return nil }
            let count = field.outputs.filter { field.upstream($0.id).contains(id) }.count
            if missing.contains(id) { return "\(source.name) · Waiting for audio" }
            if count == 0 { return "Drag \(source.name) to an output" }
            return "\(source.name) feeds \(count) \(count == 1 ? "output" : "outputs")"
        case .shortcut(let id):
            guard let app = quick.first(where: { $0.id == id }) else { return nil }
            return "Click to add \(app.name) or drag to an output"
        case .sourceJack(let id):
            if quick.contains(where: { $0.id == id }) { return "Drag to add and connect in one step" }
            let open = field.outputs.filter { field.canConnect(id, to: $0.id) }
            if open.isEmpty { return field.outputs.count < Int(CFMaxOutputs) && field.paths.count < Int(CFMaxPaths) ? "Drag to New Mac input" : "No open destinations" }
            return "Drag a cable or click to choose an output"
        case .output(let id), .outputJack(let id):
            guard let out = field.output(id) else { return nil }
            if case .outputJack = self, out.isVirtual {
                if field.monitors.isEmpty { return "Add a monitor to hear \(out.name)" }
                if field.monitors.contains(where: { field.canConnect(id, to: $0.id) }) {
                    return "Drag to a monitor to hear \(out.name)"
                }
                return "No open monitors for \(out.name)"
            }
            if missing.contains(id) { return "\(out.name) · Saved routes, device disconnected" }
            let count = field.sources.filter { field.upstream(id).contains($0.id) }.count
            guard count != 0 else { return "\(out.name) · No sources connected" }
            return "\(count) \(count == 1 ? "source feeds" : "sources feed") \(out.name)"
        case .cable(let id), .gain(let id):
            guard let p = field.path(id) else { return nil }
            let route = "\(field.name(p.from)) → \(field.name(p.to))"
            if p.muted { return "\(route) · Muted" }
            if missing.contains(p.to) { return "\(route) · Output disconnected" }
            if missing.contains(p.from) { return "\(route) · Waiting for audio" }
            if p.mapping?.isEmpty == true { return "\(route) · No channels mapped" }
            if p.gainDB <= -60 { return "\(route) · Fader down" }
            if case .gain = self { return "\(route) · Drag sideways for gain" }
            let suffix = p.highPassHz == 0 ? "" : " · \(Ink.hz(p.highPassHz))"
            return "\(route) · \(Ink.db(p.gainDB)) dB\(suffix)"
        case .newInput: return "Create an input another app can select"
        }
    }
}

/// Proximity belongs to the desk, not to a collection of competing hover
/// handlers. A fast traverse should not make the user chase their selection.
@MainActor final class DeskPointer: ObservableObject {
    @Published var patch: PatchDrag?
    @Published private(set) var near: DeskHit?
    @Published private(set) var detail: DeskHit?
    private(set) var candidate: DeskHit?
    private var enter: Task<Void, Never>?
    private var explain: Task<Void, Never>?
    private var lastSample: (CGPoint, TimeInterval)?
    private var passing = false
    private var trail: (point: CGPoint, time: TimeInterval)?
    private var velocity = CGVector.zero

    /// How fast a carried cable is travelling, in points a second.
    var pace: CGFloat { velocity.length }

    /// The hand's velocity while it carries a cable, smoothed over the last
    /// few samples so one late event cannot swing the aim.
    func travel(to point: CGPoint, time: TimeInterval) -> CGVector {
        if let trail, time > trail.time {
            let dt = CGFloat(time - trail.time)
            let now = (point - trail.point) * (1 / dt)
            let keep = CGFloat(exp(-Double(dt) / 0.03))
            velocity = velocity * keep + now * (1 - keep)
        }
        if trail == nil || time > trail!.time { trail = (point, time) }
        return velocity
    }

    func settle() { trail = nil; velocity = .zero }

    func move(to hit: DeskHit?, position: CGPoint, time: TimeInterval) {
        guard let hit else { clear(); lastSample = (position, time); return }
        let speed: CGFloat
        if let (last, when) = lastSample, time > when {
            speed = hypot(position.x - last.x, position.y - last.y) / (time - when)
        } else { speed = 0 }
        lastSample = (position, time)
        let fast = speed > 300
        if hit == candidate {
            guard passing && !fast && near != hit else { return }
        } else if let current = near, current.path != nil, current.path == hit.path {
            // Crossing onto the label must not extinguish its cable.
            candidate = hit
            show(hit)
            return
        }
        candidate = hit
        enter?.cancel()
        passing = fast
        if !fast, near != nil { show(hit); return }
        enter = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(fast ? 150 : 42)) }
            catch { return }
            if self?.candidate == hit { self?.show(hit) }
        }
    }

    private func show(_ hit: DeskHit) {
        explain?.cancel()
        near = hit
        detail = nil
        explain = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) }
            catch { return }
            if self?.near == hit { self?.detail = hit }
        }
    }

    func clear() {
        enter?.cancel()
        explain?.cancel()
        candidate = nil
        if near != nil { near = nil }
        if detail != nil { detail = nil }
        lastSample = nil
    }
}

/// Observe the graph's visible part without putting a transparent hit target
/// above the controls. AppKit supplies local positions even after a scroll.
struct DeskTracking: NSViewRepresentable {
    var identifier: String?
    var move: (CGPoint?, TimeInterval) -> Void

    func makeNSView(context: Context) -> DeskTrackingView {
        let view = DeskTrackingView(move: move)
        view.identifier = identifier.map(NSUserInterfaceItemIdentifier.init(rawValue:))
        return view
    }
    func updateNSView(_ view: DeskTrackingView, context: Context) { view.move = move }
}

final class DeskTrackingView: NSView {
    var move: (CGPoint?, TimeInterval) -> Void
    private var area: NSTrackingArea?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(move: @escaping (CGPoint?, TimeInterval) -> Void) {
        self.move = move
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let scope: NSTrackingArea.Options = identifier == nil ? .activeInKeyWindow : .activeInActiveApp
        let next = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .mouseMoved, scope],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // Hosting views may report an unclipped visibleRect beyond the
        // control itself. Moving into a gap must also end the comparison.
        move(bounds.contains(p) && visibleRect.contains(p) ? p : nil, event.timestamp)
    }
    override func mouseExited(with event: NSEvent) { move(nil, event.timestamp) }
}
