import SwiftUI
import CenterFieldCore

struct Cable {
    let start: CGPoint
    let end: CGPoint
    let bend: CGFloat
    let bias: CGFloat
    var middle: CGPoint { CGPoint(x: start.x + (start.x == end.x && bias < 0 ? bias : (end.x - start.x) * bias), y: (start.y + end.y) / 2 + bend) }
    var drawing: Path {
        var path = Path()
        path.move(to: start)
        for (left, right) in [(start, middle), (middle, end)] {
            let length = max(26, abs(right.x - left.x) * 0.52) * (right.x < left.x ? -1 : 1)
            path.addCurve(to: right, control1: CGPoint(x: left.x + length, y: left.y),
                          control2: CGPoint(x: right.x - length, y: right.y))
        }
        return path
    }

    func point(at fraction: CGFloat) -> CGPoint {
        let (a, b) = fraction < 0.5 ? (start, middle) : (middle, end)
        let length = max(26, abs(b.x - a.x) * 0.52) * (b.x < a.x ? -1 : 1)
        let t = fraction < 0.5 ? fraction * 2 : (fraction - 0.5) * 2
        let u = 1 - t
        let left = u * u * u + 3 * u * u * t
        let right = 3 * u * t * t + t * t * t
        return CGPoint(x: left * a.x + right * b.x + 3 * u * t * (u - t) * length,
                       y: left * a.y + right * b.y)
    }

    func distance(to point: CGPoint) -> CGFloat {
        var distance = CGFloat.greatestFiniteMagnitude
        for index in 0 ... 120 {
            let p = self.point(at: CGFloat(index) / 120)
            distance = min(distance, hypot(p.x - point.x, p.y - point.y))
        }
        return distance
    }
}

enum DropTarget: Equatable { case output(UUID), newInput }

/// The room open inside the desk. Sources stand in a rail on the left, the
/// room fills the rest, and the room's own outputs keep their sockets on its
/// left edge so every cable into the room stays plugged in.
struct RoomSpan: Equatable {
    /// 0 is the desk, 1 is the room.
    var progress: CGFloat
    var outputs: Set<UUID> = []
    var paths: Set<UUID> = []
    /// Where a source's socket stands in the rail.
    static let socket: CGFloat = 82
    /// Where a room output's socket stands, just outside the room's edge.
    static let jack: CGFloat = 150
    static let edge: CGFloat = 162
    static let inset: CGFloat = 8
    /// A source in the rail: its icon and its meter.
    static let tile: CGFloat = 62
    /// The smallest room that still fits its controls.
    static let minimum = CGSize(width: 852, height: 580)
    /// The smallest desk window that holds the rail and that room.
    static let window = CGSize(width: edge + minimum.width + inset,
                               height: DeskLayout.header + 2 * inset + minimum.height)

    init(progress: CGFloat, room: ListeningRoom? = nil, field: Field? = nil) {
        self.progress = min(1, max(0, progress))
        if let room, let field {
            outputs = room.outputIDs
            paths = Set(field.paths.filter(room.controls).map(\.id))
        }
    }

    /// How much of something that is not part of the room is still showing.
    var others: Double { Double(max(0, 1 - progress * 3)) }

    /// The room at rest, inside a desk of this size.
    static func full(in size: CGSize) -> CGRect {
        CGRect(x: edge, y: inset, width: max(1, size.width - edge - inset), height: max(1, size.height - 2 * inset))
    }

    /// The room on its way out of the output it belongs to.
    func box(from: CGRect, in size: CGSize) -> CGRect {
        let to = Self.full(in: size), p = progress
        return CGRect(x: from.minX + (to.minX - from.minX) * p, y: from.minY + (to.minY - from.minY) * p,
                      width: from.width + (to.width - from.width) * p, height: from.height + (to.height - from.height) * p)
    }
}

