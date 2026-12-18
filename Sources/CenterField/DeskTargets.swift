import CenterFieldCore
import CenterFieldDSP
import Foundation

enum ConnectionOffer: Equatable {
    case idle, available, ineligible, blocked, ready(String)

    var accepts: Bool {
        switch self {
        case .ready, .available: true
        default: false
        }
    }

    var label: String? {
        switch self {
        case .ready(let text): text
        case .blocked: "Can’t connect"
        default: nil
        }
    }
}

extension DeskLayout {
    /// The drawing may lift or light up. The input geometry never changes.
    func hit(_ p: CGPoint, tags: [UUID: CGPoint], editing: UUID?, holding: DeskHit? = nil) -> DeskHit? {
        guard p.x >= 0, p.x <= width, p.y >= 0, p.y <= height else { return nil }
        if let id = editing, let spot = editorCenter(id), abs(p.x - spot.x) <= inlineWidth / 2 + 2,
           abs(p.y - spot.y) <= 51 { return nil }
        if p.x <= leftX + 20 {
            for s in field.sources {
                guard let c = sourcePoints[s.id], abs(p.y - c.y) <= 38 else { continue }
                if abs(p.x - c.x) <= 18 && abs(p.y - c.y) <= 20 { return .sourceJack(s.id) }
                if p.x >= margin && p.x < c.x { return .source(s.id) }
            }
            for s in shortcuts {
                guard let c = shortcutPoints[s.id], abs(p.y - c.y) <= 22.5 else { continue }
                if abs(p.x - c.x) <= 18 { return .sourceJack(s.id) }
                if p.x >= margin && p.x < c.x { return .shortcut(s.id) }
            }
        }
        if p.x >= rightX - 20 {
            for d in field.outputs {
                guard let c = outputPoints[d.id], abs(p.y - c.y) <= 47 else { continue }
                if abs(p.x - c.x) <= 18 && abs(p.y - c.y) <= 20 { return .outputJack(d.id) }
                if p.x >= c.x && p.x <= width - margin {
                    // The output editor button has its own feedback.
                    if p.x > width - margin - 33 && abs(p.y - c.y + 7.5) < 13 { return nil }
                    return .output(d.id)
                }
            }
            if canAddInput, p.x >= rightX, p.x <= width - margin, abs(p.y - newInput.y) <= 33 { return .newInput }
        }
        for (id, spot) in tags where abs(p.x - spot.x) <= 39 && abs(p.y - spot.y) <= 13 { return .gain(id) }
        guard p.x > leftX - 18, p.x < rightX + 18 else { return nil }
        return nearestCable(at: p, radius: 12, holding: holding?.path).map(DeskHit.cable)
    }

    var canAddInput: Bool { field.outputs.count < Int(CFMaxOutputs) }

    /// A socket can reach a little way towards the hand. A release still has
    /// to land on the desk, and an actual neighboring row always takes priority.
    func destination(at p: CGPoint, holding: DropTarget? = nil) -> DropTarget? {
        guard p.x >= 0, p.x <= width, p.y >= 0, p.y <= height else { return nil }
        func over(_ t: DropTarget, extra: CGFloat) -> Bool {
            guard let c = point(for: t) else { return false }
            let dx = p.x - c.x
            let dy = abs(p.y - c.y)
            switch t {
            case .output:
                return (dx >= -31 - extra && dx <= nodeWidth + 10 + extra && dy < 52 + extra)
                    || hypot(dx, dy) < 50 + extra
            case .newInput:
                return canAddInput && dx > -40 - extra && dx <= nodeWidth + 10 + extra && dy < 39 + extra
            }
        }
        for d in field.outputs where over(.output(d.id), extra: 0) { return .output(d.id) }
        if over(.newInput, extra: 0) { return .newInput }
        if let holding, over(holding, extra: 6) { return holding }
        return nil
    }

    /// Every socket a cable from `id` could seat in, for aiming.
    func sockets(for id: UUID) -> [(target: DropTarget, point: CGPoint)] {
        var open = [(target: DropTarget, point: CGPoint)]()
        for output in field.outputs {
            guard let point = outputPoints[output.id], rejection(from: id, to: .output(output.id)) == nil else { continue }
            open.append((.output(output.id), point))
        }
        return open
    }

    func rejection(from id: UUID, to target: DropTarget) -> String? {
        var graph = field
        if let quick = shortcuts.first(where: { $0.id == id }) {
            if field.sources.contains(where: { $0.kind == quick.kind }) { return "Already on the desk" }
            guard field.sources.count < Int(CFMaxInputs) else { return "Source limit reached" }
            graph.sources.append(quick)
        }
        switch target {
        case .newInput:
            guard canAddInput else { return "Output limit reached" }
            guard graph.source(id) != nil else { return "A Mac input can only return to a monitor" }
            return graph.paths.count >= Int(CFMaxPaths) ? "Connection limit reached" : nil
        case .output(let to):
            guard graph.output(to) != nil else { return "Output removed" }
            if graph.canConnect(id, to: to) { return nil }
            if id == to { return "A Mac input can’t feed itself" }
            if graph.paths.contains(where: { $0.from == id && $0.to == to }) { return "Already connected" }
            if graph.paths.count >= Int(CFMaxPaths) { return "Connection limit reached" }
            if graph.output(id)?.isVirtual == true && graph.output(to)?.isVirtual == true {
                return "A Mac input can only return to a monitor"
            }
            return "This would feed the input back into itself"
        }
    }
}
