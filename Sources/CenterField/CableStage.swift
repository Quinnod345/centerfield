import CenterFieldCore
import SwiftUI

/// Every cable on the desk. It draws a frame only while a hand is moving a
/// cable or sound is moving through one. Silence and a still hand draw nothing.
@MainActor final class CableStage: ObservableObject {
    @Published private(set) var active = false
    private(set) var strands = [UUID: Strand]()
    /// Cables on their way back into a source after a disconnect or a missed drop.
    private(set) var loose = [Strand]()
    private(set) var carried: Strand?
    private(set) var track = LightTrack()
    private(set) var frames = 0
    private(set) var costs = [Double]()
    /// Reduce Motion: every cable goes straight to where it would have settled.
    private(set) var still = false
    /// A frozen clock for the review build, so a frame can be inspected.
    var manual: TimeInterval? { didSet { stamp &+= 1; objectWillChange.send() } }
    var travelling = true
    private var primed = false
    private var last: TimeInterval?
    private var running = false
    private var wanted = false
    private var levels = [UUID: Double]()
    private var pending: (path: UUID, kick: CGFloat, weight: CGFloat, delay: Double)?
    /// Cables a hand has seated. Each one drew a seat and ticked the trackpad once.
    private(set) var seats = 0
    /// Goes up with every change a drawing could show. Each canvas draws from
    /// the stamp and the frame time it was given. SwiftUI keeps a canvas whose
    /// inputs look the same, and for the layer over the nodes that used to
    /// mean a picture from before a change, or from the frame before.
    private(set) var stamp = 0
    /// The frame each layer last drew. The cables lie under the nodes. The
    /// hand's cable, the ring and the glow lie over them. Two canvases show
    /// one moment.
    private var under: (tick: Date, stamp: Int)?, over: (tick: Date, stamp: Int)?
    /// Frames the cables drew while the layer over them stood still. A held
    /// cable left on screen beside its seated self is such a frame, and so is
    /// a ring that does not open. It stays at zero.
    private(set) var lagging = 0

    func drawing(over top: Bool, at tick: Date, stamp: Int) {
        guard !top else { over = (tick, stamp); return }
        // Each layer runs on a display timeline of its own, and the two can be
        // a frame apart. A layer two frames behind is standing still.
        if active, let last = under?.tick, tick > last {
            let frame = tick.timeIntervalSince(last)
            if frame < 0.05, last.timeIntervalSince(over?.tick ?? .distantPast) > frame * 1.5 { lagging += 1 }
        }
        under = (tick, stamp)
    }

    var now: TimeInterval { manual ?? ProcessInfo.processInfo.systemUptime }

    // MARK: The desk as laid out

    func sync(_ layout: DeskLayout, missing: Set<UUID>, still reduced: Bool, travelling moving: Bool = true) {
        let time = now
        still = reduced
        travelling = moving && !reduced
        var next = [UUID: Strand]()
        for path in layout.field.paths {
            guard let cable = layout.cables[path.id] else { continue }
            let gone = missing.contains(path.to)
            var strand: Strand
            if var existing = strands[path.id] {
                existing.follow(cable)
                strand = existing
            } else if var held = carried, let seat = pending, seat.path == path.id {
                if gone {
                    // An output that is not there takes no plug. The cable is
                    // kept and hangs by the socket, with no ring and no tick.
                    held.hang(on: cable, at: time)
                } else {
                    held.seat(on: cable, kick: reduced ? 0 : seat.kick, at: time)
                    if reduced { held.ringAt = nil }
                    if running { held.lightFrom = time; held.landing = Arrival(started: time, latency: seat.delay).landing }
                    // The trackpad ticks here and nowhere else, so a tick always
                    // has a seat on screen.
                    seats += 1
                    Haptic.seat(weight: seat.weight)
                }
                held.transit = Arrival.transit(latency: seat.delay)
                strand = held
                carried = nil
                pending = nil
            } else if !primed || reduced {
                strand = Strand(resting: cable, hanging: gone)
            } else {
                strand = Strand(extending: cable)
                if running { strand.lightFrom = time }
            }
            if gone {
                if reduced { if strand.phase != .hanging { strand = Strand(resting: cable, hanging: true) } }
                else { strand.unseat(at: time) }
            } else if strand.phase == .hanging {
                if reduced { strand = Strand(resting: cable) } else { strand.rise() }
            }
            if reduced { strand.settle() }
            next[path.id] = strand
        }
        if !reduced, primed {
            for (id, strand) in strands where next[id] == nil {
                var leaving = strand
                leaving.reel()
                loose.append(leaving)
            }
        } else { loose.removeAll() }
        if let seat = pending, next[seat.path] == nil { pending = nil; drop() }
        strands = next
        primed = true
        stamp &+= 1
        rouse(time)
    }