/// Every cable, socket, keyboard target and drop region shares these coordinates.
struct DeskLayout {
    let width: CGFloat
    let height: CGFloat
    let viewportHeight: CGFloat
    let field: Field
    let shortcuts: [FieldSource]
    let margin: CGFloat
    let nodeWidth: CGFloat
    let sourcePoints: [UUID: CGPoint]
    let outputPoints: [UUID: CGPoint]
    let shortcutPoints: [UUID: CGPoint]
    let newInput: CGPoint
    let cables: [UUID: Cable]
    let room: RoomSpan?
    /// Where each output sits on the desk itself, whatever the room is doing.
    let restingOutputs: [UUID: CGPoint]
    var leftX: CGFloat { margin + nodeWidth }
    var rightX: CGFloat { width - leftX }
    var centerWidth: CGFloat { rightX - leftX }
    // Leave a lane on either side for the other paths' value tags at minimum width.
    var inlineWidth: CGFloat { min(262, centerWidth - (field.paths.count > 2 ? 238 : 98)) }
    var quickLabelY: CGFloat { (shortcutPoints.values.map(\.y).min() ?? 0) - 45 }
    static let header: CGFloat = 56
    static let footer: CGFloat = 92
    static let column: CGFloat = 55
    init(size: CGSize, field graph: Field, shortcuts choices: [FieldSource], room span: RoomSpan? = nil) {
        let open = span?.progress ?? 0
        room = open > 0 ? span : nil
        let w = size.width
        let pad = min(40, max(22, w * 0.027))
        let node = min(266, max(210, w * 0.228))
        let l = node + pad, r = w - l
        let quick = Array(choices.prefix(max(0, 3 - graph.sources.count)))
        let srcHeight = max(1, graph.sources.count) * 91 + quick.count * 53 + (quick.isEmpty ? 0 : 44)
        let outputHeight = graph.outputs.count * 108 + 83
        let minimum = CGFloat(max(srcHeight, outputHeight) + 56)
        let h = max(size.height, minimum)
        self.width = w; height = h; viewportHeight = size.height; margin = pad; nodeWidth = node
        field = graph; shortcuts = quick
        var src = [UUID: CGPoint](), dest = [UUID: CGPoint](), adds = [UUID: CGPoint]()
        var home = [UUID: CGPoint](), rest = [UUID: CGPoint]()
        let n = max(1, graph.sources.count)
        let sourceGap = min(134, (h - 80) / CGFloat(n))
        let sourceY = max(63, h / 2 - CGFloat(n - 1) * sourceGap / 2 - (quick.isEmpty ? 0 : CGFloat(quick.count) * 33 + 30))
        for (i, s) in graph.sources.enumerated() {
            let y = sourceY + sourceGap * CGFloat(i)
            home[s.id] = CGPoint(x: l, y: y)
            src[s.id] = CGPoint(x: l + (RoomSpan.socket - l) * open, y: y)
        }
        let firstQuick = sourceY + CGFloat(n - 1) * sourceGap + 124
        for (i, s) in quick.enumerated() {
            adds[s.id] = CGPoint(x: l, y: firstQuick + CGFloat(i) * 53)
        }
        let m = max(1, graph.outputs.count)
        let destGap = min(153, (h - 110) / CGFloat(m))
        let destY = max(76, h / 2 - CGFloat(m - 1) * destGap / 2 - (m == 1 ? 21 : 44))
        for (i, output) in graph.outputs.enumerated() {
            let y = destY + CGFloat(i) * destGap
            rest[output.id] = CGPoint(x: r, y: y)
            let riding = span?.outputs.contains(output.id) == true
            dest[output.id] = CGPoint(x: riding ? r + (RoomSpan.jack - r) * open : r, y: y)
        }
        restingOutputs = rest
        newInput = CGPoint(x: r, y: graph.outputs.isEmpty ? h / 2 : destY + CGFloat(m - 1) * destGap + 111)
        sourcePoints = src; outputPoints = dest; shortcutPoints = adds
        var lines = [UUID: Cable]()
        var anchors = [CGPoint]()
        for p in graph.paths {
            // Cables keep the shape the desk gave them. Only a cable into the
            // room follows its sockets, and straightens as it shortens.
            guard let a = home[p.from] ?? rest[p.from], let b = rest[p.to] else { continue }
            // Give parallel paths separate edit handles even when their centers coincide.
            var bend: CGFloat = 0
            var bias: CGFloat = 0.5
            var cable = Cable(start: a, end: b, bend: 0, bias: bias)
            if rest[p.from] != nil {
                let via = CGPoint(x: min(a.x, b.x) - min(150, (r - l) * 0.31), y: (a.y + b.y) * 0.5)
                // A return goes to the left of the two adjacent output sockets.
                cable = Cable(start: a, end: b, bend: 0, bias: via.x - a.x)
            } else {
                for j in 0 ..< 25 {
                    if !anchors.contains(where: { abs($0.x - cable.middle.x) < 78 && abs($0.y - cable.middle.y) < 43 }) { break }
                    let sign: CGFloat = j.isMultiple(of: 2) ? 1 : -1
                    bend = sign * CGFloat(1 + j / 4) * 47
                    bias = (j % 4 < 2) ? 0.5 : (0.5 + 0.21 * sign)
                    cable = Cable(start: a, end: b, bend: bend, bias: bias)
                    if cable.middle.y < 60 || cable.middle.y > h - 62 {
                        cable = Cable(start: a, end: b, bend: -bend, bias: bias)
                    }
                }
            }
            anchors.append(cable.middle)
            if open > 0, span?.paths.contains(p.id) == true, let from = src[p.from], let to = dest[p.to] {
                cable = Cable(start: from, end: to, bend: cable.bend * (1 - open), bias: 0.5 + (cable.bias - 0.5) * (1 - open))
            }
            lines[p.id] = cable
        }
        cables = lines
    }

