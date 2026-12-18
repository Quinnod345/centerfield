import CenterFieldCore
import SwiftUI

extension CGPoint {
    static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
    static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
}

extension CGVector {
    static func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
    static func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
    static func * (a: CGVector, k: CGFloat) -> CGVector { CGVector(dx: a.dx * k, dy: a.dy * k) }
    var length: CGFloat { hypot(dx, dy) }
}

/// One cable as a row of points. Each is sprung to its place on the drawn
/// curve and to its neighbours, so the cable trails the hand, twangs when it
/// seats and comes to rest exactly on the curve the pointer can hit.
struct Strand {
    enum Phase: Equatable { case held, extending, seated, hanging, rising, retracting }
    static let count = 25

    private(set) var phase: Phase
    /// The resting curve between two sockets. A carried cable ends at its plug.
    var route: Cable
    private(set) var tip: CGPoint
    private(set) var tipVelocity = CGVector.zero
    private(set) var points: [CGPoint]
    private var velocities = [CGVector](repeating: .zero, count: Strand.count)
    /// Nothing left to draw differently on the next frame.
    private(set) var resting: Bool
    /// The socket a carried plug is being drawn into.
    private var magnet: CGPoint?
    private var hand: CGPoint
    /// A carried plug is the pointer plus this sprung pull towards a socket.
    private var pull = CGVector.zero
    /// A plug that travels by itself is timed, so it meets its socket when
    /// the mixer says the sound does.
    private var age: CGFloat = 0
    private var origin = CGPoint.zero
    /// Path this cable becomes once the hand lets go over a socket.
    var promised: UUID?

    // Light
    var lightFrom: TimeInterval?
    var landing: TimeInterval?
    var mark: Arrival?
    var ringAt: TimeInterval?
    var drainAt: TimeInterval?
    var transit = Arrival.glance

    var socket: CGPoint { route.end }
    private var direct: Bool { phase == .held || phase == .extending || phase == .retracting }
    private var slack: Bool { phase == .held || phase == .hanging }

    /// A cable already in place, or already hanging, with no motion owed.
    init(resting route: Cable, hanging: Bool = false) {
        self.route = route
        phase = hanging ? .hanging : .seated
        tip = hanging ? route.end + CGVector(dx: DeskMotion.rest.width, dy: DeskMotion.rest.height) : route.end
        hand = tip
        resting = true
        points = []
        points = targets()
    }

    /// A cable that leaves its source and finds the socket by itself.
    init(extending route: Cable) {
        self.route = route
        phase = .extending
        tip = route.start
        origin = tip
        hand = tip
        resting = false
        points = [CGPoint](repeating: route.start, count: Strand.count)
    }

    /// A cable picked up at its source.
    init(heldFrom start: CGPoint, at hand: CGPoint) {
        route = Cable(start: start, end: hand, bend: 0, bias: start.x == hand.x ? -130 : 0.5)
        phase = .held
        tip = hand
        self.hand = hand
        resting = false
        points = []
        points = targets()
    }

    private func curve() -> Cable {
        direct ? Cable(start: route.start, end: tip, bend: 0, bias: route.start.x == tip.x ? -130 : 0.5) : route
    }

    /// Where each point belongs right now.
    func targets() -> [CGPoint] {
        let line = curve()
        let lean = direct ? .zero : tip - route.end
        let span = hypot(tip.x - route.start.x, tip.y - route.start.y)
        let droop = slack ? min(DeskMotion.sag.limit, span * DeskMotion.sag.share) : 0
        return (0 ..< Strand.count).map { i in
            let f = CGFloat(i) / CGFloat(Strand.count - 1)
            let p = line.point(at: f)
            return CGPoint(x: p.x + lean.dx * f * f, y: p.y + lean.dy * f * f + droop * sin(.pi * f))
        }
    }

    /// Furthest any point sits from its place. Zero at rest.
    var deviation: CGFloat {
        zip(points, targets()).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
    }

    var speed: CGFloat { max(velocities.map(\.length).max() ?? 0, tipVelocity.length) }