    // MARK: A cable in the hand

    func carry(from start: CGPoint, to hand: CGPoint, socket: CGPoint?) {
        var strand = carried ?? Strand(heldFrom: start, at: hand)
        strand.route = Cable(start: start, end: strand.route.end, bend: 0, bias: 0.5)
        strand.carry(to: hand, magnet: socket)
        if still { strand.settle() }
        carried = strand
        stamp &+= 1
        rouse(now)
        objectWillChange.send()
    }

    /// Let go over nothing. The cable goes back where it came from.
    func drop() {
        guard var strand = carried, pending == nil else { return }
        carried = nil
        if !still { strand.reel(); loose.append(strand) }
        stamp &+= 1
        rouse(now)
        objectWillChange.send()
    }

    /// Let go over a socket. `level` is what the source is sending right now
    /// and `speed` how fast the hand was travelling, both of which a real
    /// cable would feel.
    func seat(_ path: UUID, level: CGFloat, speed: CGFloat, delay: Double) {
        guard carried != nil else { return }
        pending = (path, Self.kick(level: level, speed: speed), min(1, max(0, level)), delay)
        // The layer that draws the cable in the hand has to draw again in the
        // same pass that seats it, or the hand's cable stays on screen beside
        // the seated one.
        stamp &+= 1
        objectWillChange.send()
    }

    /// The twang a seat gives the cable, in points a second. It grows with the
    /// sound the cable is about to carry and with a fast release, up to a limit.
    static func kick(level: CGFloat, speed: CGFloat) -> CGFloat {
        DeskMotion.pluck.base + DeskMotion.pluck.level * min(1, max(0, level)) +
            min(DeskMotion.pluck.limit, DeskMotion.pluck.speed * max(0, speed))
    }

    // MARK: Sound

    func feed(_ meter: Levels, field: Field, missing: Set<UUID>, delay: (Destination) -> Double) {
        let time = now
        running = true
        var sends = [UUID: Float]()
        for path in field.paths {
            let open = !path.muted && path.gainDB > -60 && path.mapping?.isEmpty != true &&
                !missing.contains(path.from) && !missing.contains(path.to)
            var strand = strands[path.id]
            strand?.transit = Arrival.transit(latency: field.output(path.to).map(delay) ?? 0)
            if let mark = meter.arrivals[path.id], strand != nil, mark != strand?.mark {
                strand?.mark = mark
                // Keep a front the hand already started. Only its pace changes.
                let begun = strand?.lightFrom.map { abs($0 - mark.started) < 0.3 && time < mark.landing } ?? false
                if !begun { strand?.lightFrom = mark.landing - mark.crossing }
                strand?.landing = mark.landing
            }
            // The mixer holds a new cable silent until its sound lands, so
            // until then the light carries what the source is about to send.
            let held = strand?.landing.map { time < $0 } ?? false
            let peak = !open ? 0 : held ? min(1, (meter.peaks[path.from] ?? 0) * path.linearGain) : meter.peaks[path.id] ?? 0
            sends[path.id] = Float(Ink.meter(peak))
            if let strand { strands[path.id] = strand }
        }
        let sounding = levels.values.contains { $0 > 0 }
        track.append(sends, at: time)
        levels = sends.mapValues(Double.init)
        stamp &+= 1
        rouse(time)
        // With the travelling light off, the cables still glow with the level.
        if !active, sounding || sends.values.contains(where: { $0 > 0 }) { objectWillChange.send() }
    }