    func editorCenter(_ path: UUID) -> CGPoint? {
        guard let c = cables[path] else { return nil }
        return CGPoint(x: min(rightX - inlineWidth / 2 - 20, max(leftX + inlineWidth / 2 + 20, c.middle.x)),
                       y: min(height - 56, max(56, c.middle.y)))
    }

    /// Keep value tags on their own wire, outside the open fader and other
    /// labels. On very dense patches all paths remain accessible from the menu.
    func tags(editing: UUID?) -> [UUID: CGPoint] {
        var occupied = [CGRect]()
        if let editing, let point = editorCenter(editing) {
            occupied.append(CGRect(x: point.x - inlineWidth / 2 - 6, y: point.y - 54, width: inlineWidth + 12, height: 108))
        }
        var tags = [UUID: CGPoint]()
        for p in field.paths where p.id != editing {
            guard let wire = cables[p.id] else { continue }
            for i in 0 ..< 101 {
                let offset = CGFloat((i + 1) / 2) * (i.isMultiple(of: 2) ? -1 : 1) / 120
                let point = wire.point(at: 0.5 + offset)
                let box = CGRect(x: point.x - 46, y: point.y - 16, width: 92, height: 32)
                guard box.minX > leftX + 17, box.maxX < rightX - 17, box.minY > 0, box.maxY < height,
                      !occupied.contains(where: { $0.intersects(box) }) else { continue }
                tags[p.id] = point
                occupied.append(box)
                break
            }
        }
        return tags
    }

    func contains(_ id: UUID, point: CGPoint, source: Bool) -> Bool {
        guard let p = source ? sourcePoints[id] : outputPoints[id] else { return false }
        let direction: CGFloat = source ? -1 : 1
        let dx = (point.x - p.x) * direction
        return (-31 ... nodeWidth + 10).contains(dx) && abs(point.y - p.y) < (source ? 46 : 52)
    }

    func drop(at point: CGPoint, from: UUID) -> DropTarget? {
        guard let target = destination(at: point), rejection(from: from, to: target) == nil else { return nil }
        return target
    }

    func point(for target: DropTarget?) -> CGPoint? {
        switch target { case .newInput: newInput; case .output(let id): outputPoints[id]; case nil: nil }
    }

    func listenPoint(at p: CGPoint, holding: ListenPoint? = nil) -> ListenPoint? {
        for s in field.sources where contains(s.id, point: p, source: true) { return .source(s.id) }
        for d in field.outputs where contains(d.id, point: p, source: false) { return .output(d.id) }
        let held: UUID?
        if case .path(let id) = holding { held = id } else { held = nil }
        return nearestCable(at: p, radius: 38, holding: held).map(ListenPoint.path)
    }

    func nearestCable(at p: CGPoint, radius: CGFloat, holding: UUID?) -> UUID? {
        var best = radius
        var winner: UUID?
        var previous = CGFloat.infinity
        for path in field.paths {
            guard let cable = cables[path.id] else { continue }
            let distance = cable.distance(to: p)
            if path.id == holding { previous = distance }
            if distance < best { winner = path.id; best = distance }
        }
        if previous < radius + 6 && previous < best + 8 { return holding }
        return winner
    }
}