    // MARK: What a hand or a device does to it

    mutating func carry(to point: CGPoint, magnet socket: CGPoint?) {
        guard phase == .held else { return }
        hand = point
        magnet = socket
        tip = point + pull
        route = Cable(start: route.start, end: point, bend: 0, bias: 0.5)
        resting = false
    }

    /// The plug lands. `kick` is the twang in points a second.
    mutating func seat(on route: Cable, kick: CGFloat, at time: TimeInterval) {
        self.route = route
        phase = .seated
        tip = route.end
        tipVelocity = .zero
        magnet = nil
        ringAt = time
        drainAt = nil
        let chord = route.end - route.start
        let length = max(1, chord.length)
        var normal = CGVector(dx: -chord.dy / length, dy: chord.dx / length)
        if normal.dy < 0 { normal = normal * -1 }
        for i in 1 ..< Strand.count - 1 {
            velocities[i] = velocities[i] + normal * (kick * sin(.pi * CGFloat(i) / CGFloat(Strand.count - 1)))
        }
        resting = false
    }

    /// The hand lets go at a socket whose output is not there. Nothing seats:
    /// the plug drops to where a lost output's plug hangs.
    mutating func hang(on route: Cable, at time: TimeInterval) {
        self.route = route
        phase = .hanging
        magnet = nil
        pull = .zero
        tipVelocity = .zero
        ringAt = nil
        drainAt = time
        resting = false
    }

    mutating func unseat(at time: TimeInterval) {
        guard phase == .seated || phase == .extending || phase == .rising else { return }
        phase = .hanging
        drainAt = time
        ringAt = nil
        resting = false
    }

    mutating func rise() {
        guard phase == .hanging else { return }
        phase = .rising
        age = 0
        origin = tip
        tipVelocity = .zero
        resting = false
    }

    mutating func reel() {
        phase = .retracting
        magnet = nil
        route = Cable(start: route.start, end: route.start, bend: 0, bias: 0.5)
        resting = false
    }

    /// Follow a moved socket without stirring a cable that is at rest.
    mutating func follow(_ next: Cable) {
        guard phase != .held, phase != .retracting else {
            route = Cable(start: next.start, end: route.end, bend: 0, bias: 0.5)
            return
        }
        let moved = next.start != route.start || next.end != route.end || next.bend != route.bend || next.bias != route.bias
        guard moved else { return }
        let shift = next.end - route.end
        route = next
        if phase == .seated || phase == .hanging { tip = tip + shift }
        if phase == .extending { origin = next.start } else { origin = origin + shift }
        if resting { points = targets() }
    }

    /// Put the cable in its final place with no travel.
    mutating func settle() {
        switch phase {
        case .extending, .rising: phase = .seated; tip = route.end
        case .hanging: tip = route.end + CGVector(dx: DeskMotion.rest.width, dy: DeskMotion.rest.height)
        case .held:
            pull = magnet.map { $0 - hand } ?? .zero
            tip = hand + pull
        default: break
        }
        tipVelocity = .zero
        velocities = [CGVector](repeating: .zero, count: Strand.count)
        points = targets()
        resting = phase != .held && phase != .retracting
    }

    // MARK: Time