    func halt() {
        running = false
        track.clear()
        levels.removeAll()
        for id in strands.keys {
            strands[id]?.lightFrom = nil
            strands[id]?.landing = nil
            strands[id]?.mark = nil
        }
        stamp &+= 1
        objectWillChange.send()
    }

    /// What a cable is sending now, 0 to 1 on the meter scale.
    func level(_ path: UUID) -> Double { levels[path] ?? 0 }

    // MARK: Time

    func step() {
        let time = now
        let elapsed = min(1.0 / 30, max(0, time - (last ?? time)))
        last = time
        guard elapsed > 0, !still else { rouse(time); return }
        let count = max(1, Int((elapsed * 240).rounded(.up)))
        let dt = CGFloat(elapsed) / CGFloat(count)
        for id in Array(strands.keys) {
            guard var strand = strands[id], !strand.resting else { continue }
            for _ in 0 ..< count where strand.step(dt) {
                let level = CGFloat(self.level(id))
                strand.seat(on: strand.route, kick: (DeskMotion.pluck.base + DeskMotion.pluck.level * level) * 0.6, at: time)
            }
            strands[id] = strand
        }
        if var strand = carried, !strand.resting {
            for _ in 0 ..< count { strand.step(dt) }
            carried = strand
        }
        for i in loose.indices { for _ in 0 ..< count { loose[i].step(dt) } }
        loose.removeAll(where: \.spent)
        rouse(time)
    }

    /// Advance a frozen clock by exact frames. Review and tests only.
    func advance(_ seconds: Double, frame: Double = 1.0 / 120) {
        var left = seconds
        while left > 1e-9 {
            let slice = min(frame, left)
            manual = (manual ?? now) + slice
            step()
            left -= slice
        }
    }

    /// Whether the next frame would differ from this one.
    var wantsFrames: Bool { busy(now) }

    private func busy(_ time: TimeInterval) -> Bool {
        if still { return false }
        if carried.map({ !$0.resting }) == true || !loose.isEmpty { return true }
        if strands.values.contains(where: { $0.lively(at: time) }) { return true }
        guard running, travelling, let heard = track.lastSound else { return false }
        let longest = strands.values.map(\.transit).max() ?? Arrival.glance
        return time - heard < min(LightTrack.memory, longest) + 0.12
    }

    private func rouse(_ time: TimeInterval) {
        let value = manual == nil && busy(time)
        guard wanted != value else { return }
        wanted = value
        // Layout calls this while SwiftUI is updating views.
        DispatchQueue.main.async { [weak self] in
            guard let self, active != wanted else { return }
            active = wanted
        }
    }

    func note(cost: Double) {
        frames += 1
        costs.append(cost)
        if costs.count > 600 { costs.removeFirst(costs.count - 600) }
    }
}