    /// True when the plug reached its socket during this step.
    @discardableResult mutating func step(_ dt: CGFloat) -> Bool {
        guard !resting else { return false }
        var arrived = false
        switch phase {
        case .held:
            // The plug is the pointer. Only the pull into a socket is sprung.
            let want = magnet.map { $0 - hand } ?? .zero
            let w = DeskMotion.pull.frequency
            let a = (want - pull) * (w * w) - tipVelocity * (2 * DeskMotion.pull.damping * w)
            tipVelocity = tipVelocity + a * dt
            pull = pull + tipVelocity * dt
            if (want - pull).length < 0.3 && tipVelocity.length < 3 { pull = want; tipVelocity = .zero }
            tip = hand + pull
        case .extending:
            arrived = travel(CGFloat(Arrival.floor), dt)
        case .rising:
            arrived = travel(CGFloat(Arrival.reseat), dt)
        case .hanging:
            drive(to: route.end + CGVector(dx: DeskMotion.rest.width, dy: DeskMotion.rest.height), DeskMotion.fall, dt)
        case .retracting:
            drive(to: route.start, DeskMotion.reel, dt)
        case .seated:
            tip = route.end
        }
        let goal = targets()
        let spring = phase == .seated || phase == .rising ? DeskMotion.seated : phase == .hanging ? DeskMotion.hanging : DeskMotion.held
        let w = spring.frequency, k = DeskMotion.coupling
        var offsets = zip(points, goal).map { $0 - $1 }
        offsets[0] = .zero
        offsets[Strand.count - 1] = .zero
        var worst: CGFloat = 0, fastest: CGFloat = 0
        for i in 1 ..< Strand.count - 1 {
            let d = offsets[i]
            let lap = offsets[i - 1] + offsets[i + 1] - d * 2
            let a = d * (-w * w) - velocities[i] * (2 * spring.damping * w) + lap * k
            velocities[i] = velocities[i] + a * dt
            points[i] = points[i] + velocities[i] * dt
            worst = max(worst, hypot(points[i].x - goal[i].x, points[i].y - goal[i].y))
            fastest = max(fastest, velocities[i].length)
        }
        points[0] = goal[0]
        points[Strand.count - 1] = tip
        let still = worst < 0.1 && fastest < 2.5 && tipVelocity.length < 2.5
        let hung = route.end + CGVector(dx: DeskMotion.rest.width, dy: DeskMotion.rest.height)
        if still && (phase == .seated || phase == .held || (phase == .hanging && (tip - hung).length < 0.15)) {
            velocities = [CGVector](repeating: .zero, count: Strand.count)
            tipVelocity = .zero
            if phase == .hanging { tip = hung }
            points = targets()
            resting = true
        }
        return arrived
    }

    /// A retracting cable has gone back into its source.
    var spent: Bool { phase == .retracting && hypot(tip.x - route.start.x, tip.y - route.start.y) < 6 }

    private func touching(_ p: CGPoint) -> Bool { hypot(tip.x - p.x, tip.y - p.y) < DeskMotion.contact }

    /// Move the plug to its socket in exactly `duration`, slowing as it lands.
    private mutating func travel(_ duration: CGFloat, _ dt: CGFloat) -> Bool {
        age += dt
        let u = min(1, age / duration), left = 1 - u
        tip = origin + (route.end - origin) * (1 - left * left * left)
        return u >= 1
    }

    private mutating func drive(to goal: CGPoint, _ spring: DeskMotion.Sprung, _ dt: CGFloat) {
        let w = spring.frequency
        let a = (goal - tip) * (w * w) - tipVelocity * (2 * spring.damping * w)
        tipVelocity = tipVelocity + a * dt
        tip = tip + tipVelocity * dt
    }

    // MARK: Light

    /// How far along the cable sound has got, 0 at the source and 1 at the socket.
    func reach(at time: TimeInterval) -> Double {
        var gate = 1.0
        if let from = lightFrom, let landing, landing > from { gate = min(1, max(0, (time - from) / (landing - from))) }
        if phase == .hanging || phase == .rising {
            gate = min(gate, drainAt.map { max(0, 1 - (time - $0) / DeskMotion.drain) } ?? 0)
        }
        return gate
    }

    /// The opening ring, 0 when it starts and 1 when it has gone.
    func ring(at time: TimeInterval) -> Double? {
        guard let ringAt, time >= ringAt, time < ringAt + DeskMotion.ring.duration else { return nil }
        return (time - ringAt) / DeskMotion.ring.duration
    }

    func lively(at time: TimeInterval) -> Bool {
        if !resting || ring(at: time) != nil { return true }
        if let landing, time < landing + 0.1 { return true }
        if let drainAt, time < drainAt + DeskMotion.drain { return true }
        return false
    }

    /// A smooth line through the points.
    var drawing: Path {
        var path = Path()
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        let last = points.count - 1
        for i in 0 ..< last {
            let before = points[max(0, i - 1)], a = points[i], b = points[i + 1], after = points[min(last, i + 2)]
            path.addCurve(to: b, control1: CGPoint(x: a.x + (b.x - before.x) / 6, y: a.y + (b.y - before.y) / 6),
                          control2: CGPoint(x: b.x - (after.x - a.x) / 6, y: b.y - (after.y - a.y) / 6))
        }
        return path
    }

    func point(at fraction: Double) -> CGPoint {
        let x = min(1, max(0, fraction)) * Double(points.count - 1)
        let i = min(points.count - 2, Int(x)), t = CGFloat(x - Double(i))
        return CGPoint(x: points[i].x + (points[i + 1].x - points[i].x) * t, y: points[i].y + (points[i + 1].y - points[i].y) * t)
    }
}

/// What each cable was sending over the last few seconds. Light at a point
/// on a cable is the level that left the source one crossing ago.
struct LightTrack {
    static let memory = 3.2
    private(set) var times = [TimeInterval]()
    private(set) var frames = [[UUID: Float]]()
    /// The last moment any cable was sending.
    private(set) var lastSound: TimeInterval?

    mutating func append(_ levels: [UUID: Float], at time: TimeInterval) {
        if let last = times.last, time <= last { return }
        times.append(time)
        frames.append(levels)
        if levels.values.contains(where: { $0 > 0 }) { lastSound = time }
        while let first = times.first, first < time - Self.memory, times.count > 2 {
            times.removeFirst()
            frames.removeFirst()
        }
    }

    mutating func clear() { times.removeAll(); frames.removeAll(); lastSound = nil }

    func level(_ id: UUID, at time: TimeInterval) -> Double {
        guard let first = times.first, let last = times.last, time >= first else { return 0 }
        if time >= last { return Double(frames[frames.count - 1][id] ?? 0) }
        var low = 0, high = times.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if times[mid] <= time { low = mid } else { high = mid }
        }
        let a = Double(frames[low][id] ?? 0), b = Double(frames[high][id] ?? 0)
        let span = times[high] - times[low]
        return span > 0 ? a + (b - a) * (time - times[low]) / span : b
    }

    /// Any sound still inside the cables.
    func lit(_ id: UUID) -> Bool { frames.contains { ($0[id] ?? 0) > 0 } }
    var silent: Bool { !frames.contains { $0.values.contains { $0 > 0 } } }
}

/// Which socket a carried plug is heading for. One at most, so the desk
/// answers the hand without suggesting two things at once.
enum Aim {
    static func wake(hand: CGPoint, velocity: CGVector, sockets: [(target: DropTarget, point: CGPoint)],
                     holding: DropTarget? = nil) -> DropTarget? {
        var best: (DropTarget, CGFloat)?
        var kept: CGFloat?
        for socket in sockets {
            let distance = hypot(socket.point.x - hand.x, socket.point.y - hand.y)
            if socket.target == holding, distance < DeskMotion.near * 1.18 { kept = distance }
            if distance < DeskMotion.near, distance < (best?.1 ?? .infinity) { best = (socket.target, distance) }
        }
        // A socket keeps the aim until another is clearly closer.
        if let kept, let holding, (best?.1 ?? .infinity) > kept - DeskMotion.grip { return holding }
        if let best { return best.0 }
        let pace = velocity.length
        guard pace > DeskMotion.pace else { return nil }
        var line: (DropTarget, CGFloat)?
        for socket in sockets {
            let to = socket.point - hand
            let distance = to.length
            guard distance > 1, distance < DeskMotion.range else { continue }
            let facing = (to.dx * velocity.dx + to.dy * velocity.dy) / (distance * pace)
            let cone = socket.target == holding ? DeskMotion.cone - 0.06 : DeskMotion.cone
            if facing > cone, facing > (line?.1 ?? 0) { line = (socket.target, facing) }
        }
        return line?.0
    }
}