/// The cables, under the sources and outputs they join.
struct WireLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var stage: CableStage
    let layout: DeskLayout
    let highlighted: Set<UUID>?
    let selected: UUID?
    let traced: UUID?
    let missing: Set<UUID>
    let hovered: UUID?
    let animated: Bool
    var presence: (SignalPath) -> Double = { _ in 1 }

    var body: some View {
        let _ = stage.sync(layout, missing: missing, still: DeskMotion.still(reduceMotion), travelling: animated)
        let stamp = stage.stamp
        TimelineView(.animation(paused: !stage.active)) { timeline in
            Canvas { context, _ in
                let began = ProcessInfo.processInfo.systemUptime
                stage.drawing(over: false, at: timeline.date, stamp: stamp)
                stage.step()
                let time = stage.now
                let carrying = stage.carried != nil
                let paths = layout.field.paths.sorted { a, b in
                    let priority: (SignalPath) -> Int = { path in
                        if path.id == selected { return 3 }
                        if path.id == traced || path.id == hovered { return 2 }
                        return highlighted?.contains(path.id) == true ? 1 : 0
                    }
                    return priority(a) < priority(b)
                }
                for strand in stage.loose {
                    Wire.paint(strand.drawing, context: &context, focus: false, live: 0, dimmed: false, muted: true, dashed: false)
                    Wire.plug(strand.tip, context: &context, lit: false)
                }
                for path in paths {
                    guard let strand = stage.strands[path.id] else { continue }
                    let shown = presence(path)
                    guard shown > 0.01 else { continue }
                    let on = !path.muted && path.gainDB > -60 && path.mapping?.isEmpty != true
                    let focus = selected == path.id || traced == path.id || hovered == path.id
                    let dimmed = highlighted.map { !$0.contains(path.id) } ?? false
                    let waiting = missing.contains(path.from)
                    let unplugged = strand.phase == .hanging || strand.phase == .rising
                    let reach = strand.reach(at: time)
                    let arrived = strand.landing.map { min(1, max(0, (time - $0) / Arrival.ramp)) } ?? 1
                    let signal = on && !waiting && !unplugged ? stage.level(path.id) * (reach >= 1 ? arrived : 0) : 0
                    let line = strand.drawing
                    var layer = context
                    layer.opacity = shown
                    Wire.paint(line, context: &layer, focus: focus, live: signal, dimmed: (dimmed && !focus) || carrying,
                               muted: !on || unplugged, dashed: !on || waiting)
                    if strand.phase != .seated { Wire.plug(strand.tip, context: &layer, lit: false) }
                    guard on, !waiting, animated, stage.travelling, !stage.still, !dimmed, !carrying, reach > 0,
                          stage.track.lastSound != nil else { continue }
                    // Light at each point is the level that left the source
                    // one crossing ago. Silence has no motion.
                    var stops = [Gradient.Stop]()
                    var lit = false
                    for k in 0 ... 24 {
                        let f = Double(k) / 24
                        if f > reach {
                            let edge = stage.track.level(path.id, at: time - reach * strand.transit)
                            stops.append(.init(color: Ink.bright.opacity(min(1, edge * 1.35)), location: reach))
                            stops.append(.init(color: Ink.bright.opacity(0), location: min(1, reach + 0.004)))
                            break
                        }
                        let v = stage.track.level(path.id, at: time - f * strand.transit)
                        lit = lit || v > 0
                        stops.append(.init(color: Ink.bright.opacity(min(1, v * 1.35)), location: f))
                    }
                    guard lit, stops.count > 1 else { continue }
                    layer.stroke(line, with: .linearGradient(Gradient(stops: stops), startPoint: strand.points[0],
                                                             endPoint: strand.tip), lineWidth: 2.5)
                    if reach < 1 {
                        let head = strand.point(at: reach)
                        let power = min(1, stage.track.level(path.id, at: time - reach * strand.transit) * 1.5)
                        var glow = layer
                        glow.addFilter(.blur(radius: 5))
                        glow.fill(Path(ellipseIn: CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14)),
                                  with: .color(Ink.accent.opacity(0.8 * power)))
                        layer.fill(Path(ellipseIn: CGRect(x: head.x - 2.6, y: head.y - 2.6, width: 5.2, height: 5.2)),
                                   with: .color(Ink.paper.opacity(power)))
                    }
                }
                stage.note(cost: ProcessInfo.processInfo.systemUptime - began)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// What sits above the nodes: the cable in the hand, the ring a plug opens
/// when it seats, and the glow when sound reaches a socket.
struct WireGlints: View {
    @ObservedObject var stage: CableStage
    let blocked: Bool

    var body: some View {
        let stamp = stage.stamp
        TimelineView(.animation(paused: !stage.active)) { timeline in
            Canvas { context, _ in
                stage.drawing(over: true, at: timeline.date, stamp: stamp)
                stage.step()
                let time = stage.now
                for (id, strand) in stage.strands where !stage.still {
                    if let p = strand.ring(at: time) {
                        let radius = DeskMotion.ring.from + (DeskMotion.ring.to - DeskMotion.ring.from) * CGFloat(1 - pow(1 - p, 3))
                        let ring = Path(ellipseIn: CGRect(x: strand.socket.x - radius, y: strand.socket.y - radius,
                                                          width: radius * 2, height: radius * 2))
                        context.stroke(ring, with: .color(Ink.bright.opacity(0.85 * pow(1 - p, 1.5))), lineWidth: 1.8 - p)
                    }
                    if let landing = strand.landing, strand.phase == .seated, time >= landing, time < landing + 0.28 {
                        let p = (time - landing) / 0.28
                        let power = min(1, stage.level(id) * 1.4) * (1 - p)
                        let radius = 11 + 13 * CGFloat(p)
                        var glow = context
                        glow.addFilter(.blur(radius: 7))
                        glow.fill(Path(ellipseIn: CGRect(x: strand.socket.x - radius, y: strand.socket.y - radius,
                                                         width: radius * 2, height: radius * 2)),
                                  with: .color(Ink.accent.opacity(0.7 * power)))
                    }
                }
                if let strand = stage.carried {
                    Wire.paint(strand.drawing, context: &context, focus: !blocked, live: 0, dimmed: false, muted: blocked, dashed: blocked)
                    Wire.plug(strand.tip, context: &context, lit: !blocked)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

enum Wire {
    static func paint(_ path: Path, context c: inout GraphicsContext, focus: Bool, live: Double,
                      dimmed: Bool, muted: Bool, dashed: Bool) {
        var ctx = c
        if dimmed { ctx.opacity *= 0.26 }
        let color = muted ? Color(white: 0.46) : Ink.accent
        var shadow = ctx
        shadow.translateBy(x: 0, y: 2.5)
        shadow.addFilter(.blur(radius: 2.5))
        shadow.stroke(path, with: .color(.black.opacity(0.7)), lineWidth: 7)
        if focus || live > 0 {
            var glow = ctx
            glow.addFilter(.blur(radius: 6))
            glow.stroke(path, with: .color(color.opacity((focus ? 0.21 : 0) + live * 0.38)), lineWidth: 10)
        }
        ctx.stroke(path, with: .color(.black.opacity(0.89)), lineWidth: focus ? 8 : 6.5)
        ctx.stroke(path, with: .color(color.opacity(0.32)), lineWidth: focus ? 6.5 : 5.5)
        let style = StrokeStyle(lineWidth: focus ? 3.6 : 2.8, lineCap: .round, dash: dashed ? [5, 6] : [])
        ctx.stroke(path, with: .color(color.opacity(focus ? 1 : 0.72 + live * 0.28)), style: style)
        if !muted && !dashed {
            ctx.translateBy(x: 0, y: -0.8)
            ctx.stroke(path, with: .color(.white.opacity(0.2 + live * 0.57)), lineWidth: 0.8 + live * 0.7)
        }
    }

    /// The metal end of a cable that is not in a socket.
    static func plug(_ p: CGPoint, context c: inout GraphicsContext, lit: Bool) {
        func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
        var shadow = c
        shadow.addFilter(.blur(radius: 2))
        shadow.fill(disc(6.5).offsetBy(dx: 0, dy: 2), with: .color(.black.opacity(0.6)))
        c.fill(disc(6.2), with: .color(.black.opacity(0.92)))
        c.fill(disc(5), with: .linearGradient(Gradient(colors: [Color(white: 0.62), Color(white: 0.26)]),
                                              startPoint: CGPoint(x: p.x, y: p.y - 5), endPoint: CGPoint(x: p.x, y: p.y + 5)))
        c.fill(disc(2.4), with: .color(lit ? Ink.accent : .black.opacity(0.7)))
    }
}
